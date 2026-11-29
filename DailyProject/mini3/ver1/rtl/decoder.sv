`timescale 1ns / 1ps

module ascii_decoder (
    // input  logic       clk,
    // input  logic       rst,
    // input  logic       rx_done,
    input  logic [7:0] ascii,
    // output logic       enable,
    output logic [4:0] bin
);
    // assign enable = rx_done & (bin != 8'hFF);
    always_comb begin
        a_bin_legal :
        assert #0 (!bin[4] || bin[3:0] == 4'h0)
        else $error("[RTL_ASSERT] decoder : 정의되지 않은 bin=%b", bin);

        a_valid_iff_hex :
        assert #0 ($isunknown(ascii) ||
                   ((ascii inside {[8'h30:8'h39], [8'h41:8'h46], [8'h61:8'h66]}) == !bin[4]))
        else $error("[RTL_ASSERT] decoder : ascii=0x%02h 인데 bin=%b", ascii, bin);

        bin = 5'b10000;
        case (ascii)
            8'h30: bin = 5'h0;
            8'h31: bin = 5'h1;
            8'h32: bin = 5'h2;
            8'h33: bin = 5'h3;
            8'h34: bin = 5'h4;
            8'h35: bin = 5'h5;
            8'h36: bin = 5'h6;
            8'h37: bin = 5'h7;
            8'h38: bin = 5'h8;
            8'h39: bin = 5'h9;

            //대문자,소문자
            8'h41, 8'h61: bin = 5'ha;
            8'h42, 8'h62: bin = 5'hb;
            8'h43, 8'h63: bin = 5'hc;
            8'h44, 8'h64: bin = 5'hd;
            8'h45, 8'h65: bin = 5'he;
            8'h46, 8'h66: bin = 5'hf;

            default: bin = 5'b10000;
        endcase
    end

endmodule
