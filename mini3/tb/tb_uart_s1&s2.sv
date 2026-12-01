`timescale 1ns / 1ps
`include "uvm_macros.svh"
package uart_rx_pkg;
    import uvm_pkg::*;

    parameter BAUD_CLK = (100_000_000 / 9600);  // 1bit (clk)
    parameter BAUD_PERIOD = BAUD_CLK * 10;       // 1bit (ns)
    parameter BTICK_CLK = BAUD_CLK / 16;         // b_tick period (clk)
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
    logic    [4:0] bin;      //decoder output

    rand int unsigned pop_cnt;  // pop count after 1 frame
    constraint c_pop { pop_cnt dist {0 := 5, 1 := 3, 2 := 1, 3 := 1}; }  // 평균 pop 1.0

    rand bit       pop_with_push;  // pop at rx_done cycle (push & pop 동시)
    constraint c_pwp { pop_with_push dist {1 := 2, 0 := 8}; }

    bit            is_pop;     // 0:rx_done, 1:pop
    bit            was_full;
    bit            was_empty;
    bit            with_push;  // pop 순간 rx_done 도 1
    int            level;      // fifo data count

    // hex char 70%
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
    // debug : [time] who | item | msg   (+UVM_VERBOSITY=UVM_LOW 이면 출력 안 함)
    function void debug_print(string name, string msg = "");
        if (uvm_report_enabled(UVM_MEDIUM, UVM_INFO, "DEBUG"))
            $display("[%t] %-7s | send=%h rx_data=%h bin=%h pop=%0d | %s",
                     $realtime, name, send_data, rx_data, bin, pop_cnt, msg);
    endfunction
endclass
//sequence
// base : 공통 task
class uart_rx_sequence extends uvm_sequence #(uart_seq_item);
    `uvm_object_utils(uart_rx_sequence)
    uart_seq_item seq_item;

    function new(string name = "uart_rx_seq");
        super.new(name);
    endfunction

    // data random, pop 횟수 / 동시 pop 지정
    task send(int unsigned pc, bit pwp);
        start_item(seq_item);
        if (!seq_item.randomize() with { pop_cnt == pc; pop_with_push == pwp; })
            `uvm_fatal("SEQ", "fail seq_item randomize")
        seq_item.debug_print("SEQ", "item created -> drv");
        finish_item(seq_item);
    endtask

    // data 지정
    task send_fixed(bit [7:0] d, int unsigned pc, bit pwp);
        start_item(seq_item);
        if (!seq_item.randomize() with { send_data == d; pop_cnt == pc; pop_with_push == pwp; })
            `uvm_fatal("SEQ", "fail seq_item randomize")
        seq_item.debug_print("SEQ", "item created (fixed) -> drv");
        finish_item(seq_item);
    endtask

    // 모두 random
    task send_random();
        start_item(seq_item);
        if (!seq_item.randomize())
            `uvm_fatal("SEQ", "fail seq_item randomize")
        seq_item.debug_print("SEQ", "item created (random) -> drv");
        finish_item(seq_item);
    endtask
endclass

// scenario 1 : 기본 동작 (pop 1회 고정)
class uart_seq_basic extends uart_rx_sequence;
    `uvm_object_utils(uart_seq_basic)
    int run_count = 50;  // random 개수

    function new(string name = "uart_seq_basic");
        super.new(name);
    endfunction

    task body();
        string    hex    = "0123456789ABCDEFabcdef";       // hex 22개
        bit [7:0] inv[4] = '{8'h2F, 8'h3A, 8'h47, 8'h67};  // '/' ':' 'G' 'g'
        `uvm_info("SEQ", "scenario 1 : basic", UVM_LOW)
        seq_item = uart_seq_item::type_id::create("uart_seq_item");

        // 1) fixed : hex 22개 + 경계 무효 문자 4개
        for (int i = 0; i < hex.len(); i++) send_fixed(hex[i], 1, 0);
        foreach (inv[i]) send_fixed(inv[i], 1, 0);

        // 2) random data, pop 1회
        repeat (run_count) send(1, 0);
    endtask
endclass

// scenario 2 : fifo 경계 (random pop)
class uart_seq_fifo extends uart_rx_sequence;
    `uvm_object_utils(uart_seq_fifo)
    int run_count = 1000;  // random 개수

    function new(string name = "uart_seq_fifo");
        super.new(name);
    endfunction

    task body();
        `uvm_info("SEQ", "scenario 2 : fifo", UVM_LOW)
        seq_item = uart_seq_item::type_id::create("uart_seq_item");

        // 1) fixed : fifo 경계 상황                          // fifo 개수
        `uvm_info("SEQ", "fixed : fill fifo -> full", UVM_LOW)
        repeat (4) send(0, 0);                              // 1 2 3 4 (full)
        `uvm_info("SEQ", "fixed : push on full (drop)", UVM_LOW)
        send(0, 0);                                         // 4 (버려짐)
        `uvm_info("SEQ", "fixed : push & pop on full", UVM_LOW)
        send(0, 1);                                         // 4 -> 3 (pop 만, 버려짐)
        `uvm_info("SEQ", "fixed : pop to empty, pop on empty", UVM_LOW)
        send(3, 0);                                         // 3 -> 4 -> 1
        send(3, 0);                                         // 1 -> 2 -> 0 (마지막 pop 은 empty)
        `uvm_info("SEQ", "fixed : push & pop on empty", UVM_LOW)
        send(0, 1);                                         // 0 -> 1 (push 만)
        `uvm_info("SEQ", "fixed : push & pop on mid", UVM_LOW)
        send(1, 1);                                         // 1 -> 1 -> 0

        // 2) random
        `uvm_info("SEQ", "random start", UVM_LOW)
        repeat (run_count) send_random();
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
        uart_vif.pop = 0;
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
            fork
                uart_sender(seq_item.send_data, NORMAL);
                begin
                    if (seq_item.pop_with_push) begin  // push & pop 동시
                        @(posedge uart_vif.rx_done);
                        @(negedge uart_vif.clk);
                        seq_item.debug_print("DRV", "pop (with push)");
                        uart_vif.pop = 1;
                        @(negedge uart_vif.clk);
                        uart_vif.pop = 0;
                    end
                end
            join
            seq_item.debug_print("DRV", "frame send end");
            for (int i = 0; i < seq_item.interval; i++) begin
                #10;
            end
            fifo_pop(seq_item.pop_cnt);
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

    // pop n times (empty 여도 pop)
    task fifo_pop(int unsigned n);
        repeat (n) begin
            @(negedge uart_vif.clk);
            seq_item.debug_print("DRV", "pop");
            uart_vif.pop = 1;
            @(negedge uart_vif.clk);
            uart_vif.pop = 0;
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
        bit stop_ok;
        super.run_phase(phase);
        `uvm_info("MON_IN", " run pahse !", UVM_LOW)
        forever begin
            wait (!uart_vif.rx);  //wait : until rx 0,@ : edge
            seq_item = uart_seq_item::type_id::create("seq_mon_in");
            seq_item.debug_print("MON_IN", "start bit detected");
            uart_rx_collector(seq_item.send_data, stop_ok);
            if (!stop_ok) begin  // stop bit error -> DUT 도 버림, 기대값 안 보냄
                seq_item.debug_print("MON_IN", "stop bit error -> drop");
                wait (uart_vif.rx === 1'b1);  // line idle 까지 대기
                continue;
            end
            seq_item.interval = 0;  //test
            seq_item.rst      = uart_vif.rst;
            seq_item.kind     = NORMAL;
            seq_item.debug_print("MON_IN", "collect done -> scb");
            in_port.write(seq_item);
        end
    endtask

    //uart_rx_collector : to collect rx data, stop bit check
    task uart_rx_collector(output bit [7:0] expect_send_data, output bit stop_ok);

        #(BAUD_PERIOD / 2);
        for (int i = 0; i < 8; i++) begin
            #(BAUD_PERIOD);
            expect_send_data[i] = uart_vif.rx;
        end
        #(BAUD_PERIOD);
        stop_ok = (uart_vif.rx === 1'b1);  // stop bit 중앙에서 확인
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
    // rx_done, pop 따로 감시
    task run_phase(uvm_phase phase);
        super.run_phase(phase);
        `uvm_info("MON_OUT", " run pahse !", UVM_LOW)
        fork
            watch_rx_done();
            watch_pop();
        join
    endtask

    // fifo data count
    function int fifo_level();
        logic [1:0] diff = uart_vif.wptr - uart_vif.rptr;
        return uart_vif.full ? 4 : diff;
    endfunction

    task watch_rx_done();
        uart_seq_item item;
        forever begin
            @(posedge uart_vif.rx_done);
            item          = uart_seq_item::type_id::create("mon_out_rx");
            item.is_pop   = 0;
            item.rx_done  = uart_vif.rx_done;
            item.rx_data  = uart_vif.rx_data;
            item.was_full = uart_vif.full;
            item.level    = fifo_level();
            item.rst      = uart_vif.rst;
            item.debug_print("MON_OUT", "rx_done detected -> scb");
            out_port.write(item);
        end
    endtask

    task watch_pop();
        uart_seq_item item;
        forever begin
            @(posedge uart_vif.pop);
            item           = uart_seq_item::type_id::create("mon_out_pop");
            item.is_pop    = 1;
            item.bin       = uart_vif.bin;
            item.was_empty = uart_vif.empty;
            item.was_full  = uart_vif.full;
            item.with_push = uart_vif.rx_done;
            item.level     = fifo_level();
            item.rst       = uart_vif.rst;
            item.debug_print("MON_OUT", "pop detected -> scb");
            out_port.write(item);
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
    logic [7:0] rx_q[$];    // expect rx_data
    logic [7:0] fifo_q[$];  // fifo model (depth 4)

    int rx_pass, rx_fail = 0;
    int bin_pass, bin_fail = 0;
    int overflow, pop_empty, model_fail = 0;
    int push_pop = 0;
    int max_level = 0;

    function logic [4:0] ref_decode(logic [7:0] ascii);
        if (ascii >= 8'h30 && ascii <= 8'h39) return ascii - 8'h30;       // '0'~'9'
        else if (ascii >= 8'h41 && ascii <= 8'h46) return ascii - 8'h37;  // 'A'~'F'
        else if (ascii >= 8'h61 && ascii <= 8'h66) return ascii - 8'h57;  // 'a'~'f'
        else return 5'b10000;
    endfunction

    function void write_in(uart_seq_item t);
        rx_q.push_back(t.send_data);
        t.debug_print("SCB", "expect saved");
    endfunction

    function void write_out(uart_seq_item t);
        if (t.is_pop) check_pop(t);
        else check_rx_done(t);
    endfunction

    // rx_done : rx_data check, fifo model push
    function void check_rx_done(uart_seq_item t);
        logic [7:0] exp;
        if (rx_q.size() == 0) begin
            rx_fail++;
            `uvm_error("SCB", $sformatf("unexpected rx_done : rx_data=%h", t.rx_data))
            return;
        end
        exp = rx_q.pop_front();

        if (t.was_full != (fifo_q.size() == 4)) begin
            model_fail++;
            `uvm_error("SCB", $sformatf("full=%0d, model count=%0d", t.was_full, fifo_q.size()))
        end

        if (t.rx_data !== exp) begin
            rx_fail++;
            `uvm_error("SCB", $sformatf("rx_data FAIL : exp=%h, rx_data=%h", exp, t.rx_data))
            return;
        end
        rx_pass++;

        if (t.was_full) begin  // full -> drop
            overflow++;
        end else begin
            fifo_q.push_back(exp);
        end
        if (fifo_q.size() > max_level) max_level = fifo_q.size();
        `uvm_info("SCB", $sformatf("rx_data PASS : %h, full=%0d, fifo=%0d", t.rx_data, t.was_full, fifo_q.size()), UVM_LOW)
    endfunction

    // pop : bin check, fifo model pop
    function void check_pop(uart_seq_item t);
        logic [7:0] exp;
        logic [4:0] exp_bin;
        if (t.with_push) push_pop++;
        if (t.was_empty) begin  // empty pop -> ignore
            pop_empty++;
            // push 동시면 방금 들어온 1개가 모델에 있음
            if (fifo_q.size() != (t.with_push ? 1 : 0)) begin
                model_fail++;
                `uvm_error("SCB", $sformatf("empty=1, push=%0d, model count=%0d", t.with_push, fifo_q.size()))
            end
            return;
        end
        if (fifo_q.size() == 0) begin
            model_fail++;
            `uvm_error("SCB", "empty=0, model count=0")
            return;
        end
        exp     = fifo_q.pop_front();
        exp_bin = ref_decode(exp);
        if (t.bin === exp_bin) begin
            bin_pass++;
            `uvm_info("SCB", $sformatf("bin PASS : ascii=%h, bin=%h", exp, t.bin), UVM_LOW)
        end else begin
            bin_fail++;
            `uvm_error("SCB", $sformatf("bin FAIL : ascii=%h, exp=%h, bin=%h", exp, exp_bin, t.bin))
        end
    endfunction

    function void check_phase(uvm_phase phase);
        if (rx_q.size() != 0)
            `uvm_error("SCB", $sformatf("no rx_done : %0d frame", rx_q.size()))
    endfunction

    function void report_phase(uvm_phase phase);
        `uvm_info("SCB", $sformatf("rx_data pass=%0d fail=%0d", rx_pass, rx_fail), UVM_NONE)
        `uvm_info("SCB", $sformatf("bin     pass=%0d fail=%0d", bin_pass, bin_fail), UVM_NONE)
        `uvm_info("SCB", $sformatf("fifo    overflow=%0d empty_pop=%0d push_pop=%0d max=%0d model_fail=%0d",
                                   overflow, pop_empty, push_pop, max_level, model_fail), UVM_NONE)
        `uvm_info("SCB", $sformatf("RESULT : %s",
                                   (rx_fail == 0 && bin_fail == 0 && model_fail == 0 && rx_pass > 0) ? "PASS" : "FAIL"), UVM_NONE)
    endfunction
endclass

//coverage
class uart_rx_coverage extends uvm_subscriber #(uart_seq_item);
    `uvm_component_utils(uart_rx_coverage)
    uart_seq_item seq_item;

    covergroup cg_uart;
        cp_rx_data : coverpoint seq_item.rx_data iff (!seq_item.is_pop) {
            bins digit[]  = {[8'h30 : 8'h39]};
            bins upper[]  = {[8'h41 : 8'h46]};
            bins lower[]  = {[8'h61 : 8'h66]};
            bins etc_low  = {[8'h00 : 8'h2F]};
            bins etc_mid1 = {[8'h3A : 8'h40]};
            bins etc_mid2 = {[8'h47 : 8'h60]};
            bins etc_high = {[8'h67 : 8'hFF]};
        }
        cp_bin : coverpoint seq_item.bin iff (seq_item.is_pop && !seq_item.was_empty) {
            bins value[] = {[0 : 15]};
            bins invalid = {5'b10000};
        }
        cp_level : coverpoint seq_item.level {
            bins level[] = {[0 : 4]};
        }
        cp_event : coverpoint {seq_item.is_pop, seq_item.was_full, seq_item.was_empty} {
            bins rx_normal   = {3'b000};
            bins rx_overflow = {3'b010};
            bins pop_normal  = {3'b100};
            bins pop_empty   = {3'b101};
        }
        // push & pop 동시 (control_unit 2'b11)
        cp_push_pop : coverpoint {seq_item.was_full, seq_item.was_empty}
                      iff (seq_item.is_pop && seq_item.with_push) {
            bins mid   = {2'b00};
            bins full  = {2'b10};
            bins empty = {2'b01};
        }
    endgroup

    function new(string name = "uart_rx_cov", uvm_component parent);
        super.new(name, parent);
        cg_uart = new();
    endfunction

    function void write(uart_seq_item t);
        seq_item = t;
        cg_uart.sample();
    endfunction

    function void report_phase(uvm_phase phase);
        `uvm_info("COV", $sformatf("coverage = %.1f%% (rx_data %.1f%%, bin %.1f%%, level %.1f%%, event %.1f%%, push_pop %.1f%%)",
                                   cg_uart.get_coverage(), cg_uart.cp_rx_data.get_coverage(),
                                   cg_uart.cp_bin.get_coverage(), cg_uart.cp_level.get_coverage(),
                                   cg_uart.cp_event.get_coverage(), cg_uart.cp_push_pop.get_coverage()), UVM_NONE)
    endfunction
endclass

class uart_rx_environment extends uvm_env;
    `uvm_component_utils(uart_rx_environment)
    uart_agent_in agt_in;
    uart_agent_out agt_out;
    uart_rx_scoreboard scb;
    uart_rx_coverage cov;

    function new(string name = "uart_rx_env", uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        `uvm_info("[ENV]", "build pahse", UVM_LOW)
        agt_in = uart_agent_in::type_id::create("agt_in", this);
        agt_out = uart_agent_out::type_id::create("agt_out", this);
        scb = uart_rx_scoreboard::type_id::create("scb", this);
        cov = uart_rx_coverage::type_id::create("cov", this);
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

// base test : env 생성, 공통 설정
class uvm_test_uart extends uvm_test;
    `uvm_component_utils(uvm_test_uart)
    uart_rx_environment env;

    function new(string name = "uvm_test_uart", uvm_component parent);
        super.new(name, parent);
    endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        env = uart_rx_environment::type_id::create("env", this);
    endfunction

    virtual task run_seq();  // 자식 test 에서 정함
    endtask

    task run_phase(uvm_phase phase);
        `uvm_info("uvm test run", "run pahse", UVM_LOW)
        phase.raise_objection(this);
        run_seq();
        #1000;
        phase.drop_objection(this);
    endtask

    function void end_of_elaboration_phase(uvm_phase phase);
        // uvm_factory f = uvm_factory::get();
        uvm_root::get().print_topology();
        // f.print();
    endfunction
endclass

// scenario 1 : 기본 동작
class uvm_test_basic extends uvm_test_uart;
    `uvm_component_utils(uvm_test_basic)
    function new(string name = "uvm_test_basic", uvm_component parent);
        super.new(name, parent);
    endfunction
    task run_seq();
        uart_seq_basic seq = uart_seq_basic::type_id::create("seq");
        seq.start(env.agt_in.sqr);
    endtask
endclass

// scenario 2 : fifo 경계
class uvm_test_fifo extends uvm_test_uart;
    `uvm_component_utils(uvm_test_fifo)
    function new(string name = "uvm_test_fifo", uvm_component parent);
        super.new(name, parent);
    endfunction
    task run_seq();
        uart_seq_fifo seq = uart_seq_fifo::type_id::create("seq");
        seq.start(env.agt_in.sqr);
    endtask
endclass
module tb_uart_uvm ();
    import uart_rx_pkg::*;
    logic clk = 0;
    uart_interface uart_if (clk);
    uart_rx_fifo_decoder dut (
        .clk  (clk),
        .rst  (uart_if.rst),
        .rx   (uart_if.rx),     //from PC
        .pop  (uart_if.pop),
        .full (uart_if.full),
        .empty(uart_if.empty),
        .bin  (uart_if.bin)
    );
    // internal signal
    assign uart_if.rx_done = dut.w_rx_done;
    assign uart_if.rx_data = dut.w_rx_data;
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
        run_test("uvm_test_basic");     // +UVM_TESTNAME=uvm_test_fifo 로 바꿔서 실행

        $finish;
    end
endmodule