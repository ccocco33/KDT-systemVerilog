`timescale 1ns / 1ps

module uart_rx (
    input clk,
    input rst,
    input b_tick,
    input rx,
    output [7:0] rx_data,
    output rx_done
);

    localparam [1:0] IDLE = 2'b00, START = 2'b01, DATA = 2'b10, STOP = 2'b11;
    reg [1:0] n_state, c_state;
    reg [3:0] b_tick_cnt, b_tick_cnt_next;
    reg [2:0] bit_cnt, bit_cnt_next;
    reg rx_done_reg, rx_done_next;
    reg [7:0] data_reg, data_next;
    assign rx_data = data_reg;
    assign rx_done = rx_done_reg;

    reg rx_s1, rx_s2;
    always @(posedge clk, posedge rst) begin
        if (rst) begin
            c_state        <= IDLE;
            b_tick_cnt     <= 4'h0;
            bit_cnt        <= 3'h0;
            rx_done_reg    <= 1'b0;
            data_reg       <= 8'h0;
            {rx_s2, rx_s1} <= 2'b11;
        end else begin
            c_state        <= n_state;
            b_tick_cnt     <= b_tick_cnt_next;
            bit_cnt        <= bit_cnt_next;
            rx_done_reg    <= rx_done_next;
            data_reg       <= data_next;
            {rx_s2, rx_s1} <= {rx_s1, rx};
        end
    end
    //next, output
    always @(*) begin
        n_state         = c_state;
        b_tick_cnt_next = b_tick_cnt;
        bit_cnt_next    = bit_cnt;
        rx_done_next    = rx_done_reg;
        data_next       = data_reg;

        // bit_cnt=3'b0;
        // data_reg=8'b0;
        // b_tick_cnt =3'b0;
        case (c_state)
            IDLE: begin
                b_tick_cnt_next = 0;
                rx_done_next    = 1'b0;
                if (b_tick) begin
                    if (!rx_s2) begin
                        n_state = START;
                    end
                end
            end
            START: begin
                if (b_tick) begin
                    if (b_tick_cnt == 7) begin
                        if (rx_s2) begin
                            n_state = IDLE;
                        end else begin
                            b_tick_cnt_next = 0;
                            bit_cnt_next    = 0;
                            data_next       = 8'h00;
                            n_state         = DATA;
                        end
                    end else begin
                        b_tick_cnt_next = b_tick_cnt + 1;
                        // end
                    end
                end
            end
            DATA: begin
                if (b_tick) begin
                    if (b_tick_cnt == 15) begin
                        b_tick_cnt_next = 0;
                        data_next = {rx_s2, data_reg[7:1]};
                        if (bit_cnt == 7) begin
                            n_state = STOP;
                        end else begin
                            bit_cnt_next = bit_cnt + 1;
                        end
                    end else begin
                        b_tick_cnt_next = b_tick_cnt + 1;
                    end
                end
            end
            STOP: begin
                if (b_tick) begin
                    if (b_tick_cnt == 15) begin
                        if (rx_s2) begin
                            rx_done_next = 1'b1;
                            n_state      = IDLE;
                        end else begin
                            n_state = IDLE;
                        end
                    end else begin
                        b_tick_cnt_next = b_tick_cnt + 1;
                    end
                end
            end

        endcase
    end

    // rx_done 은 1 클럭 펄스
    a_rx_done_pulse :
    assert property (@(posedge clk) disable iff (rst) rx_done_reg |=> !rx_done_reg)
    else $error("[RTL_ASSERT] uart_rx : rx_done 이 1클럭보다 길다");

    // DATA -> STOP 은 8 bit 를 다 받은 뒤에만
    a_data_to_stop :
    assert property (@(posedge clk) disable iff (rst)
        (c_state == DATA && n_state == STOP) |-> (bit_cnt == 7))
    else $error("[RTL_ASSERT] uart_rx : bit_cnt=%0d 에서 STOP 으로 이동", bit_cnt);

endmodule
