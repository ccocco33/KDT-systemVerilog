`timescale 1ns / 1ps
// module ascii_decoder (
//     input            clk,
//     input            rst,
//     input            enable,
//     input      [7:0] ascii,
//     output reg       pop,
//     output reg [7:0] bin
// );
//     reg [7:0] data_reg, data_next;

//     always @(posedge clk, posedge rst) begin
//         if (rst) begin
//             data_reg <= 0;
//         end else begin
//             data_reg <= data_next;
//         end
//     end
//     always @(*) begin
//         bin = 8'h0;
//         pop = 1'b0;
//         data_next = data_reg;

//         if (enable) begin
//             data_next = ascii;
//             pop = 1'b1;
//         end else begin
//             case (data_reg)
//                 8'h30: bin = 8'h0;
//                 8'h31: bin = 8'h1;
//                 8'h32: bin = 8'h2;
//                 8'h33: bin = 8'h3;
//                 8'h34: bin = 8'h4;
//                 8'h35: bin = 8'h5;
//                 8'h36: bin = 8'h6;
//                 8'h37: bin = 8'h7;
//                 8'h38: bin = 8'h8;
//                 8'h39: bin = 8'h9;

//                 //대문자,소문자
//                 8'h41, 8'h61: bin = 8'ha;
//                 8'h42, 8'h62: bin = 8'hb;
//                 8'h43, 8'h63: bin = 8'hc;
//                 8'h44, 8'h64: bin = 8'hd;
//                 8'h45, 8'h65: bin = 8'he;
//                 8'h46, 8'h66: bin = 8'hf;

//                 default: bin = 8'hFF;
//             endcase
//         end
//     end
// endmodule

module ascii_decoder (
    // input  logic       clk,
    // input  logic       rst,
    // input  logic       rx_done,
    input  logic [7:0] ascii,
    // output logic       enable,
    output logic [7:0] bin
);
    // assign enable = rx_done & (bin != 8'hFF);
    always_comb begin
        bin = 8'hFF;
        case (ascii)
            8'h30: bin = 8'h0;
            8'h31: bin = 8'h1;
            8'h32: bin = 8'h2;
            8'h33: bin = 8'h3;
            8'h34: bin = 8'h4;
            8'h35: bin = 8'h5;
            8'h36: bin = 8'h6;
            8'h37: bin = 8'h7;
            8'h38: bin = 8'h8;
            8'h39: bin = 8'h9;

            //대문자,소문자
            8'h41, 8'h61: bin = 8'ha;
            8'h42, 8'h62: bin = 8'hb;
            8'h43, 8'h63: bin = 8'hc;
            8'h44, 8'h64: bin = 8'hd;
            8'h45, 8'h65: bin = 8'he;
            8'h46, 8'h66: bin = 8'hf;

            default: bin = 8'hFF;
        endcase
    end
endmodule
