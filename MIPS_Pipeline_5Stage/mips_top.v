`timescale 1ns / 1ps

module mips_top (
    input wire clk,
    input wire reset
);
    // =========================================================
    // KHAI BÁO DÂY TÍN HIỆU THEO TỪNG TẦNG
    // =========================================================

    // --- Tầng 1: IF ---
    wire [31:0] if_pc, if_pc_next, if_pc_plus_4, if_instr;
    wire        pc_en, if_id_en, if_id_clr;

    // --- Tầng 2: ID ---
    wire [31:0] id_pc_plus_4, id_instr;
    wire [31:0] id_rd1, id_rd2, id_sign_imm, id_pc_jump;
    wire [4:0]  id_rs, id_rt, id_rd;
    wire        id_RegDst, id_ALUSrc, id_MemtoReg, id_RegWrite, id_MemWrite, id_Branch, id_Jump;
    wire [2:0]  id_ALUControl;
    wire        id_ex_clr;

    // --- Tầng 3: EX ---
    wire        ex_RegWrite, ex_MemtoReg, ex_MemWrite, ex_Branch, ex_ALUSrc, ex_RegDst;
    wire [2:0]  ex_ALUControl;
    wire [31:0] ex_pc_plus_4, ex_rd1, ex_rd2, ex_sign_imm;
    wire [4:0]  ex_rs, ex_rt, ex_rd, ex_write_reg;
    wire [1:0]  ForwardA, ForwardB;
    wire [31:0] ex_src_a, ex_forwarded_b, ex_src_b, ex_alu_result, ex_pc_branch;
    wire        ex_zero, ex_PCSrc;

    // --- Tầng 4: MEM ---
    wire        mem_RegWrite, mem_MemtoReg, mem_MemWrite;
    wire [31:0] mem_alu_result, mem_writedata, mem_read_data;
    wire [4:0]  mem_write_reg;

    // --- Tầng 5: WB ---
    wire        wb_RegWrite, wb_MemtoReg;
    wire [31:0] wb_read_data, wb_alu_result, wb_wd3;
    wire [4:0]  wb_write_reg;

    // =========================================================
    // TẦNG 1: INSTRUCTION FETCH (IF)
    // =========================================================
    // Ưu tiên nạp PC: Rẽ nhánh BEQ (từ EX) -> Nhảy Jump (từ ID) -> Tuần tự (PC + 4)
    assign if_pc_next = ex_PCSrc ? ex_pc_branch : (id_Jump ? id_pc_jump : if_pc_plus_4);

    pc_reg pcreg (
        .clk(clk), .reset(reset), .en(pc_en),
        .pc_next(if_pc_next), .pc(if_pc)
    );

    adder pcadd1 (
        .a(if_pc), .b(reset ? 32'd0 : 32'd4), .y(if_pc_plus_4)
    );

    imem inst_mem (
        .reset(reset), .a(if_pc), .rd(if_instr)
    );

    IF_ID_reg if_id_reg (
        .clk(clk), .reset(reset),
        .en(if_id_en), .clr(if_id_clr),
        .if_pc_plus_4(if_pc_plus_4), .if_instr(if_instr),
        .id_pc_plus_4(id_pc_plus_4), .id_instr(id_instr)
    );

    // =========================================================
    // TẦNG 2: INSTRUCTION DECODE (ID)
    // =========================================================
    assign id_rs = id_instr[25:21];
    assign id_rt = id_instr[20:16];
    assign id_rd = id_instr[15:11];
    assign id_pc_jump = {id_pc_plus_4[31:28], id_instr[25:0], 2'b00};

    control_unit ctrl (
        .reset(reset),
        .Op(id_instr[31:26]), .Funct(id_instr[5:0]),
        .RegDst(id_RegDst), .ALUSrc(id_ALUSrc), .MemtoReg(id_MemtoReg),
        .RegWrite(id_RegWrite), .MemWrite(id_MemWrite),
        .Branch(id_Branch), .Jump(id_Jump), .ALUControl(id_ALUControl)
    );

    regfile rf (
        .clk(clk),
        .we3(wb_RegWrite),
        .a1(id_rs), .a2(id_rt),
        .a3(wb_write_reg), .wd3(wb_wd3),
        .rd1(id_rd1), .rd2(id_rd2)
    );

    sign_extend se (
        .a(id_instr[15:0]), .y(id_sign_imm)
    );

    hazard_unit hazard_inst (
        .id_rs(id_rs), .id_rt(id_rt),
        .ex_MemtoReg(ex_MemtoReg), .ex_rt(ex_rt),
        .ex_PCSrc(ex_PCSrc), .id_Jump(id_Jump),
        .pc_en(pc_en), .if_id_en(if_id_en),
        .if_id_clr(if_id_clr), .id_ex_clr(id_ex_clr)
    );

    ID_EX_reg id_ex_reg (
        .clk(clk), .reset(reset), .clr(id_ex_clr),
        .id_RegWrite(id_RegWrite), .id_MemtoReg(id_MemtoReg),
        .id_MemWrite(id_MemWrite), .id_Branch(id_Branch),
        .id_ALUControl(id_ALUControl), .id_ALUSrc(id_ALUSrc), .id_RegDst(id_RegDst),
        .id_pc_plus_4(id_pc_plus_4),
        .id_rd1(id_rd1), .id_rd2(id_rd2), .id_sign_imm(id_sign_imm),
        .id_rs(id_rs), .id_rt(id_rt), .id_rd(id_rd),
        .ex_RegWrite(ex_RegWrite), .ex_MemtoReg(ex_MemtoReg),
        .ex_MemWrite(ex_MemWrite), .ex_Branch(ex_Branch),
        .ex_ALUControl(ex_ALUControl), .ex_ALUSrc(ex_ALUSrc), .ex_RegDst(ex_RegDst),
        .ex_pc_plus_4(ex_pc_plus_4),
        .ex_rd1(ex_rd1), .ex_rd2(ex_rd2), .ex_sign_imm(ex_sign_imm),
        .ex_rs(ex_rs), .ex_rt(ex_rt), .ex_rd(ex_rd)
    );

    // =========================================================
    // TẦNG 3: EXECUTE (EX)
    // =========================================================
    forwarding_unit fwd_inst (
        .ex_rs(ex_rs), .ex_rt(ex_rt),
        .mem_RegWrite(mem_RegWrite), .mem_write_reg(mem_write_reg),
        .wb_RegWrite(wb_RegWrite),   .wb_write_reg(wb_write_reg),
        .ForwardA(ForwardA),         .ForwardB(ForwardB)
    );

    // MUX 3-to-1 chọn nguồn cho toán hạng A và B sau khi Forwarding
    mux3 #(32) fwd_a_mux (
        .d0(ex_rd1), .d1(wb_wd3), .d2(mem_alu_result),
        .s(ForwardA), .y(ex_src_a)
    );

    mux3 #(32) fwd_b_mux (
        .d0(ex_rd2), .d1(wb_wd3), .d2(mem_alu_result),
        .s(ForwardB), .y(ex_forwarded_b)
    );

    // MUX chọn giữa thanh ghi B (đã forward) và hằng số SignImm
    mux2 #(32) alusrcmux (
        .d0(ex_forwarded_b), .d1(ex_sign_imm), .s(ex_ALUSrc), .y(ex_src_b)
    );

    alu alu_inst (
        .src_a(ex_src_a), .src_b(ex_src_b),
        .alu_control(ex_ALUControl),
        .alu_result(ex_alu_result), .zero(ex_zero)
    );

    mux2 #(5) regdstmux (
        .d0(ex_rt), .d1(ex_rd), .s(ex_RegDst), .y(ex_write_reg)
    );

    // Tính địa chỉ rẽ nhánh BEQ và quyết định PCSrc tại tầng EX
    assign ex_pc_branch = ex_pc_plus_4 + (ex_sign_imm << 2);
    assign ex_PCSrc     = ex_Branch & ex_zero;

    EX_MEM_reg ex_mem_reg (
        .clk(clk), .reset(reset),
        .ex_RegWrite(ex_RegWrite), .ex_MemtoReg(ex_MemtoReg), .ex_MemWrite(ex_MemWrite),
        .ex_alu_result(ex_alu_result), .ex_writedata(ex_forwarded_b),
        .ex_write_reg(ex_write_reg),
        .mem_RegWrite(mem_RegWrite), .mem_MemtoReg(mem_MemtoReg), .mem_MemWrite(mem_MemWrite),
        .mem_alu_result(mem_alu_result), .mem_writedata(mem_writedata),
        .mem_write_reg(mem_write_reg)
    );

    // =========================================================
    // TẦNG 4: MEMORY (MEM)
    // =========================================================
    dmem data_mem (
        .clk(clk), .we(mem_MemWrite),
        .a(mem_alu_result), .wd(mem_writedata), .rd(mem_read_data)
    );

    MEM_WB_reg mem_wb_reg (
        .clk(clk), .reset(reset),
        .mem_RegWrite(mem_RegWrite), .mem_MemtoReg(mem_MemtoReg),
        .mem_read_data(mem_read_data), .mem_alu_result(mem_alu_result),
        .mem_write_reg(mem_write_reg),
        .wb_RegWrite(wb_RegWrite), .wb_MemtoReg(wb_MemtoReg),
        .wb_read_data(wb_read_data), .wb_alu_result(wb_alu_result),
        .wb_write_reg(wb_write_reg)
    );

    // =========================================================
    // TẦNG 5: WRITE BACK (WB)
    // =========================================================
    mux2 #(32) resmux (
        .d0(wb_alu_result), .d1(wb_read_data), .s(wb_MemtoReg), .y(wb_wd3)
    );

endmodule