`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;

// ============================================================================
// 1. 인터페이스 (DUT와 UVM 테스트벤치를 연결하는 핀 신호 묶음)
// ============================================================================
interface uart_if (input logic clk, input logic rst_n);
  logic tx_out; // DUT에서 송신하는 핀
  logic rx_in;  // DUT로 수신되는 핀 (루프백 연결 대상)
endinterface

// ============================================================================
// 2. 예시 DUT: tx_out을 rx_in으로 루프백하고, 수신 바이트를 그대로 tx_out으로 내보내는 단순 모델
//    (실제 UART RX/TX 블록이 있다면 tx_out <-> rx_in 핀이 연결된 형태로 대체)
// ============================================================================
module uart_loopback_dut (
  input  logic clk,
  input  logic rst_n,
  input  logic rx_in,
  output logic tx_out
);
  // 학습용 단순 통과(pass-through) 루프백 모델
  // 실제 하드웨어에서는 RX 직렬 수신 -> 병렬화 -> TX 직렬 송신 과정이 들어갑니다.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      tx_out <= 1'b1; // UART idle 상태는 보통 High(1)
    else
      tx_out <= rx_in;
  end
endmodule

// ============================================================================
// 3. Transaction (검증할 데이터 단위: 8비트 UART 데이터)
// ============================================================================
class uart_item extends uvm_sequence_item;
  rand bit [7:0] data; // 전송할 8비트 데이터

  // Factory 등록 및 필드 매크로 (print, copy, compare 등 지원)
  `uvm_object_utils_begin(uart_item)
    `uvm_field_int(data, UVM_ALL_ON)
  `uvm_object_utils_end

  function new(string name = "uart_item");
    super.new(name);
  endfunction
endclass

// ============================================================================
// 4. Sequence (테스트 시나리오: 여러 개의 uart_item을 생성해 전송)
// ============================================================================
class uart_loopback_seq extends uvm_sequence #(uart_item);
  `uvm_object_utils(uart_loopback_seq)

  rand int num_txns = 5; // 보낼 데이터 개수

  constraint c_num_txns { num_txns inside {[3:10]}; }

  function new(string name = "uart_loopback_seq");
    super.new(name);
  endfunction

  virtual task body();
    uart_item req;
    repeat (num_txns) begin
      req = uart_item::type_id::create("req"); // Factory를 통한 객체 생성
      start_item(req);                        // Sequencer와 동기화 시작
      if (!req.randomize()) begin
        `uvm_fatal("SEQ", "Randomization failed")
      end
      `uvm_info("SEQ", $sformatf("Generated TX data: 8'h%02h", req.data), UVM_LOW)
      finish_item(req);                       // Driver가 가져가 처리할 때까지 대기
    end
  endtask
endclass

// ============================================================================
// 5. Sequencer (Sequence에서 만든 item을 중재해 Driver로 전달)
// ============================================================================
class uart_sequencer extends uvm_sequencer #(uart_item);
  `uvm_component_utils(uart_sequencer)

  function new(string name = "uart_sequencer", uvm_component parent = null);
    super.new(name, parent);
  endfunction
endclass

// ============================================================================
// 6. Driver (트랜잭션을 받아 핀 신호(rx_in)로 구동)
//    * 여기서는 이해를 돕기 위해 8비트를 1비트씩(LSB first, start/stop bit) 구동하는
//      간단한 비트-뱅잉(bit-banging) 형태로 작성했습니다.
// ============================================================================
class uart_driver extends uvm_driver #(uart_item);
  `uvm_component_utils(uart_driver)

  virtual uart_if vif;
  int bit_clks = 4; // 1비트당 클럭 수 (시뮬레이션 속도 위해 작게 설정)

  function new(string name = "uart_driver", uvm_component parent = null);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    // config_db에서 가상 인터페이스 핸들을 가져옴
    if (!uvm_config_db#(virtual uart_if)::get(this, "", "vif", vif)) begin
      `uvm_fatal("DRV", "Failed to get virtual interface 'vif'")
    end
  endfunction

  virtual task run_phase(uvm_phase phase);
    uart_item req;

    // 리셋 대기 및 초기값(Idle = 1) 설정
    vif.rx_in <= 1'b1;
    @(posedge vif.rst_n);
    @(posedge vif.clk);

    forever begin
      seq_item_port.get_next_item(req); // Sequencer에서 다음 item 수신
      drive_uart_frame(req.data);       // 핀 레벨로 UART 프레임 송신
      seq_item_port.item_done();        // 처리 완료 알림
    end
  endtask

  // Start(0) + Data[7:0] (LSB first) + Stop(1) 구동
  virtual task drive_uart_frame(bit [7:0] data);
    // 1. Start bit (0)
    vif.rx_in <= 1'b0;
    repeat (bit_clks) @(posedge vif.clk);

    // 2. 8-bit Data (LSB first)
    for (int i = 0; i < 8; i++) begin
      vif.rx_in <= data[i];
      repeat (bit_clks) @(posedge vif.clk);
    end

    // 3. Stop bit (1)
    vif.rx_in <= 1'b1;
    repeat (bit_clks) @(posedge vif.clk);
  endtask
endclass

// ============================================================================
// 7. Monitor (핀 신호를 관찰해 트랜잭션으로 변환 후 Analysis Port로 방송)
//    * 루프백 검증을 위해 TX로 들어간 값(rx_in)과 루프백되어 나온 값(tx_out)을
//      모두 캡처할 수 있도록 구성했습니다.
// ============================================================================
class uart_monitor extends uvm_monitor;
  `uvm_component_utils(uart_monitor)

  virtual uart_if vif;
  int bit_clks = 4;

  // Scoreboard 등으로 트랜잭션을 내보내는 포트
  uvm_analysis_port #(uart_item) tx_ap; // 입력(RX_IN) 프레임 관찰용
  uvm_analysis_port #(uart_item) rx_ap; // 루프백 출력(TX_OUT) 프레임 관찰용

  function new(string name = "uart_monitor", uvm_component parent = null);
    super.new(name, parent);
    tx_ap = new("tx_ap", this);
    rx_ap = new("rx_ap", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual uart_if)::get(this, "", "vif", vif)) begin
      `uvm_fatal("MON", "Failed to get virtual interface 'vif'")
    end
  endfunction

  virtual task run_phase(uvm_phase phase);
    @(posedge vif.rst_n);

    // rx_in 라인과 tx_out 라인을 병렬로 관찰
    fork
      monitor_line(1'b0, tx_ap); // sel=0 -> vif.rx_in 관찰
      monitor_line(1'b1, rx_ap); // sel=1 -> vif.tx_out 관찰
    join
  endtask

  // sel=0이면 vif.rx_in, sel=1이면 vif.tx_out에서 프레임을 디코딩
  virtual task monitor_line(bit sel, uvm_analysis_port #(uart_item) ap);
    uart_item item;
    bit [7:0] captured;

    forever begin
      // Start bit(0) 하강/로우 감지 대기
      if (sel == 1'b0)
        wait (vif.rx_in === 1'b0);
      else
        wait (vif.tx_out === 1'b0);

      // 비트 중앙 샘플링을 위해 half bit_clks 이동
      repeat (bit_clks / 2) @(posedge vif.clk);

      // 각 데이터 비트 샘플링 (LSB first)
      for (int i = 0; i < 8; i++) begin
        repeat (bit_clks) @(posedge vif.clk);
        captured[i] = (sel == 1'b0) ? vif.rx_in : vif.tx_out;
      end

      // Stop bit 위치까지 이동
      repeat (bit_clks) @(posedge vif.clk);

      // 트랜잭션 생성 및 전송
      item = uart_item::type_id::create("item");
      item.data = captured;
      `uvm_info("MON", $sformatf("[%s] Captured byte: 8'h%02h",
                                 (sel == 1'b0) ? "RX_IN" : "TX_OUT", item.data), UVM_MEDIUM)
      ap.write(item);
    end
  endtask
endclass

// ============================================================================
// 8. Scoreboard (보낸 데이터와 루프백되어 돌아온 데이터를 FIFO로 비교)
// ============================================================================
class uart_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(uart_scoreboard)

  // Monitor의 두 포트와 연결할 Analysis Export
  uvm_analysis_imp_tx #(uart_item, uart_scoreboard) tx_imp;
  uvm_analysis_imp_rx #(uart_item, uart_scoreboard) rx_imp;

  uart_item tx_queue[$]; // 송신된 데이터 큐
  int match_cnt = 0;
  int mismatch_cnt = 0;

  function new(string name = "uart_scoreboard", uvm_component parent = null);
    super.new(name, parent);
    tx_imp = new("tx_imp", this);
    rx_imp = new("rx_imp", this);
  endfunction

  // tx_ap에서 호출되는 콜백 (루프백 입력 데이터 저장)
  virtual function void write_tx(uart_item item);
    uart_item cloned;
    $cast(cloned, item.clone());
    tx_queue.push_back(cloned);
  endfunction

  // rx_ap에서 호출되는 콜백 (루프백 출력 데이터와 비교)
  virtual function void write_rx(uart_item item);
    uart_item exp_item;
    if (tx_queue.size() == 0) begin
      `uvm_error("SB", $sformatf("Unexpected loopback data received: 8'h%02h", item.data))
      mismatch_cnt++;
      return;
    end

    exp_item = tx_queue.pop_front();
    if (exp_item.data === item.data) begin
      match_cnt++;
      `uvm_info("SB", $sformatf("PASS! Loopback matched: 8'h%02h", item.data), UVM_LOW)
    end else begin
      mismatch_cnt++;
      `uvm_error("SB", $sformatf("FAIL! Expected 8'h%02h, got 8'h%02h",
                                 exp_item.data, item.data))
    end
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("SB_REPORT", $sformatf("Summary -> MATCH: %0d, MISMATCH: %0d, PENDING: %0d",
                                      match_cnt, mismatch_cnt, tx_queue.size()), UVM_LOW)
    if (tx_queue.size() > 0) begin
      `uvm_error("SB_REPORT", "Some transmitted items did not return via loopback!")
    end
  endfunction
endclass

// `uvm_analysis_imp`를 두 개 쓰기 위한 접미사 매크로 선언
`uvm_analysis_imp_decl(_tx)
`uvm_analysis_imp_decl(_rx)

// ============================================================================
// 9. Agent (Sequencer, Driver, Monitor를 하나로 묶음)
// ============================================================================
class uart_agent extends uvm_agent;
  `uvm_component_utils(uart_agent)

  uart_sequencer sqr;
  uart_driver    drv;
  uart_monitor   mon;

  function new(string name = "uart_agent", uvm_component parent = null);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    sqr = uart_sequencer::type_id::create("sqr", this);
    drv = uart_driver::type_id::create("drv", this);
    mon = uart_monitor::type_id::create("mon", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    // Driver와 Sequencer 연결
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass

// ============================================================================
// 10. Env (Agent와 Scoreboard를 포함하고 연결)
// ============================================================================
class uart_env extends uvm_env;
  `uvm_component_utils(uart_env)

  uart_agent      agt;
  uart_scoreboard sb;

  function new(string name = "uart_env", uvm_component parent = null);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    agt = uart_agent::type_id::create("agt", this);
    sb  = uart_scoreboard::type_id::create("sb", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    // Monitor의 두 분석 포트를 Scoreboard의 입력 포트에 연결
    agt.mon.tx_ap.connect(sb.tx_imp);
    agt.mon.rx_ap.connect(sb.rx_imp);
  endfunction
endclass

// ============================================================================
// 11. Test (Env 생성 및 Sequence 실행, Objection으로 종료 제어)
// ============================================================================
class uart_loopback_test extends uvm_test;
  `uvm_component_utils(uart_loopback_test)

  uart_env env;

  function new(string name = "uart_loopback_test", uvm_component parent = null);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    env = uart_env::type_id::create("env", this);
  endfunction

  virtual task run_phase(uvm_phase phase);
    uart_loopback_seq seq;

    phase.raise_objection(this); // 시뮬레이션 종료 방지

    seq = uart_loopback_seq::type_id::create("seq");
    seq.num_txns = 6;
    seq.start(env.agt.sqr); // Sequencer에 Sequence 시작

    #200ns; // 루프백 데이터가 Monitor와 Scoreboard까지 전달될 여유 시간

    phase.drop_objection(this);  // 시뮬레이션 종료 허용
  endtask
endclass

// ============================================================================
// 12. Top Module (클럭/리셋 생성, 인터페이스 연결, DUT 인스턴스화, run_test 호출)
// ============================================================================
module tb_top;
  logic clk;
  logic rst_n;

  // 100MHz 클럭 생성 (주기 10ns)
  initial begin
    clk = 1'b0;
    forever #5ns clk = ~clk;
  end

  // Active-low 리셋 생성
  initial begin
    rst_n = 1'b0;
    #25ns;
    rst_n = 1'b1;
  end

  // 인터페이스 및 DUT 연결
  uart_if u_if (.clk(clk), .rst_n(rst_n));

  uart_loopback_dut dut (
    .clk   (clk),
    .rst_n (rst_n),
    .rx_in (u_if.rx_in),
    .tx_out(u_if.tx_out)
  );

  initial begin
    // 가상 인터페이스를 전체 UVM 계층에 등록
    uvm_config_db#(virtual uart_if)::set(null, "*", "vif", u_if);

    // 테스트 시작
    run_test("uart_loopback_test");
  end
endmodule