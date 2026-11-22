`timescale 1ns / 1ps
module uart_loopback_decoder (
    input  clk,
    input  rst,
    input  rx,   //from PC
    output tx    //to PC
);
    wire w_b_tick, w_rx_done;
    wire w_enable;
    wire [7:0] w_rx_data, w_bin;
    ascii_decoder U_ASCII_DECODER (
        .rx_done(w_rx_done),
        .ascii(w_rx_data),
        .enable(w_enable),
        .bin(w_bin)
    );

    uart_rx U_UART_RX (
        .clk    (clk),
        .rst    (rst),
        .b_tick (w_b_tick),
        .rx     (rx),
        .rx_data(w_rx_data),
        .rx_done(w_rx_done)
    );

    //uart tx
    uart_tx U_UART_TX (
        .clk     (clk),
        .rst     (rst),
        .tx_start(w_enable),
        .tx_data (w_bin),
        .b_tick  (w_b_tick),
        .tx      (tx),
        .tx_busy ()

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
endmodule
