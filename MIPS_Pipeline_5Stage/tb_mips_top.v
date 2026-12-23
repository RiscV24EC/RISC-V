`timescale 1ns / 1ps

module tb_mips_top();
    reg clk;
    reg reset;

    mips_top dut (
        .clk(clk),
        .reset(reset)
    );

    initial begin
        clk = 0;
        forever #5 clk = ~clk; // Chu kỳ 10ns (Sườn lên tại 5, 15, 25, 35...)
    end

    integer cycle;
    initial begin
        reset = 1;
        #15; // Mở khóa mạch tại đúng 15ns
        reset = 0;

        $display("=========================================================================================");
        $display("                 MO PHONG MIPS PIPELINE 5 TANG (CO FORWARDING & HAZARD)                  ");
        $display("=========================================================================================");

        for (cycle = 1; cycle <= 15; cycle = cycle + 1) begin
            #1; // Đợi 1ns sau sườn lên clk để các thanh ghi Pipeline cập nhật xong
            $display("[Chu ky %2d | %3d ns] IF_PC=%02h | ID_Instr=%08h | EX_ALU=%2d (FwdA=%b,FwdB=%b) | Stall=%b | Flush=%b || $16=%2d, $17=%2d, $18=%2d, $19=%2d, $20=%2d, $21=%2d, RAM[1]=%2d",
                cycle, $time - 1,
                dut.if_pc, dut.id_instr, dut.ex_alu_result,
                dut.ForwardA, dut.ForwardB,
                ~dut.if_id_en, dut.if_id_clr,
                dut.rf.rf[16], dut.rf.rf[17], dut.rf.rf[18],
                dut.rf.rf[19], dut.rf.rf[20], dut.rf.rf[21],
                dut.data_mem.RAM[1]
            );
            #9; // Cộng với #1 ở trên thành đúng 10ns cho 1 chu kỳ!
        end
    end

    // Khối tự động kiểm thử (Self-Checking Assertions) tại mốc 166ns
    initial begin
        #166;
        $display("=========================================================================================");
        if (dut.rf.rf[16] === 10 && dut.rf.rf[17] === 5  && dut.rf.rf[18] === 15 &&
            dut.rf.rf[19] === 15 && dut.rf.rf[20] === 0  && dut.rf.rf[21] === 37 &&
            dut.data_mem.RAM[1] === 15) begin
            $display(" >>> KET QUA KIEM THU: PASS 100%%! TAT CA THANH GHI VA RAM DEU CHINH XAC! <<<");
        end else begin
            $display(" >>> KET QUA KIEM THU: FAIL! VUI LONG KIEM TRA LAI BANG TROUBLESHOOTING! <<<");
        end
        $display("=========================================================================================");
        $finish;
    end
endmodule