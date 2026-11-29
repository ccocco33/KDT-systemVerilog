`timescale 1ns / 1ps
`include "uvm_macros.svh"
//==============================================================================
// 수업 코드 기반 UART RX UVM 테스트벤치
//   DUT : uart_rx_fifo_decoder  (uart_rx -> fifo -> ascii_decoder)
//   검증 목표
//     1. rx 로 보낸 문자 -> 디코더 출력 bin 이 맞는지
//     2. rx 로 보낸 값 = uart_rx 출력 rx_data 인지
//
//   [수정] : 수업 코드에서 바꾼 부분
//   [추가] : 새로 넣은 부분
//==============================================================================

package uart_rx_pkg;
    import uvm_pkg::*;

    parameter BAUD_CLK = (100_000_000 / 9600);
    parameter BAUD_PERIOD = BAUD_CLK * 10;
    parameter BAUD_FASTER = BAUD_PERIOD - (BAUD_PERIOD / 20);
    parameter BAUD_SLOWER = BAUD_PERIOD + (BAUD_PERIOD / 20);
    typedef enum bit [1:0] {
        FASTER,
        NORMAL,
        SLOWER
    } kind_e;
endpackage


import uvm_pkg::*;
import uart_rx_pkg::*;
interface uart_interface (
    input clk
);
    logic rst;
    logic rx;
    logic rx_done;      // DUT 내부 신호 (top 에서 연결)
    logic [7:0] rx_data;  // DUT 내부 신호 (top 에서 연결)
    logic pop;          // [추가] fifo pop
    logic full;         // [추가]
    logic empty;        // [추가]
    logic [4:0] bin;    // [추가] decoder 출력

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
    function void debug_print(string name);
        `uvm_info(name, $sformatf(
                  "send_data = %h,interval = %d,kind = %d,rst = %d,rx_done =%d,rx_data = %h, bin = %h",  // [수정] bin 추가, hex 출력
                  send_data,
                  interval,
                  kind,
                  rst,
                  rx_done,
                  rx_data,
                  bin
                  ), UVM_MEDIUM)
    endfunction
endclass
//sequence
class uart_rx_sequence extends uvm_sequence #(uart_seq_item);
    `uvm_object_utils(uart_rx_sequence)
    uart_seq_item seq_item;

    int run_count = 50;  // [수정] 2 -> 50
    function new(string name = "uart_rx_seq");
        super.new(name);
    endfunction

    task body();
        `uvm_info("SEQ", " body", UVM_LOW)
        seq_item = uart_seq_item::type_id::create("uart_seq_item");
        repeat (run_count) begin
            start_item(
                seq_item);  //request wait until calling from driver request
            if (!seq_item.randomize())
                `uvm_fatal("SEQ", "fail seq_item randomize")
            seq_item.debug_print("SEQ");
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
            @(negedge uart_vif.clk);
            uart_vif.rst = 0;
            uart_sender(seq_item.send_data, NORMAL);
            for (int i = 0; i < seq_item.interval; i++) begin
                #10;
            end
            fifo_pop();  // [추가] 받은 데이터를 fifo 에서 꺼냄 -> 이때 bin 이 나옴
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
            uart_vif.pop = 1;
            @(negedge uart_vif.clk);
            uart_vif.pop = 0;
        end else begin
            `uvm_error("DRV", "fifo 가 비어있음 : 프레임을 못 받음")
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
            seq_item = uart_seq_item::type_id::create("seq_mon_in");  // [수정] 매번 새 객체
            uart_rx_collector(seq_item.send_data);
            seq_item.interval = 0;  //test
            seq_item.rst      = uart_vif.rst;
            seq_item.kind     = NORMAL;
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
    // 1. rx_done 이 1 이 되면 rx_data 저장           (목표 2)
    // 2. pop 이 1 이 되면 그때의 bin 저장             (목표 1)
    // 3. scb write
    task run_phase(uvm_phase phase);
        super.run_phase(phase);
        `uvm_info("MON_OUT", " run pahse !", UVM_LOW)
        forever begin
            @(posedge uart_vif.rx_done);  // [수정] @(rx_done) 은 0->1, 1->0 둘 다 잡아서 2번 write 됨
            seq_item          = uart_seq_item::type_id::create("seq_mon_out");  // [수정] 매번 새 객체
            seq_item.rx_done  = uart_vif.rx_done;
            seq_item.rx_data  = uart_vif.rx_data;
            @(posedge uart_vif.pop);       // [추가] pop 순간 = fifo 맨 앞 데이터가 디코딩된 값
            seq_item.bin      = uart_vif.bin;
            seq_item.interval = 0;  //test
            seq_item.rst      = uart_vif.rst;
            seq_item.kind     = NORMAL;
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

    // [추가] 기대 bin 계산 (참조 모델)
    //   DUT 의 case 문을 그대로 베끼지 않고 계산식으로 작성 -> 같은 실수를 반복하지 않게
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
        t.debug_print("SCB");
    endfunction
    function void write_out(uart_seq_item t);
        // pass/fail
        total_cnt++;  // [추가]
        // [수정] rx_data(목표 2) 와 bin(목표 1) 둘 다 비교, 실패하면 uvm_error
        if (expect_data == t.rx_data && expect_bin == t.bin) begin
            pass_cnt++;
            `uvm_info("SCB", $sformatf("PASS : send=%h rx_data=%h bin=%h", expect_data, t.rx_data, t.bin), UVM_LOW)
        end else begin
            fail_cnt++;
            `uvm_error("SCB", $sformatf("FAIL : send=%h rx_data=%h (기대 %h), bin=%h (기대 %h)",
                                        expect_data, t.rx_data, expect_data, t.bin, expect_bin))
        end
        t.debug_print("SCB");
    endfunction

    // [추가] 마지막에 결과 요약
    function void report_phase(uvm_phase phase);
        `uvm_info("SCB", $sformatf("\n===== total=%0d pass=%0d fail=%0d : %s =====",
                                   total_cnt, pass_cnt, fail_cnt,
                                   (fail_cnt == 0 && total_cnt > 0) ? "TEST PASS" : "TEST FAIL"), UVM_NONE)
    endfunction
endclass

class uart_rx_environment extends uvm_env;
    `uvm_component_utils(uart_rx_environment)
    uart_agent_in agt_in;
    uart_agent_out agt_out;
    uart_rx_scoreboard scb;

    function new(string name = "uart_rx_env", uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        `uvm_info("[ENV]", "build pahse", UVM_LOW)
        agt_in = uart_agent_in::type_id::create("agt_in", this);
        agt_out = uart_agent_out::type_id::create("agt_out", this);
        scb = uart_rx_scoreboard::type_id::create("scb", this);
    endfunction
    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        `uvm_info("ENV", "connect pahse", UVM_LOW)
        // To connect mon_in analysis_port -> scb analysis_imp_in : write_in
        agt_in.mon_in.in_port.connect(scb.imp_in);
        agt_out.mon_out.out_port.connect(scb.imp_out);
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
        #1000;  // [추가] 마지막 결과가 scoreboard 에 도착할 시간
        phase.drop_objection(this);
    endtask

    function void end_of_elaboration_phase(uvm_phase phase);
        // uvm_factory f = uvm_factory::get();
        uvm_root::get().print_topology();
        // f.print();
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

    always #5 clk = ~clk;

    initial begin
        uvm_config_db#(virtual uart_interface)::set(null, "*", "uart_vif",
                                                    uart_if);
        // `uvm_fatal("tb_uart_uvm"," Cant't set uart interface")
        run_test("uvm_test_uart");
        $finish;
    end
endmodule