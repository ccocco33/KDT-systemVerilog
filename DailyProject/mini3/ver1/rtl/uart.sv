`timescale 1ns / 1ps
module uart_rx_fifo_decoder (
    input  clk,
    input  rst,
    input  rx,   //from PC
    input pop,
    output full,
    output empty,
    output [4:0]bin
);
    wire w_b_tick;
    wire w_rx_done;
    wire [7:0] w_rx_data, w_fifo_rx_pop_data;
    uart_rx U_UART_RX (
        .clk    (clk),
        .rst    (rst),
        .b_tick (w_b_tick),
        .rx     (rx),
        .rx_data(w_rx_data),
        .rx_done(w_rx_done)
    );
    fifo U_FIFO_RX (
        .clk      (clk),
        .rst      (rst),
        .push     (w_rx_done),           //from uart rx
        .pop      (pop),
        .push_data(w_rx_data),
        .pop_data (w_fifo_rx_pop_data),
        .full     (full),
        .empty    (empty)
    );
 ascii_decoder U_ASCII_DECODER(
    // .rx_done(),
    .ascii(w_fifo_rx_pop_data),
    // .enable(),
    .bin(bin)
);

    baud_tick_gen U_BAUD_TICK_GEN (
        .clk   (clk),
        .rst   (rst),
        .b_tick(w_b_tick)
    );
endmodule

module baud_tick_gen (
    input      clk,
    input      rst,
    output reg b_tick
);
    // parameter F_COUNT = 100_000_000 / 9600;
    parameter F_COUNT = 100_000_000 / (9600 * 16);
    reg [$clog2(F_COUNT) -1:0] counter_reg;
    //100Mhz -> 9600hz
    always @(posedge clk, posedge rst) begin
        if (rst) begin
            counter_reg <= 0;
            b_tick      <= 1'b0;
        end else begin
            counter_reg <= counter_reg + 1;
            if (counter_reg == F_COUNT - 1) begin
                counter_reg <= 0;
                b_tick      <= 1'b1;
            end else begin
                b_tick <= 1'b0;
            end
        end
    end

`ifndef SYNTHESIS
    //==================== 설계 의도 assertion (합성 제외) ====================
    // b_tick 은 1 클럭 펄스
    a_btick_pulse :
    assert property (@(posedge clk) disable iff (rst) b_tick |=> !b_tick)
    else $error("[RTL_ASSERT] baud_tick_gen : b_tick 이 1클럭보다 길다");

    // counter 는 0 ~ F_COUNT-1 만 돈다
    a_cnt_range :
    assert property (@(posedge clk) disable iff (rst) counter_reg < F_COUNT)
    else $error("[RTL_ASSERT] baud_tick_gen : counter=%0d >= F_COUNT", counter_reg);
`endif
endmodule
