`timescale 1ns / 1ps

// =========================================================
// 1. CÁC MODULE CƠ BẢN (ĐÃ CHUẨN HÓA ĐỒNG BỘ CHO PIPELINE)
// =========================================================

module mux2 #(parameter WIDTH = 32) (
    input  wire [WIDTH-1:0] d0, d1,
    input  wire             s,
    output wire [WIDTH-1:0] y
);
    assign y = s ? d1 : d0;
endmodule

module mux3 #(parameter WIDTH = 32) (
    input  wire [WIDTH-1:0] d0, d1, d2,
    input  wire [1:0]       s,
    output reg  [WIDTH-1:0] y
);
    always @(*) begin
        case (s)
            2'b00:   y = d0;
            2'b01:   y = d1;
            2'b10:   y = d2;
            default: y = d0;
        endcase
    end
endmodule

module adder (
    input  wire [31:0] a, b,
    output wire [31:0] y
);
    assign y = a + b;
endmodule

module pc_reg (
    input  wire        clk, reset,
    input  wire        en,          // Thêm chân Enable để Stall khi gặp Load-Use Hazard
    input  wire [31:0] pc_next,
    output reg  [31:0] pc
);
    always @(posedge clk or posedge reset) begin
        if (reset)   pc <= 32'b0;
        else if (en) pc <= pc_next;
    end
endmodule

module sign_extend (
    input  wire [15:0] a,
    output wire [31:0] y
);
    assign y = {{16{a[15]}}, a};
endmodule

module regfile (
    input  wire        clk, we3,
    input  wire [4:0]  a1, a2, a3,
    input  wire [31:0] wd3,
    output wire [31:0] rd1, rd2
);
    reg [31:0] rf[31:0];
    integer i;
    initial begin
        for (i = 0; i < 32; i = i + 1) rf[i] = 32'b0;
    end

    always @(posedge clk) begin
        if (we3 && (a3 != 5'b0)) rf[a3] <= wd3;
    end

    // Kỹ thuật Internal Forwarding (Write-Before-Read):
    // Nếu tầng WB đang ghi vào đúng thanh ghi mà tầng ID đang đọc trong cùng chu kỳ,
    // xuất thẳng dữ liệu wd3 ra ngay lập tức.
    assign rd1 = (a1 == 5'b0) ? 32'b0 : ((a1 == a3) && we3) ? wd3 : rf[a1];
    assign rd2 = (a2 == 5'b0) ? 32'b0 : ((a2 == a3) && we3) ? wd3 : rf[a2];
endmodule

module alu (
    input  wire [31:0] src_a, src_b,
    input  wire [2:0]  alu_control,
    output reg  [31:0] alu_result,
    output wire        zero
);
    always @(*) begin
        case (alu_control)
            3'b010:  alu_result = src_a + src_b;
            3'b110:  alu_result = src_a - src_b;
            3'b000:  alu_result = src_a & src_b;
            3'b001:  alu_result = src_a | src_b;
            3'b111:  alu_result = (src_a < src_b) ? 32'd1 : 32'd0;
            default: alu_result = 32'b0;
        endcase
    end
    assign zero = (alu_result == 32'b0);
endmodule

module dmem (
    input  wire        clk, we,
    input  wire [31:0] a, wd,
    output wire [31:0] rd
);
    reg [31:0] RAM [63:0];
    integer i;
    initial begin
        for (i = 0; i < 64; i = i + 1) RAM[i] = 32'b0;
    end

    assign rd = RAM[a[31:2]];

    always @(posedge clk) begin
        if (we) RAM[a[31:2]] <= wd;
    end
endmodule

module imem (
    input  wire        reset,
    input  wire [31:0] a,
    output wire [31:0] rd
);
    reg [31:0] RAM [63:0];
    integer i;
    initial begin
        for (i = 0; i < 64; i = i + 1) RAM[i] = 32'b0;
        RAM[0] = 32'h2010000a; // 1. addi $16, $0, 10
        RAM[1] = 32'h20110005; // 2. addi $17, $0, 5
        RAM[2] = 32'h02119020; // 3. add  $18, $16, $17
        RAM[3] = 32'hac120004; // 4. sw   $18, 4($0)
        RAM[4] = 32'h8c130004; // 5. lw   $19, 4($0)
        RAM[5] = 32'h12530001; // 6. beq  $18, $19, 1
        RAM[6] = 32'h20140063; // 7. addi $20, $0, 99 (Sẽ bị Flush khi rẽ nhánh)
        RAM[7] = 32'h20150025; // 8. addi $21, $0, 37 (0x25)
        RAM[8] = 32'h08000008; // 9. j    loop (Địa chỉ 0x20)
    end

    assign rd = reset ? 32'b0 : RAM[a[31:2]];
endmodule

// =========================================================
// 2. CONTROL UNIT (ĐÃ XỬ LÝ LỆNH RỖNG NOP KHÔNG BỊ BÁO ĐỎ X)
// =========================================================

module control_unit (
    input  wire       reset,
    input  wire [5:0] Op,
    input  wire [5:0] Funct,
    output wire       RegDst, ALUSrc, MemtoReg, RegWrite, MemWrite, Branch, Jump,
    output wire [2:0] ALUControl
);
    wire [1:0] ALUOp;
    wire       is_nop = (Op == 6'b000000) && (Funct == 6'b000000);

    main_decoder md (
        .reset(reset | is_nop),
        .Op(Op),
        .RegWrite(RegWrite), .RegDst(RegDst), .ALUSrc(ALUSrc),
        .Branch(Branch), .MemWrite(MemWrite), .MemtoReg(MemtoReg),
        .Jump(Jump), .ALUOp(ALUOp)
    );

    alu_decoder ad (
        .reset(reset | is_nop),
        .Funct(Funct),
        .ALUOp(ALUOp),
        .ALUControl(ALUControl)
    );
endmodule

module main_decoder (
    input  wire       reset,
    input  wire [5:0] Op,
    output reg        RegWrite, RegDst, ALUSrc, Branch, MemWrite, MemtoReg, Jump,
    output reg  [1:0] ALUOp
);
    always @(*) begin
        if (reset) begin
            RegWrite=0; RegDst=0; ALUSrc=0; Branch=0; MemWrite=0; MemtoReg=0; Jump=0; ALUOp=2'b00;
        end else begin
            case (Op)
                6'b000000: begin RegWrite=1; RegDst=1; ALUSrc=0; Branch=0; MemWrite=0; MemtoReg=0; Jump=0; ALUOp=2'b10; end // R-type
                6'b100011: begin RegWrite=1; RegDst=0; ALUSrc=1; Branch=0; MemWrite=0; MemtoReg=1; Jump=0; ALUOp=2'b00; end // lw
                6'b101011: begin RegWrite=0; RegDst=0; ALUSrc=1; Branch=0; MemWrite=1; MemtoReg=0; Jump=0; ALUOp=2'b00; end // sw
                6'b000100: begin RegWrite=0; RegDst=0; ALUSrc=0; Branch=1; MemWrite=0; MemtoReg=0; Jump=0; ALUOp=2'b01; end // beq
                6'b001000: begin RegWrite=1; RegDst=0; ALUSrc=1; Branch=0; MemWrite=0; MemtoReg=0; Jump=0; ALUOp=2'b00; end // addi
                6'b000010: begin RegWrite=0; RegDst=0; ALUSrc=0; Branch=0; MemWrite=0; MemtoReg=0; Jump=1; ALUOp=2'b00; end // j
                default:   begin RegWrite=0; RegDst=0; ALUSrc=0; Branch=0; MemWrite=0; MemtoReg=0; Jump=0; ALUOp=2'b00; end
            endcase
        end
    end
endmodule

module alu_decoder (
    input  wire       reset,
    input  wire [5:0] Funct,
    input  wire [1:0] ALUOp,
    output reg  [2:0] ALUControl
);
    always @(*) begin
        if (reset) ALUControl = 3'b000;
        else begin
            case (ALUOp)
                2'b00: ALUControl = 3'b010; // Cộng (lw, sw, addi)
                2'b01: ALUControl = 3'b110; // Trừ (beq)
                2'b10: case (Funct)
                        6'b100000: ALUControl = 3'b010; // add
                        6'b100010: ALUControl = 3'b110; // sub
                        6'b100100: ALUControl = 3'b000; // and
                        6'b100101: ALUControl = 3'b001; // or
                        6'b101010: ALUControl = 3'b111; // slt
                        default:   ALUControl = 3'b000;
                       endcase
                default: ALUControl = 3'b000;
            endcase
        end
    end
endmodule

// =========================================================
// 3. BỐN THANH GHI ĐƯỜNG ỐNG (PIPELINE REGISTERS)
// =========================================================

module IF_ID_reg (
    input  wire        clk, reset,
    input  wire        en,          // 1: Cho phép nạp, 0: Giữ nguyên (Stall)
    input  wire        clr,         // 1: Xóa thành NOP (Flush)
    input  wire [31:0] if_pc_plus_4,
    input  wire [31:0] if_instr,
    output reg  [31:0] id_pc_plus_4,
    output reg  [31:0] id_instr
);
    always @(posedge clk or posedge reset) begin
        if (reset || clr) begin
            id_pc_plus_4 <= 32'b0;
            id_instr     <= 32'b0;
        end else if (en) begin
            id_pc_plus_4 <= if_pc_plus_4;
            id_instr     <= if_instr;
        end
    end
endmodule

module ID_EX_reg (
    input  wire        clk, reset,
    input  wire        clr,         // 1: Xóa thành NOP (Khi Stall hoặc Branch Flush)
    // Control signals
    input  wire        id_RegWrite, id_MemtoReg, id_MemWrite, id_Branch,
    input  wire [2:0]  id_ALUControl,
    input  wire        id_ALUSrc, id_RegDst,
    // Data signals
    input  wire [31:0] id_pc_plus_4,
    input  wire [31:0] id_rd1, id_rd2, id_sign_imm,
    input  wire [4:0]  id_rs, id_rt, id_rd,
    // Outputs
    output reg         ex_RegWrite, ex_MemtoReg, ex_MemWrite, ex_Branch,
    output reg  [2:0]  ex_ALUControl,
    output reg         ex_ALUSrc, ex_RegDst,
    output reg  [31:0] ex_pc_plus_4,
    output reg  [31:0] ex_rd1, ex_rd2, ex_sign_imm,
    output reg  [4:0]  ex_rs, ex_rt, ex_rd
);
    always @(posedge clk or posedge reset) begin
        if (reset || clr) begin
            ex_RegWrite <= 0; ex_MemtoReg <= 0; ex_MemWrite <= 0; ex_Branch <= 0;
            ex_ALUControl <= 3'b0; ex_ALUSrc <= 0; ex_RegDst <= 0;
            ex_pc_plus_4 <= 32'b0;
            ex_rd1 <= 32'b0; ex_rd2 <= 32'b0; ex_sign_imm <= 32'b0;
            ex_rs <= 5'b0; ex_rt <= 5'b0; ex_rd <= 5'b0;
        end else begin
            ex_RegWrite <= id_RegWrite; ex_MemtoReg <= id_MemtoReg;
            ex_MemWrite <= id_MemWrite; ex_Branch   <= id_Branch;
            ex_ALUControl <= id_ALUControl; ex_ALUSrc <= id_ALUSrc; ex_RegDst <= id_RegDst;
            ex_pc_plus_4 <= id_pc_plus_4;
            ex_rd1 <= id_rd1; ex_rd2 <= id_rd2; ex_sign_imm <= id_sign_imm;
            ex_rs <= id_rs; ex_rt <= id_rt; ex_rd <= id_rd;
        end
    end
endmodule

module EX_MEM_reg (
    input  wire        clk, reset,
    input  wire        ex_RegWrite, ex_MemtoReg, ex_MemWrite,
    input  wire [31:0] ex_alu_result, ex_writedata,
    input  wire [4:0]  ex_write_reg,
    output reg         mem_RegWrite, mem_MemtoReg, mem_MemWrite,
    output reg  [31:0] mem_alu_result, mem_writedata,
    output reg  [4:0]  mem_write_reg
);
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            mem_RegWrite <= 0; mem_MemtoReg <= 0; mem_MemWrite <= 0;
            mem_alu_result <= 32'b0; mem_writedata <= 32'b0; mem_write_reg <= 5'b0;
        end else begin
            mem_RegWrite <= ex_RegWrite; mem_MemtoReg <= ex_MemtoReg; mem_MemWrite <= ex_MemWrite;
            mem_alu_result <= ex_alu_result; mem_writedata <= ex_writedata; mem_write_reg <= ex_write_reg;
        end
    end
endmodule

module MEM_WB_reg (
    input  wire        clk, reset,
    input  wire        mem_RegWrite, mem_MemtoReg,
    input  wire [31:0] mem_read_data, mem_alu_result,
    input  wire [4:0]  mem_write_reg,
    output reg         wb_RegWrite, wb_MemtoReg,
    output reg  [31:0] wb_read_data, wb_alu_result,
    output reg  [4:0]  wb_write_reg
);
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            wb_RegWrite <= 0; wb_MemtoReg <= 0;
            wb_read_data <= 32'b0; wb_alu_result <= 32'b0; wb_write_reg <= 5'b0;
        end else begin
            wb_RegWrite <= mem_RegWrite; wb_MemtoReg <= mem_MemtoReg;
            wb_read_data <= mem_read_data; wb_alu_result <= mem_alu_result; wb_write_reg <= mem_write_reg;
        end
    end
endmodule

// =========================================================
// 4. KHỐI FORWARDING UNIT & HAZARD DETECTION UNIT
// =========================================================

module forwarding_unit (
    input  wire [4:0] ex_rs, ex_rt,
    input  wire       mem_RegWrite,
    input  wire [4:0] mem_write_reg,
    input  wire       wb_RegWrite,
    input  wire [4:0] wb_write_reg,
    output reg  [1:0] ForwardA, ForwardB
);
    always @(*) begin
        // Xét nhánh A (ex_rs)
        if (mem_RegWrite && (mem_write_reg != 5'b0) && (mem_write_reg == ex_rs))
            ForwardA = 2'b10; // Lấy từ tầng MEM (Ưu tiên kết quả mới nhất)
        else if (wb_RegWrite && (wb_write_reg != 5'b0) && (wb_write_reg == ex_rs))
            ForwardA = 2'b01; // Lấy từ tầng WB
        else
            ForwardA = 2'b00; // Lấy bình thường từ ID/EX

        // Xét nhánh B (ex_rt)
        if (mem_RegWrite && (mem_write_reg != 5'b0) && (mem_write_reg == ex_rt))
            ForwardB = 2'b10; // Lấy từ tầng MEM
        else if (wb_RegWrite && (wb_write_reg != 5'b0) && (wb_write_reg == ex_rt))
            ForwardB = 2'b01; // Lấy từ tầng WB
        else
            ForwardB = 2'b00; // Lấy bình thường từ ID/EX
    end
endmodule

module hazard_unit (
    input  wire [4:0] id_rs, id_rt,
    input  wire       ex_MemtoReg,  // Tương đương MemRead của lệnh lw
    input  wire [4:0] ex_rt,
    input  wire       ex_PCSrc,     // 1 khi lệnh beq ở tầng EX rẽ nhánh thành công
    input  wire       id_Jump,      // 1 khi lệnh j ở tầng ID được giải mã
    output wire       pc_en,
    output wire       if_id_en,
    output wire       if_id_clr,
    output wire       id_ex_clr
);
    // Phát hiện xung đột Load-Use (Lệnh lw ở EX, lệnh cần dùng ngay ở ID)
    wire lw_stall = ex_MemtoReg && ((ex_rt == id_rs) || (ex_rt == id_rt));

    // Nếu rẽ nhánh thành công ở EX, phải cho phép PC nạp địa chỉ mới bất chấp stall
    assign pc_en     = ~lw_stall | ex_PCSrc;
    assign if_id_en  = ~lw_stall;

    // Xóa ống (Flush) khi rẽ nhánh hoặc nhảy
    assign if_id_clr = ex_PCSrc | id_Jump;
    assign id_ex_clr = ex_PCSrc | lw_stall;
endmodule