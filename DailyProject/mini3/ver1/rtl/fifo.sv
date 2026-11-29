`timescale 1ns / 1ps
module fifo #(
    parameter DEPTH = 4,
    D_BIT_WIDTH = 8,
    A_BIT_WIDTH = $clog2(DEPTH)
) (
    input                     clk,
    input                     rst,
    input                     push,
    input                     pop,
    input  [D_BIT_WIDTH -1:0] push_data,
    output [D_BIT_WIDTH -1:0] pop_data,
    output                    full,
    output                    empty
);

    wire [A_BIT_WIDTH-1:0] w_wptr,w_rptr;
    
    register_file #(
        .DEPTH      (DEPTH),
        .D_BIT_WIDTH(D_BIT_WIDTH)
    ) U_REG_FILE (
        .clk  (clk),
        .we   ((~full&push)),
        .wdata(push_data),
        .waddr(w_wptr),
        .raddr(w_rptr),
        .rdata(pop_data)
    );

    control_unit #(
        .A_BIT_WIDTH(A_BIT_WIDTH)
    ) U_CONTROL_UNIT (
        .clk  (clk),
        .rst  (rst),
        .push (push),
        .pop  (pop),
        .wptr (w_wptr),
        .rptr (w_rptr),
        .full (full),
        .empty(empty)
    );

endmodule

module register_file #(
    parameter DEPTH = 4,
    A_BIT_WIDTH = $clog2(DEPTH),
    D_BIT_WIDTH = 8
) (
    input                     clk,
    input                     we,
    input  [ D_BIT_WIDTH-1:0] wdata,
    input  [A_BIT_WIDTH -1:0] waddr,
    input  [A_BIT_WIDTH -1:0] raddr,
    output [ D_BIT_WIDTH-1:0] rdata
);

    reg [D_BIT_WIDTH-1:0] register_file[0:DEPTH-1];

    //write SL
    always @(posedge clk) begin
        if (we) begin
            register_file[waddr] <= wdata;
        end else begin
            //무시
        end
    end

    //read CL
    assign rdata = register_file[raddr];

`ifndef SYNTHESIS
    //==================== 설계 의도 assertion (합성 제외) ====================
    // 쓰기할 때 주소/데이터에 X 가 있으면 안 됨
    a_wr_known :
    assert property (@(posedge clk) we |-> !$isunknown({waddr, wdata}))
    else $error("[RTL_ASSERT] register_file : X 쓰기 waddr=%b wdata=%b", waddr, wdata);
`endif
endmodule

module control_unit #(
    parameter A_BIT_WIDTH = 2
) (
    input                    clk,
    input                    rst,
    input                    push,
    input                    pop,
    output [A_BIT_WIDTH-1:0] wptr,
    output [A_BIT_WIDTH-1:0] rptr,
    output                   full,
    output                   empty
);
    reg [A_BIT_WIDTH-1:0] wptr_reg, wptr_next, rptr_reg, rptr_next;

    reg full_reg, full_next;
    reg empty_reg, empty_next;

    assign wptr  = wptr_reg;
    assign rptr  = rptr_reg;
    assign full  = full_reg;
    assign empty = empty_reg;


    always @(posedge clk, posedge rst) begin
        if (rst) begin
            wptr_reg  <= 1'b0;
            rptr_reg  <= 1'b0;
            full_reg  <= 1'b0;
            empty_reg <= 1'b1;
        end else begin
            wptr_reg  <= wptr_next;
            rptr_reg  <= rptr_next;
            full_reg  <= full_next;
            empty_reg <= empty_next;
        end
    end

    //next,output
    always @(*) begin
        wptr_next  = wptr_reg;
        rptr_next  = rptr_reg;
        full_next  = full_reg;
        empty_next = empty_reg;

        //{}결합
        case ({
            push, pop
        })
            // 2'b00: 그냥 아무일도 일어나지 않는다. 

            2'b10: begin
                if (!full_reg) begin
                    empty_next = 1'b0;
                    wptr_next  = wptr_reg + 1;
                    if (wptr_next == rptr_reg) begin
                        full_next = 1'b1;
                    end
                end
            end

            2'b01: begin
                if (!empty_reg) begin
                    full_next = 1'b0;
                    rptr_next = rptr_reg + 1;
                    if (rptr_next == wptr_reg) begin
                        empty_next = 1'b1;
                    end
                end
            end

            2'b11: begin
                //push/pop 동시
                if (full_reg) begin
                    rptr_next = rptr_reg + 1;  //full일때는 read만
                    full_next = 1'b0;
                end else if (empty_reg) begin
                    wptr_next  = wptr_reg + 1;
                    empty_next = 1'b0;
                end else begin //규약만 잘 지켜진다면 여기 else부분만 필요함
                    wptr_next = wptr_reg + 1;
                    rptr_next = rptr_reg + 1;
                end
            end
        endcase
    end

`ifndef SYNTHESIS
    //==================== 설계 의도 assertion (합성 제외) ====================
    // full 과 empty 는 동시에 1 이 될 수 없다
    a_not_full_and_empty :
    assert property (@(posedge clk) disable iff (rst) !(full_reg && empty_reg))
    else $error("[RTL_ASSERT] fifo : full 과 empty 가 동시에 1");

    // full 이나 empty 일 때는 두 포인터가 같아야 한다
    a_ptr_equal :
    assert property (@(posedge clk) disable iff (rst)
        (full_reg || empty_reg) |-> (wptr_reg == rptr_reg))
    else $error("[RTL_ASSERT] fifo : full/empty 인데 wptr=%0d rptr=%0d", wptr_reg, rptr_reg);

    // 포인터는 한 클럭에 최대 1 칸만 움직인다
    a_wptr_step :
    assert property (@(posedge clk) disable iff (rst)
        (wptr_reg != $past(wptr_reg)) |-> (wptr_reg == A_BIT_WIDTH'($past(wptr_reg) + 1)))
    else $error("[RTL_ASSERT] fifo : wptr 이 %0d -> %0d 로 점프", $past(wptr_reg), wptr_reg);

    a_rptr_step :
    assert property (@(posedge clk) disable iff (rst)
        (rptr_reg != $past(rptr_reg)) |-> (rptr_reg == A_BIT_WIDTH'($past(rptr_reg) + 1)))
    else $error("[RTL_ASSERT] fifo : rptr 이 %0d -> %0d 로 점프", $past(rptr_reg), rptr_reg);

    // empty 에서 pop 만 하면 아무것도 변하지 않는다
    a_pop_on_empty :
    assert property (@(posedge clk) disable iff (rst)
        (pop && !push && empty_reg) |=> ($stable(rptr_reg) && empty_reg))
    else $error("[RTL_ASSERT] fifo : empty 상태의 pop 이 rptr 을 움직임");

    // full 에서 push 만 하면 아무것도 변하지 않는다
    a_push_on_full :
    assert property (@(posedge clk) disable iff (rst)
        (push && !pop && full_reg) |=> ($stable(wptr_reg) && full_reg))
    else $error("[RTL_ASSERT] fifo : full 상태의 push 가 wptr 을 움직임");
`endif
endmodule
