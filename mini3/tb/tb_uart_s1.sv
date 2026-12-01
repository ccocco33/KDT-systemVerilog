`timescale 1ns / 1ps
`include "uvm_macros.svh"
package uart_rx_pkg;
    import uvm_pkg::*;

    parameter BAUD_CLK = (100_000_000 / 9600);
    parameter BTICK_CLK   = BAUD_CLK / 16;
    parameter BAUD_PERIOD = BAUD_CLK * 10;
    parameter BAUD_FASTER = BAUD_PERIOD - (BAUD_PERIOD / 20);
    parameter BAUD_SLOWER = BAUD_PERIOD + (BAUD_PERIOD / 20);
    typedef enum bit [1:0] {
        FASTER,
        NORMAL,
        SLOWER
    } kind_e;

    typedef enum logic [1:0] {
        S_IDLE  = 2'd0,
        S_START = 2'd1,
        S_DATA  = 2'd2,
        S_STOP  = 2'd3
    } rx_state_e;

endpackage


import uvm_pkg::*;
import uart_rx_pkg::*;
interface uart_interface (
    input clk
);
    logic rst;
    logic rx;
    logic rx_done;      
    logic [7:0] rx_data;  
    logic pop;        
    logic full;  
    logic empty;
    logic [4:0] bin;

    // assertion 용 
    logic [7:0] pop_data;          // fifo 출력
    logic       we;
    logic [1:0] wptr, rptr;
    logic [1:0] c_state, n_state;
    logic [2:0] bit_cnt;
    logic       b_tick;

    rx_state_e c_state_name;                       // 파형 보기용
    assign c_state_name = rx_state_e'(c_state);    // 숫자 → 이름

    //assert************************************************************************************************************************************

    // 쓰기시 주소/데이터에 X 있으면 알림
    a_wr_known :
    assert property (@(posedge clk) we |-> !$isunknown({wptr, rx_data}))
    else `uvm_error("ASSERT_FIFO", $sformatf("register_file : X write waddr=%b wdata=%b", wptr, rx_data))

    // full 과 empty 는 동시 1 불가능
    a_not_full_and_empty :
    assert property (@(posedge clk) disable iff (rst) !(full && empty))
    else `uvm_error("ASSERT_FIFO", "fifo : full and empty are both 1")

    // full 이나 empty 일 때는 두 포인터 같음
    a_ptr_equal :
    assert property (@(posedge clk) disable iff (rst)
        (full || empty) |-> (wptr == rptr))
    else `uvm_error("ASSERT_FIFO", $sformatf("fifo : full/empty but wptr=%0d rptr=%0d", wptr, rptr))

    // wptr 한 클럭에 최대 1 칸 이동
    a_wptr_step :
    assert property (@(posedge clk) disable iff (rst)
        (wptr != $past(wptr)) |-> (wptr == 2'($past(wptr) + 1)))
    else `uvm_error("ASSERT_FIFO", $sformatf("fifo : wptr moved %0d -> %0d", $past(wptr), wptr))
    
    // rptr 한 클럭에 최대 1 칸 이동
    a_rptr_step :
    assert property (@(posedge clk) disable iff (rst)
        (rptr != $past(rptr)) |-> (rptr == 2'($past(rptr) + 1)))
    else `uvm_error("ASSERT_FIFO", $sformatf("fifo : rptr moved %0d -> %0d", $past(rptr), rptr))

    // empty 시 pop -> 변화 x
    a_pop_on_empty :
    assert property (@(posedge clk) disable iff (rst)
        (pop && !rx_done && empty) |=> ($stable(rptr) && empty))
    else `uvm_error("ASSERT_FIFO", "fifo : pop on empty moved rptr")

    // full 시 push -> 변화 x
    a_push_on_full :
    assert property (@(posedge clk) disable iff (rst)
        (rx_done && !pop && full) |=> ($stable(wptr) && full))
    else `uvm_error("ASSERT_FIFO", "fifo : push on full moved wptr")

    // rx_done 은 1 클럭 펄스
    a_rx_done_pulse :
    assert property (@(posedge clk) disable iff (rst) rx_done |=> !rx_done)
    else `uvm_error("ASSERT_RX", "uart_rx : rx_done longer than 1 clk")

    // DATA -> STOP 은 8 bit 를 다 받은 뒤에만
    a_data_to_stop :
    assert property (@(posedge clk) disable iff (rst)
        (c_state == 2'd2 && n_state == 2'd3) |-> (bit_cnt == 7))  // 2:DATA, 3:STOP
    else `uvm_error("ASSERT_RX", $sformatf("uart_rx : go to STOP at bit_cnt=%0d", bit_cnt))

    // START 는 정확히 8 tick (= 반 bit) 뒤 DATA 로 -> start bit 중앙 확인
    a_start_len :
    assert property (@(posedge clk) disable iff (rst)
        $rose(c_state == 2'd1) |->
            ((c_state == 2'd1) throughout b_tick[->8]) ##1 (c_state == 2'd2 || c_state == 2'd0))
    else `uvm_error("ASSERT_RX", "START is not 8 tick (wrong center sampling)")

    // DATA 는 정확히 128 tick (= 16 tick x 8bit) 뒤 STOP 으로
    a_data_len :
    assert property (@(posedge clk) disable iff (rst)
        $rose(c_state == 2'd2) |->
            ((c_state == 2'd2) throughout b_tick[->128]) ##1 (c_state == 2'd3))
    else `uvm_error("ASSERT_RX", "DATA is not 128 tick")

    // STOP 은 정확히 16 tick (= 1bit) 뒤 IDLE 로
    a_stop_len :
    assert property (@(posedge clk) disable iff (rst)
        $rose(c_state == 2'd3) |->
            ((c_state == 2'd3) throughout b_tick[->16]) ##1 (c_state == 2'd0))
    else `uvm_error("ASSERT_RX", "STOP is not 16 tick")

    // b_tick 다음 b_tick 까지 651 clk (사이 650 clk 은 0 -> 1clk 펄스도 같이 확인)
    a_btick_period :
    assert property (@(posedge clk) disable iff (rst)
        b_tick |=> (!b_tick) [* BTICK_CLK - 1] ##1 b_tick)
    else `uvm_error("ASSERT_BTICK", $sformatf("b_tick period is not %0d clk", BTICK_CLK))

    // 리셋 해제 후 첫 b_tick 도 651 clk 뒤
    a_btick_first :
    assert property (@(posedge clk) disable iff (rst)
        $fell(rst) |-> (!b_tick) [* BTICK_CLK] ##1 b_tick)
    else `uvm_error("ASSERT_BTICK", "first b_tick after reset is wrong")

    // 클럭이 없는 조합회로라 deferred assertion(assert #0) 사용
    always_comb begin
        a_bin_legal :
        assert #0 (!bin[4] || bin[3:0] == 4'h0)
        else `uvm_error("ASSERT_DEC", $sformatf("decoder : undefined bin=%b", bin))

        a_valid_iff_hex :
        assert #0 ($isunknown(pop_data) ||
                   ((pop_data inside {[8'h30:8'h39], [8'h41:8'h46], [8'h61:8'h66]}) == !bin[4]))
        else `uvm_error("ASSERT_DEC", $sformatf("decoder : ascii=0x%02h but bin=%b", pop_data, bin))
    end

endinterface

class uart_seq_item extends uvm_sequence_item;
    rand bit [7:0] send_data;
    rand bit [9:0] interval;  // range 0~651, unit 10clk
    kind_e         kind;
    bit            rst;  // dut reset,active positive reset
    logic          rx_done;  //uart receive done, 1tick signal
    logic    [7:0] rx_data;  //uart receive data,sync with rx_done
    logic    [4:0] bin;      // [추가] decoder 출력

    // [추가] 디코더 검사를 위해 70% 는 hex 문자('0'~'9','A'~'F','a'~'f'), 30% 는 아무 값
    rand bit       is_hex;
    constraint c_hex { is_hex dist {1 := 7, 0 := 3}; }
    constraint c_data {
        if (is_hex) send_data inside {[8'h30:8'h39], [8'h41:8'h46], [8'h61:8'h66]};
    }

    `uvm_object_utils_begin(uart_seq_item)
        `uvm_field_int(send_data, UVM_ALL_ON)
        `uvm_field_int(interval, UVM_ALL_ON)
        `uvm_field_enum(kind_e, kind, UVM_ALL_ON)
    `uvm_object_utils_end

    function new(string name = "uart_seq_itme");
        super.new(name);
    endfunction
    // 디버그 출력 : [시간] 누가 | item 값 | 메시지
    //   +UVM_VERBOSITY=UVM_LOW 로 실행하면 출력 안 함
    function void debug_print(string name, string msg = "");
        if (uvm_report_enabled(UVM_MEDIUM, UVM_INFO, "DEBUG"))
            $display("[%t] %-7s | send=%h rx_data=%h bin=%h | %s",
                     $realtime, name, send_data, rx_data, bin, msg);
    endfunction
endclass
//sequence
class uart_rx_sequence extends uvm_sequence #(uart_seq_item);
    `uvm_object_utils(uart_rx_sequence)
    uart_seq_item seq_item;

    int run_count = 50;  // random 개수
    function new(string name = "uart_rx_seq");
        super.new(name);
    endfunction

    task body();
        string    hex    = "0123456789ABCDEFabcdef";            // hex 22개
        bit [7:0] inv[4] = '{8'h2F, 8'h3A, 8'h47, 8'h67};       // '/' ':' 'G' 'g' (hex 범위 바로 옆)
        bit [7:0] d;
        `uvm_info("SEQ", " body", UVM_LOW)
        seq_item = uart_seq_item::type_id::create("uart_seq_item");

        // 1) fixed : hex 22개 전부
        for (int i = 0; i < hex.len(); i++) begin
            d = hex[i];
            start_item(seq_item);
            if (!seq_item.randomize() with { send_data == d; })
                `uvm_fatal("SEQ", "fail seq_item randomize")
            seq_item.debug_print("SEQ", "item created (hex) -> drv");
            finish_item(seq_item);
        end

        // 2) fixed : 경계 무효 문자 4개
        foreach (inv[i]) begin
            d = inv[i];
            start_item(seq_item);
            if (!seq_item.randomize() with { send_data == d; })
                `uvm_fatal("SEQ", "fail seq_item randomize")
            seq_item.debug_print("SEQ", "item created (invalid) -> drv");
            finish_item(seq_item);
        end

        // 3) random
        repeat (run_count) begin
            start_item(
                seq_item);  //request wait until calling from driver request
            if (!seq_item.randomize())
                `uvm_fatal("SEQ", "fail seq_item randomize")
            seq_item.debug_print("SEQ", "item created (random) -> drv");
            finish_item(seq_item);
        end
    endtask
endclass

class uart_rx_driver extends uvm_driver #(uart_seq_item);
    `uvm_component_utils(uart_rx_driver)
    virtual uart_interface uart_vif;
    uart_seq_item seq_item;
    function new(string name = "uart_rx_drv", uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        `uvm_info("[DRV]", " build phase", UVM_LOW)
        //get vif from db
        // uvm_config_db#(virtual uart_interface)::get(this,"", "uart_vif", uart_vif);
        if (!uvm_config_db#(virtual uart_interface)::get(
                this, "", "uart_vif", uart_vif
            ))
            `uvm_fatal("uart_rx_driver",
                       "uvm fatal error can't access uart_interface")
    endfunction

    task run_phase(uvm_phase phase);
        super.run_phase(phase);
        //reset
        uart_vif.rst = 1;
        uart_vif.rx  = 1;
        uart_vif.pop = 0;  // [추가]
        @(negedge uart_vif.clk);
        @(negedge uart_vif.clk);
        uart_vif.rst = 0;

        //operating dut
        forever begin
            //to request to sequence for next seq_item
            seq_item_port.get_next_item(seq_item);
            seq_item.debug_print("DRV", "item received");
            @(negedge uart_vif.clk);
            uart_vif.rst = 0;
            seq_item.debug_print("DRV", "frame send start");
            uart_sender(seq_item.send_data, NORMAL);
            seq_item.debug_print("DRV", "frame send end");
            for (int i = 0; i < seq_item.interval; i++) begin
                #10;
            end
            fifo_pop();
            seq_item.debug_print("DRV", "item_done");
            seq_item_port.item_done();
        end
    endtask

    // parameter BAUD_CLK = (100_000_000 / 9600);
    // parameter BAUD_PERIOD = BAUD_CLK * 10;
    // parameter BAUD_FASTER = BAUD_PERIOD - (BAUD_PERIOD / 20);
    // parameter BAUD_SLOWER = BAUD_PERIOD + (BAUD_PERIOD / 20);

    //arg: send data,baud rate mode: kind FASTER,NORMAL,SLOWER
    task uart_sender(bit [7:0] send_data, kind_e kind);
        uart_vif.rx = 0;
        if (kind == NORMAL) #(BAUD_PERIOD);
        else if (kind == FASTER) #(BAUD_FASTER);
        else if (kind == SLOWER) #(BAUD_SLOWER);

        for (int i = 0; i < 8; i++) begin
            uart_vif.rx = send_data[i];
            if (kind == NORMAL) #(BAUD_PERIOD);
            else if (kind == FASTER) #(BAUD_FASTER);
            else if (kind == SLOWER) #(BAUD_SLOWER);
        end
        uart_vif.rx = 1;
        if (kind == NORMAL) #(BAUD_PERIOD);
        else if (kind == FASTER) #(BAUD_FASTER);
        else if (kind == SLOWER) #(BAUD_SLOWER);
    endtask

    // [추가] fifo 가 비어있지 않으면 pop 을 1클럭 동안 1 로
    task fifo_pop();
        @(negedge uart_vif.clk);
        if (!uart_vif.empty) begin
            seq_item.debug_print("DRV", "pop");
            uart_vif.pop = 1;
            @(negedge uart_vif.clk);
            uart_vif.pop = 0;
        end else begin
            `uvm_error("DRV", "fifo empty : frame not received")
        end
    endtask

endclass

`uvm_analysis_imp_decl(_in)
`uvm_analysis_imp_decl(_out)
class uart_rx_monitor_in extends uvm_monitor;
    `uvm_component_utils(uart_rx_monitor_in)
    uvm_analysis_port #(uart_seq_item) in_port;
    uart_seq_item seq_item;
    virtual uart_interface uart_vif;
    function new(string name = "uart_rx_mon_in", uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        `uvm_info("[MON]", " build phase", UVM_LOW)
        //get vif from db
        if (!uvm_config_db#(virtual uart_interface)::get(
                this, "", "uart_vif", uart_vif
            ))
            `uvm_fatal("uart_rx_mon_in",
                       "uvm fatal error can't access uart_interface")
        in_port = new("in_port", this);
    endfunction

    //1. to collect rx data collect
    //2. calculate : uart normal case frame period
    //3. to excute scb, cov write_in(seq_item)
    task run_phase(uvm_phase phase);
        super.run_phase(phase);
        `uvm_info("MON_IN", " run pahse !", UVM_LOW)
        forever begin
            wait (!uart_vif.rx);  //wait : until rx 0,@ : edge
            seq_item = uart_seq_item::type_id::create("seq_mon_in");
            seq_item.debug_print("MON_IN", "start bit detected");
            uart_rx_collector(seq_item.send_data);
            seq_item.interval = 0;  //test
            seq_item.rst      = uart_vif.rst;
            seq_item.kind     = NORMAL;
            seq_item.debug_print("MON_IN", "collect done -> scb");
            in_port.write(seq_item);
        end
    endtask

    //uart_rx_collector : to collect rx data
    task uart_rx_collector(output bit [7:0] expect_send_data);

        #(BAUD_PERIOD / 2);
        for (int i = 0; i < 8; i++) begin
            #(BAUD_PERIOD);
            expect_send_data[i] = uart_vif.rx;
        end
        #(BAUD_PERIOD);
    endtask


endclass
class uart_rx_monitor_out extends uvm_monitor;
    `uvm_component_utils(uart_rx_monitor_out)

    virtual uart_interface uart_vif;
    uart_seq_item seq_item;
    uvm_analysis_port #(uart_seq_item) out_port;
    function new(string name = "uart_rx_mon_out", uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        `uvm_info("[MON]", " build phase", UVM_LOW)
        //get vif from db
        // uvm_config_db#(virtual uart_interface)::get(this, "","uart_vif", uart_vif);
        if (!uvm_config_db#(virtual uart_interface)::get(
                this, "", "uart_vif", uart_vif
            ))
            `uvm_fatal("uart_rx_mon_out",
                       "uvm fatal error can't access uart_interface")
        out_port = new("out_port", this);
    endfunction
    // mon_out run task
    // 1. rx_done 이 1 이 되면 rx_data 저장
    // 2. pop 이 1 이 되면 그때의 bin 저장
    // 3. scb write
    task run_phase(uvm_phase phase);
        super.run_phase(phase);
        `uvm_info("MON_OUT", " run pahse !", UVM_LOW)
        forever begin
            @(posedge uart_vif.rx_done);
            seq_item          = uart_seq_item::type_id::create("seq_mon_out");
            seq_item.rx_done  = uart_vif.rx_done;
            seq_item.rx_data  = uart_vif.rx_data;
            seq_item.debug_print("MON_OUT", "rx_done detected");
            @(posedge uart_vif.pop);
            seq_item.bin      = uart_vif.bin;
            seq_item.interval = 0;  //test
            seq_item.rst      = uart_vif.rst;
            seq_item.kind     = NORMAL;
            seq_item.debug_print("MON_OUT", "pop detected -> scb");
            out_port.write(seq_item);
        end
    endtask
endclass

//uart rx in agent
class uart_agent_in extends uvm_agent;
    `uvm_component_utils(uart_agent_in)

    uart_rx_driver drv;
    uart_rx_monitor_in mon_in;
    uvm_sequencer #(uart_seq_item) sqr;

    function new(string name = "uart_agt_in", uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        `uvm_info("AGT_IN", " build phase", UVM_LOW)
        drv = uart_rx_driver::type_id::create("drv", this);
        mon_in = uart_rx_monitor_in::type_id::create("mon_in", this);
        sqr = uvm_sequencer#(uart_seq_item)::type_id::create("sqr", this);
    endfunction

    //TLM 1.0 connect,sequencer -> driver
    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        `uvm_info("AGT_IN", "connect phase", UVM_LOW)
        //uvm_ewquencer sqr seq_item_export -> driver seq_item_port
        drv.seq_item_port.connect(sqr.seq_item_export);
    endfunction

endclass
//uart rx out agent
class uart_agent_out extends uvm_agent;
    `uvm_component_utils(uart_agent_out)

    uart_rx_monitor_out mon_out;

    function new(string name = "uart_agt_out", uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        `uvm_info("AGT_OUT", " build phase", UVM_LOW);
        mon_out = uart_rx_monitor_out::type_id::create("mon_out", this);
    endfunction
endclass

class uart_rx_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(uart_rx_scoreboard)
    //uvm analysis_imp port
    uvm_analysis_imp_in #(uart_seq_item,uart_rx_scoreboard) imp_in;  //imp_in -> write_in
    uvm_analysis_imp_out #(uart_seq_item,uart_rx_scoreboard) imp_out;  //imp_in -> write_in
    function new(string name = "uart_rx_scb", uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        `uvm_info("SCB", "build phase", UVM_LOW)
        imp_in  = new("imp_in", this);
        imp_out = new("imp_out", this);

    endfunction
    logic [7:0] expect_data = 0;
    logic [4:0] expect_bin  = 0;  // [추가]

    int pass_cnt, fail_cnt, total_cnt = 0;
    string fail_log[$];

    function logic [4:0] ref_decode(logic [7:0] ascii);
        if (ascii >= 8'h30 && ascii <= 8'h39) return ascii - 8'h30;       // '0'~'9' -> 0~9
        else if (ascii >= 8'h41 && ascii <= 8'h46) return ascii - 8'h37;  // 'A'~'F' -> 10~15
        else if (ascii >= 8'h61 && ascii <= 8'h66) return ascii - 8'h57;  // 'a'~'f' -> 10~15
        else return 5'b10000;                                             // 그 외 -> 무효
    endfunction

    function void write_in(uart_seq_item t);
        // store expect data
        expect_data = t.send_data;
        expect_bin  = ref_decode(t.send_data);  // [추가]
        t.debug_print("SCB", "expect saved");
    endfunction
    function void write_out(uart_seq_item t);
        string line;
        bit    ok;
        // pass/fail
        total_cnt++;  // [추가]
        // [수정] rx_data(목표 2) 와 bin(목표 1) 둘 다 비교, 실패하면 uvm_error
        ok = (expect_data == t.rx_data && expect_bin == t.bin);

        // [수정] 한 줄 표 형식으로 출력
        if (total_cnt == 1) begin
            print_row("");
            print_row("   No.  | send | rx   | bin  (exp)  | result");
            print_row(" -------+------+------+-------------+---------");
        end
        line = $sformatf(" [%4d] | 0x%02h | 0x%02h | 0x%02h (0x%02h) | %s",
                 total_cnt, expect_data, t.rx_data,
                 t.bin, expect_bin, ok ? "PASS" : "FAIL <<<");
        if (ok) begin
            pass_cnt++;
            print_row(line);
        end else begin
            fail_cnt++;
            fail_log.push_back(line);
            `uvm_error("SCB", line)
        end
        t.debug_print("SCB", ok ? "compare PASS" : "compare FAIL");
    endfunction
   
    function void print_row(string s);
        if (uvm_report_enabled(UVM_LOW, UVM_INFO, "SCB")) $display("%s", s);
    endfunction
endclass

// [추가] coverage : "어떤 값들을 실제로 넣어 봤나" 를 측정
//   uvm_subscriber = analysis port 에 연결되는 컴포넌트. write() 하나만 만들면 됨
//   mon_out 에 연결해서 실제로 받은 rx_data 와 그때의 bin 을 기록
class uart_rx_coverage extends uvm_subscriber #(uart_seq_item);
    `uvm_component_utils(uart_rx_coverage)
    uart_seq_item seq_item;

    covergroup cg_uart;
        // 받은 문자 (목표 2) : hex 22개는 하나씩, 나머지는 구간으로 나눔
        cp_rx_data : coverpoint seq_item.rx_data {
            bins digit[]  = {[8'h30 : 8'h39]};  // '0'~'9' : 10개 bin
            bins upper[]  = {[8'h41 : 8'h46]};  // 'A'~'F' :  6개 bin
            bins lower[]  = {[8'h61 : 8'h66]};  // 'a'~'f' :  6개 bin
            bins etc_low  = {[8'h00 : 8'h2F]};  // 그 외 문자 구간들
            bins etc_mid1 = {[8'h3A : 8'h40]};
            bins etc_mid2 = {[8'h47 : 8'h60]};
            bins etc_high = {[8'h67 : 8'hFF]};
        }
        // 디코더 출력 (목표 1) : 0~15 하나씩 + 무효값
        cp_bin : coverpoint seq_item.bin {
            bins value[] = {[0 : 15]};          // 16개 bin
            bins invalid = {5'b10000};
        }
    endgroup

    function new(string name = "uart_rx_cov", uvm_component parent);
        super.new(name, parent);
        cg_uart = new();  // covergroup 은 생성자에서 new
    endfunction

    // mon_out 이 write 할 때마다 호출됨
    function void write(uart_seq_item t);
        seq_item = t;
        cg_uart.sample();  // 지금 값을 기록
    endfunction
endclass

class uart_rx_environment extends uvm_env;
    `uvm_component_utils(uart_rx_environment)
    uart_agent_in agt_in;
    uart_agent_out agt_out;
    uart_rx_scoreboard scb;
    uart_rx_coverage cov;  // [추가]

    function new(string name = "uart_rx_env", uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        `uvm_info("[ENV]", "build pahse", UVM_LOW)
        agt_in = uart_agent_in::type_id::create("agt_in", this);
        agt_out = uart_agent_out::type_id::create("agt_out", this);
        scb = uart_rx_scoreboard::type_id::create("scb", this);
        cov = uart_rx_coverage::type_id::create("cov", this);  // [추가]
    endfunction
    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        `uvm_info("ENV", "connect pahse", UVM_LOW)
        // To connect mon_in analysis_port -> scb analysis_imp_in : write_in
        agt_in.mon_in.in_port.connect(scb.imp_in);
        agt_out.mon_out.out_port.connect(scb.imp_out);
        agt_out.mon_out.out_port.connect(cov.analysis_export);
    endfunction
endclass

class uvm_test_uart extends uvm_test;
    `uvm_component_utils(uvm_test_uart)
    uart_rx_environment env;
    uart_rx_sequence seq;

    function new(string name = "uvm_test_uart", uvm_component parent);
        super.new(name, parent);
    endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        env = uart_rx_environment::type_id::create("env", this);
        seq = uart_rx_sequence::type_id::create("seq", this);
    endfunction

    task run_phase(uvm_phase phase);
        `uvm_info("uvm test run", "run pahse", UVM_LOW)
        phase.raise_objection(this);
        seq.start(env.agt_in.sqr);
        #1000;
        phase.drop_objection(this);
    endtask

    function void end_of_elaboration_phase(uvm_phase phase);
        // uvm_factory f = uvm_factory::get();
        uvm_root::get().print_topology();
        // f.print();
    endfunction

    localparam int W = 64;  // 박스 안쪽 폭

    function string row(string s);  // "| 내용(왼쪽 정렬, W칸) |"
        string pad = s;
        while (pad.len() < W) pad = {pad, " "};
        return {"| ", pad, " |\n"};
    endfunction

    function string hline(string c);  // +-----+ 또는 +=====+
        string l = "";
        repeat (W + 2) l = {l, c};
        return {"+", l, "+\n"};
    endfunction

    function string bar(real pct);  // [##########----------]
        string b = "[";
        for (int i = 0; i < 20; i++) b = {b, (i < pct / 5.0) ? "#" : "-"};
        return {b, "]"};
    endfunction

    function void report_phase(uvm_phase phase);
        uart_rx_scoreboard scb = env.scb;
        uart_rx_coverage   cov = env.cov;
        uvm_report_server  svr = uvm_report_server::get_server();
        int    n_err  = svr.get_severity_count(UVM_ERROR) + svr.get_severity_count(UVM_FATAL);
        bit    pass   = (n_err == 0 && scb.fail_cnt == 0 && scb.total_cnt > 0);
        string r;
        real   c_tot  = cov.cg_uart.get_coverage();
        real   c_rx   = cov.cg_uart.cp_rx_data.get_coverage();
        real   c_bin  = cov.cg_uart.cp_bin.get_coverage();

        r = {"\n", hline("="),
             row("                    UART RX UVM TEST REPORT"),
             hline("="),
             row($sformatf("  RESULT : %s", pass ? "***  PASS  ***" : "!!!  FAIL  !!!")),
             hline("-"),
             row("  [Scoreboard]  goal 1 (bin)  +  goal 2 (rx_data)"),
             row($sformatf("    frames      : %0d", scb.total_cnt)),
             row($sformatf("    pass / fail : %0d / %0d", scb.pass_cnt, scb.fail_cnt)),
             row($sformatf("    UVM_ERROR   : %0d", n_err))};
        foreach (scb.fail_log[i]) begin
            if (i == 5) begin
                r = {r, row($sformatf("    ... and %0d more", scb.fail_log.size() - 5))};
                break;
            end
            r = {r, row({"   ", scb.fail_log[i]})};
        end
        r = {r, hline("-"),
             row($sformatf("  [Coverage]  total %5.1f %%", c_tot)),
             row($sformatf("    rx_data  %5.1f %%  %s", c_rx, bar(c_rx))),
             row($sformatf("    bin      %5.1f %%  %s", c_bin, bar(c_bin))),
             hline("=")};
        `uvm_info("REPORT", r, UVM_NONE)
    endfunction
endclass
module tb_uart_uvm ();
    import uart_rx_pkg::*;
    logic clk = 0;
    uart_interface uart_if (clk);
    // [수정] DUT : uart_top -> uart_rx_fifo_decoder
    uart_rx_fifo_decoder dut (
        .clk  (clk),
        .rst  (uart_if.rst),
        .rx   (uart_if.rx),     //from PC
        .pop  (uart_if.pop),
        .full (uart_if.full),
        .empty(uart_if.empty),
        .bin  (uart_if.bin)
    );
    // [추가] rx_done / rx_data 는 DUT 포트가 아니라 내부 신호라서 계층 참조로 연결
    assign uart_if.rx_done = dut.w_rx_done;
    assign uart_if.rx_data = dut.w_rx_data;
    // [추가] interface assertion 용 내부 신호
    assign uart_if.pop_data = dut.w_fifo_rx_pop_data;
    assign uart_if.we       = dut.U_FIFO_RX.U_REG_FILE.we;
    assign uart_if.wptr     = dut.U_FIFO_RX.w_wptr;
    assign uart_if.rptr     = dut.U_FIFO_RX.w_rptr;
    assign uart_if.c_state  = dut.U_UART_RX.c_state;
    assign uart_if.n_state  = dut.U_UART_RX.n_state;
    assign uart_if.bit_cnt  = dut.U_UART_RX.bit_cnt;
    assign uart_if.b_tick   = dut.w_b_tick;

    always #5 clk = ~clk;

    initial begin
        uvm_config_db#(virtual uart_interface)::set(null, "*", "uart_vif",
                                                    uart_if);
        // `uvm_fatal("tb_uart_uvm"," Cant't set uart interface")
        $timeformat(-9, 0, " ns", 12);  // debug_print 시간 표시 (ns)
        run_test("uvm_test_uart");
        $finish;
    end
endmodule
