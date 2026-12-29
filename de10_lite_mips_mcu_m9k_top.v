`timescale 1ns/1ps

// ============================================================================
// TOP-LEVEL DE10-LITE (10M50DAF484C7G) — VI DIEU KHIEN (MCU) MIPS32 5 TANG + M9K
//   Nang cap truc tiep tu file de10_lite_mips_pipeline_m9k_top.v thanh 1 file duy nhat:
//   - Loi CPU  : MIPS32 Pipeline 5 tang (IF-ID-EX-MEM-WB), 45 lenh Big-Endian (-EB)
//                (44 lenh goc + CP0 ERET 32'h4200_0018 cho Ngat cung Precise IRQ)
//                (29 lenh goc + 6 lb/lbu/lh/lhu/sb/sh + 4 nhanh blez/bgtz/bltz/bgez
//                 + 5 lenh Clang: sllv/srlv/srav/movz/movn)
//                Forwarding 3 duong (MEM->EX, WB->EX, WB->ID) & Hazard Unit (Stall/Flush)
//   - Bo nho   : 4 KB IMEM (1024 x 32-bit M9K ROM nap program.mif)
//                4 KB DMEM (1024 x 32-bit M9K RAM, 4 mang byte song song Byte-Enable)
//   - Bus MMIO : 0x0000_4000 .. 0x0000_40FF (dong bo 1 chu ky khop M9K):
//                0x4000 DE10_GPIO_IN  (R)     | 0x4004 DE10_GPIO_OUT (R/W)
//                0x4008 DE10_GPIO_DIR (R/W)   | 0x400C DE10_GPIO_EDGE(R/W1C: [31:16]Fall,[15:0]Rise)
//                0x4010 DE10_TIMER_US (R)     | 0x4014 DE10_PWM0_DUTY(R/W - IO00 LED vang!)
//                0x4018 DE10_PWM_CTRL (R/W)   | 0x401C DE10_BOARD_SW (R - SW[9:0] & KEY[1])
//                0x4020 DE10_BOARD_LED(R/W)   | 0x4024 DE10_BOARD_HEX(R/W)
//                0x4028 DE10_UART_TX  (R/W)   | 0x402C DE10_UART_CTRL(R/W - IO02)
//                0x4030 DE10_ADC_A0   (R)     | 0x4034 DE10_PWM1_DUTY(R/W - IO09)
//                0x4038 DE10_SND_CNT  (R/W-Clr: Dem so xung canh 50MHz tren IO01)
//                --- [v2.2 NEW] Bo dieu khien Ngat cung & CP0 (0x403C..0x4054) ---
//                0x403C DE10_IRQ_EN   (R/W: [3]TMR|[2]KEY1|[1]IO01|[0]GIE, Reset=0)
//                0x4040 DE10_IRQ_PEND (R/W1C: [2]TMR|[1]KEY1|[0]IO01)
//                0x4044 DE10_IRQ_VEC  (R/W: Dia chi ham ISR, mac dinh 0x0000_0F00)
//                0x4048 DE10_IRQ_EPC  (R:   PC lenh bi ngat - cp0_epc)
//                0x404C DE10_IRQ_CAUSE(R:   [31]in_isr|[15:8]ExcCode|[2:0]irq_src)
//                0x4050 DE10_TIMER_CMP(R/W: Nguong hen gio us kich Ngat Timer)
//                0x4054 DE10_IRQ_RET  (R:in_isr | W:1=Xoa in_isr, dong bo step_en)
//   - Ban v2.2 : [FIX 1] mcu_bin2bcd_20 pipeline 2 tang (10+10, bien i1/i2 doc lap)
//                [FIX 2] Dong bo 2-FF SW[9] (sw9_s0/sw9_s1 -> step_en = ~sw9_s1)
//                [FIX 3] Mux doc MMIO can bang (Path 3) & tach irq_pending_id (Path 2)
//                [NEW 4] Ngat cung Precise Interrupt + CP0 (EPC, Cause, ERET)
//   - Chan IO  : 88 chan DE10-Lite (71 onboard + 16 DE10_IO[15:0] + ADC_CLK_10 PIN_N5)
//                IO00 (PIN_AB5) = OUTPUT -> LED vang breadboard (GPIO_OUT[0] hoac PWM0)
//                IO01 (PIN_AB6) = INPUT  <- DO cam bien am thanh
//                A0   (JP8 #1)  = ANALOG <- AO cam bien am thanh (ADC1_IN1, IP adc_a0_qsys)
//   - Tuong thich MIPS5Stage goc: Neu chuong trinh chi ghi RAM[0] (0x0000_0000)
//                ma khong ghi MMIO, HEX5..0 tu dong hien thi RAM[0] (khong sai logic cu!).
//   - Cong tac : KEY[0]=Reset | KEY[1]=Nhan sang LED (IO00) & dem +1 chu ky
//                SW[3]=1: Kiem chung dau vao (HEX5=IO01, HEX3..0=ADC A0, IO00=IO01)
//                SW[2]=0: Che do dem (SW[0]=0: KEY[1] | SW[0]=1: Tu dong chay lien tuc)
//                SW[2]=1: Cam bien am thanh -> LED IO00 sang mo/ruc theo cuong do (A0 hoac DO)
//                SW[1]=1: Dao cuc tinh DO | SW[8]=0:DEC / 1:HEX | SW[9]=1: Pause CPU
// ============================================================================
// Bo comment dong ben duoi SAU KHI tao IP "adc_a0_qsys" trong Platform Designer (Quartus):
// `define USE_MAX10_ADC_IP

module de10_lite_mips_mcu_m9k_top #(
    parameter [19:0] DB_CNT_MAX = 20'hFFFFF // ~21 ms @ 50 MHz (Testbench ghi de = 20'd8)
) (
    input  wire        MAX10_CLK1_50, // PIN_P11 (50 MHz he thong)
    input  wire        ADC_CLK_10,    // PIN_N5  (10 MHz danh rieng cho MAX 10 ADC1 - A0 JP8)
    input  wire [1:0]  KEY,           // KEY[0]: Reset (active-low) | KEY[1]: User button
    input  wire [9:0]  SW,            // SW[9]:Pause|SW[8]:DEC/HEX|SW[3]:Diag|SW[2]:Mic|SW[1]:Inv|SW[0]:Auto
    inout  wire [15:0] DE10_IO,       // 16 chan IO00..IO15 tren DE10-Lite (3.3-V LVTTL!)
    output wire [9:0]  LEDR,          // 10 den do dieu khien tu C (DE10_BOARD_LED 0x4020)
    output wire [7:0]  HEX0,
    output wire [7:0]  HEX1,
    output wire [7:0]  HEX2,
    output wire [7:0]  HEX3,
    output wire [7:0]  HEX4,
    output wire [7:0]  HEX5
);
    // ------------------------------------------------------------------------
    // 1. 2-FF RESET SYNCHRONIZER (KEY[0]) & CHONG DOI PHIM KEY[1] (~21 ms)
    // ------------------------------------------------------------------------
    reg rst_s0, rst_s1;
    always @(posedge MAX10_CLK1_50 or negedge KEY[0]) begin
        if (!KEY[0]) begin
            rst_s0 <= 1'b0;
            rst_s1 <= 1'b0;
        end else begin
            rst_s0 <= 1'b1;
            rst_s1 <= rst_s0;
        end
    end
    wire rst_n = rst_s1;

    reg [19:0] db_cnt;
    reg        k1_s0, k1_s1, k1_clean;
    always @(posedge MAX10_CLK1_50 or negedge rst_n) begin
        if (!rst_n) begin
            db_cnt   <= 20'd0;
            k1_s0    <= 1'b1;
            k1_s1    <= 1'b1;
            k1_clean <= 1'b1;
        end else begin
            k1_s0 <= KEY[1];
            k1_s1 <= k1_s0;
            if (k1_s1 == k1_clean)
                db_cnt <= 20'd0;
            else begin
                db_cnt <= db_cnt + 20'd1;
                if (db_cnt == DB_CNT_MAX)
                    k1_clean <= k1_s1;
            end
        end
    end
    wire key1_pressed = ~k1_clean; // 1 = dang bam KEY[1] (da chong doi)

    // [FIX 2] Dong bo 2-FF cho SW[9] (Pause CPU) chong metastability & lech pha ong dan
    // Reset = 0 -> khi SW[9] = 0, step_en = 1 ngay tu 0 ns (giu nguyen 100% logic cu)
    reg sw9_s0, sw9_s1;
    always @(posedge MAX10_CLK1_50 or negedge rst_n) begin
        if (!rst_n) begin
            sw9_s0 <= 1'b0;
            sw9_s1 <= 1'b0;
        end else begin
            sw9_s0 <= SW[9];
            sw9_s1 <= sw9_s0;
        end
    end
    wire step_en = ~sw9_s1;

    // ------------------------------------------------------------------------
    // 2. HAI KHOI BLOCK RAM M9K 4 KB (IMEM 1024x32 & DMEM 1024x32 BYTE-ENABLE)
    // ------------------------------------------------------------------------
    wire [9:0]  imem_addr;
    wire [31:0] imem_rdata;

    wire        bus_we_dmem_ex, bus_we_mmio_ex;
    wire [3:0]  bus_be_ex;
    wire [11:0] bus_addr_ex, bus_addr_mem;
    wire [31:0] bus_wdata_ex, dmem_rdata_mem, mmio_rdata_mem;

    wire [31:0] debug_pc;
    wire        debug_valid, debug_mem_fault, debug_illegal;

    // [NEW 4] Day ket noi Ngat cung (Hardware Interrupt) & CP0 giua U_MMIO <-> U_CPU
    wire        irq_req;
    wire [31:0] irq_vector;
    wire [2:0]  irq_src_bits;
    wire        mmio_irq_ret;
    wire        irq_ack;
    wire [31:0] cp0_epc;
    wire [31:0] cp0_cause;
    wire        cp0_in_isr;

    mcu_imem_m9k_4kb U_IMEM (
        .clk    (MAX10_CLK1_50),
        .m_addr (imem_addr),
        .s_rdata(imem_rdata)
    );

    mcu_dmem_m9k_4kb U_DMEM (
        .clk      (MAX10_CLK1_50),
        .step_en  (step_en),
        .we_ex    (bus_we_dmem_ex),
        .be_ex    (bus_be_ex),
        .addr_ex  (bus_addr_ex[11:2]),
        .addr_mem (bus_addr_mem[11:2]),
        .wdata_ex (bus_wdata_ex),
        .rdata_mem(dmem_rdata_mem)
    );

    // ------------------------------------------------------------------------
    // 3. LOI CPU MIPS32 PIPELINE 5 TANG (44 LENH + BUS MMIO 1 CHU KY)
    // ------------------------------------------------------------------------
    mcu_mips_core U_CPU (
        .clk            (MAX10_CLK1_50),
        .rst_n          (rst_n),
        .step_en        (step_en),
        .imem_addr      (imem_addr),
        .imem_rdata     (imem_rdata),
        .bus_we_dmem_ex (bus_we_dmem_ex),
        .bus_we_mmio_ex (bus_we_mmio_ex),
        .bus_be_ex      (bus_be_ex),
        .bus_addr_ex    (bus_addr_ex),
        .bus_addr_mem   (bus_addr_mem),
        .bus_wdata_ex   (bus_wdata_ex),
        .dmem_rdata_mem (dmem_rdata_mem),
        .mmio_rdata_mem (mmio_rdata_mem),
        .irq_req        (irq_req),
        .irq_vector     (irq_vector),
        .irq_src_bits   (irq_src_bits),
        .mmio_irq_ret   (mmio_irq_ret),
        .irq_ack        (irq_ack),
        .cp0_epc        (cp0_epc),
        .cp0_cause      (cp0_cause),
        .cp0_in_isr     (cp0_in_isr),
        .debug_pc       (debug_pc),
        .debug_valid    (debug_valid),
        .debug_mem_fault(debug_mem_fault),
        .debug_illegal  (debug_illegal)
    );

    // ------------------------------------------------------------------------
    // 4. KHOI NGOAI VI MMIO DE10-LITE (0x4000..0x402C) & BO DEM TRI-STATE IO
    // ------------------------------------------------------------------------
    wire [15:0] gpio_pin_out, gpio_pin_oe;
    wire [9:0]  board_led_out;
    wire [23:0] board_hex_out;
    wire        mmio_led_used, mmio_hex_used;

    // Shadow RAM[0] (0x0000_0000): tu dong luu ket qua khi chay cac testbench
    // MIPS5Stage tinh toan thuan tuy (chi ghi sw $reg, 0($zero), khong ghi MMIO)!
    reg  [31:0] ram0_shadow;
    reg         ram0_written;
    always @(posedge MAX10_CLK1_50 or negedge rst_n) begin
        if (!rst_n) begin
            ram0_shadow  <= 32'd0;
            ram0_written <= 1'b0;
        end else if (step_en && bus_we_dmem_ex && (bus_addr_ex[11:2] == 10'd0)) begin
            if (bus_be_ex[3]) ram0_shadow[31:24] <= bus_wdata_ex[31:24];
            if (bus_be_ex[2]) ram0_shadow[23:16] <= bus_wdata_ex[23:16];
            if (bus_be_ex[1]) ram0_shadow[15:8]  <= bus_wdata_ex[15:8];
            if (bus_be_ex[0]) ram0_shadow[7:0]   <= bus_wdata_ex[7:0];
            ram0_written <= 1'b1;
        end
    end

    genvar gi;
    generate
        for (gi = 0; gi < 16; gi = gi + 1) begin : GEN_DE10_IO
            assign DE10_IO[gi] = gpio_pin_oe[gi] ? gpio_pin_out[gi] : 1'bz;
        end
    endgenerate

    // 4a. Bo doc ADC 12-bit tu chan A0 (JP8 pin 1 -> MAX 10 ADC1_IN1 = Channel 1)
    wire [11:0] adc_a0_data;
    wire        adc_a0_valid;

    mcu_adc_a0_reader U_ADC_A0 (
        .clk_50     (MAX10_CLK1_50),
        .adc_clk_10 (ADC_CLK_10),
        .rst_n      (rst_n),
        .adc_data   (adc_a0_data),
        .adc_valid  (adc_a0_valid)
    );

    mcu_mmio_periph #(
        .CLK_HZ   (50_000_000),
        .UART_BAUD(115200)
    ) U_MMIO (
        .clk               (MAX10_CLK1_50),
        .rst_n             (rst_n),
        .step_en           (step_en),
        .mmio_we           (step_en & bus_we_mmio_ex),
        .mmio_addr         (bus_addr_ex[7:0]),
        .mmio_wdata        (bus_wdata_ex),
        .mmio_rdata        (mmio_rdata_mem),
        .gpio_pin_in       (DE10_IO),
        .gpio_pin_out      (gpio_pin_out),
        .gpio_pin_oe       (gpio_pin_oe),
        .adc_a0_data       (adc_a0_data),
        .adc_a0_valid      (adc_a0_valid),
        .board_sw_in       (SW),
        .board_key1_pressed(key1_pressed),
        .board_led_out     (board_led_out),
        .board_hex_out     (board_hex_out),
        .mmio_led_used     (mmio_led_used),
        .mmio_hex_used     (mmio_hex_used),
        .cp0_epc_in        (cp0_epc),
        .cp0_cause_in      (cp0_cause),
        .cp0_in_isr_in     (cp0_in_isr),
        .irq_req           (irq_req),
        .irq_vector        (irq_vector),
        .irq_src_bits      (irq_src_bits),
        .mmio_irq_ret      (mmio_irq_ret)
    );

    // Tu dong chuyen hien thi: MCU firmware -> MMIO | Testbench tinh toan cu -> RAM[0] & PC
    wire [23:0] disp_hex_src = mmio_hex_used ? board_hex_out : ram0_shadow[23:0];
    assign LEDR = mmio_led_used ? board_led_out :
                  {ram0_written, debug_valid, debug_mem_fault, debug_illegal, debug_pc[7:2]};

    // ------------------------------------------------------------------------
    // 5. HIEN THI 6 LED 7 DOAN (SW[8]=0: DEC 0..999999 | SW[8]=1: HEX 24-BIT)
    // ------------------------------------------------------------------------
    localparam [4:0] CH_OFF = 5'h10;

    wire [23:0] bcd_val;
    // [FIX 1] mcu_bin2bcd_20 pipeline 2 tang (10+10) cat doi Path 5 (~18.9ns -> ~9.5ns)
    mcu_bin2bcd_20 U_BIN2BCD (
        .clk    (MAX10_CLK1_50),
        .rst_n  (rst_n),
        .bin_in (disp_hex_src[19:0]),
        .bcd_out(bcd_val)
    );

    wire [23:0] fmt_val = SW[8] ? disp_hex_src : bcd_val;
    wire [3:0]  d5 = fmt_val[23:20];
    wire [3:0]  d4 = fmt_val[19:16];
    wire [3:0]  d3 = fmt_val[15:12];
    wire [3:0]  d2 = fmt_val[11:8];
    wire [3:0]  d1 = fmt_val[7:4];
    wire [3:0]  d0 = fmt_val[3:0];

    wire en5 = (d5 != 4'd0);
    wire en4 = en5 | (d4 != 4'd0);
    wire en3 = en4 | (d3 != 4'd0);
    wire en2 = en3 | (d2 != 4'd0);
    wire en1 = en2 | (d1 != 4'd0);

    mcu_7seg_blank u_h0 (.code({1'b0, d0}),             .dp(1'b0), .seg(HEX0));
    mcu_7seg_blank u_h1 (.code(en1 ? {1'b0, d1}:CH_OFF),.dp(1'b0), .seg(HEX1));
    mcu_7seg_blank u_h2 (.code(en2 ? {1'b0, d2}:CH_OFF),.dp(1'b0), .seg(HEX2));
    mcu_7seg_blank u_h3 (.code(en3 ? {1'b0, d3}:CH_OFF),.dp(1'b0), .seg(HEX3));
    mcu_7seg_blank u_h4 (.code(en4 ? {1'b0, d4}:CH_OFF),.dp(1'b0), .seg(HEX4));
    mcu_7seg_blank u_h5 (.code(en5 ? {1'b0, d5}:CH_OFF),.dp(1'b0), .seg(HEX5));
endmodule

// ============================================================================
// 1. INSTRUCTION MEMORY M9K 4 KB (1024 WORD x 32-BIT, ALTSYNCRAM + SIM FALLBACK)
// ============================================================================
module mcu_imem_m9k_4kb (
    input  wire        clk,
    input  wire [9:0]  m_addr,
    output wire [31:0] s_rdata
);
    wire [31:0] rom_q;

`ifdef ALTERA_RESERVED_QIS
    altsyncram U_ROM_M9K (
        .address_a (m_addr),
        .clock0    (clk),
        .q_a       (rom_q)
    );
    defparam
        U_ROM_M9K.address_aclr_a         = "NONE",
        U_ROM_M9K.clock_enable_input_a   = "BYPASS",
        U_ROM_M9K.clock_enable_output_a  = "BYPASS",
        U_ROM_M9K.init_file              = "program.mif",
        U_ROM_M9K.intended_device_family = "MAX 10",
        U_ROM_M9K.lpm_hint               = "ENABLE_RUNTIME_MOD=NO",
        U_ROM_M9K.lpm_type               = "altsyncram",
        U_ROM_M9K.numwords_a             = 1024,
        U_ROM_M9K.operation_mode         = "ROM",
        U_ROM_M9K.outdata_aclr_a         = "NONE",
        U_ROM_M9K.outdata_reg_a          = "UNREGISTERED",
        U_ROM_M9K.ram_block_type         = "M9K",
        U_ROM_M9K.widthad_a              = 10,
        U_ROM_M9K.width_a                = 32,
        U_ROM_M9K.width_byteena_a        = 1;
`else
    reg [31:0] mem [0:1023];
    reg [31:0] rdata_sim;
    integer k;
    initial begin
        for (k = 0; k < 1024; k = k + 1)
            mem[k] = 32'd0;
        rdata_sim = 32'd0;
    end
    always @(posedge clk) begin
        rdata_sim <= mem[m_addr];
    end
    assign rom_q = rdata_sim;
`endif

    assign s_rdata = rom_q;
endmodule

// ============================================================================
// 2. DATA MEMORY M9K 4 KB (4 MANG BYTE SONG SONG HO TRO SB / SH / SW / LW 1 CK)
// ============================================================================
module mcu_dmem_m9k_4kb (
    input  wire        clk,
    input  wire        step_en,
    input  wire        we_ex,
    input  wire [3:0]  be_ex,     // Big-Endian: [3]=byte0([31:24]) .. [0]=byte3([7:0])
    input  wire [9:0]  addr_ex,
    input  wire [9:0]  addr_mem,
    input  wire [31:0] wdata_ex,
    output wire [31:0] rdata_mem
);
    (* ramstyle = "M9K" *) reg [7:0] ram_b3 [0:1023];
    (* ramstyle = "M9K" *) reg [7:0] ram_b2 [0:1023];
    (* ramstyle = "M9K" *) reg [7:0] ram_b1 [0:1023];
    (* ramstyle = "M9K" *) reg [7:0] ram_b0 [0:1023];

    reg [7:0] q3, q2, q1, q0;

    wire [9:0] ram_addr = step_en ? addr_ex : addr_mem;
    wire       write_en = step_en & we_ex;

    always @(posedge clk) begin
        if (write_en && be_ex[3]) ram_b3[ram_addr] <= wdata_ex[31:24];
        if (write_en && be_ex[2]) ram_b2[ram_addr] <= wdata_ex[23:16];
        if (write_en && be_ex[1]) ram_b1[ram_addr] <= wdata_ex[15:8];
        if (write_en && be_ex[0]) ram_b0[ram_addr] <= wdata_ex[7:0];
        q3 <= ram_b3[ram_addr];
        q2 <= ram_b2[ram_addr];
        q1 <= ram_b1[ram_addr];
        q0 <= ram_b0[ram_addr];
    end

    assign rdata_mem = {q3, q2, q1, q0};
endmodule

// ============================================================================
// 3. KHOI NGOAI VI MMIO DE10-LITE (0x0000_4000 .. 0x0000_40FF, DONG BO 1 CHU KY)
// ============================================================================
module mcu_mmio_periph #(
    parameter integer CLK_HZ    = 50_000_000,
    parameter integer UART_BAUD = 115200
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        step_en,
    input  wire        mmio_we,
    input  wire [7:0]  mmio_addr,
    input  wire [31:0] mmio_wdata,
    output reg  [31:0] mmio_rdata,

    input  wire [15:0] gpio_pin_in,
    output wire [15:0] gpio_pin_out,
    output wire [15:0] gpio_pin_oe,

    input  wire [11:0] adc_a0_data,
    input  wire        adc_a0_valid,

    input  wire [9:0]  board_sw_in,
    input  wire        board_key1_pressed,
    output reg  [9:0]  board_led_out,
    output reg  [23:0] board_hex_out,
    output reg         mmio_led_used,
    output reg         mmio_hex_used,

    // [NEW 4] Giao tiep Bo dieu khien Ngat cung (0x403C..0x4054) & CP0
    input  wire [31:0] cp0_epc_in,
    input  wire [31:0] cp0_cause_in,
    input  wire        cp0_in_isr_in,
    output wire        irq_req,
    output wire [31:0] irq_vector,
    output wire [2:0]  irq_src_bits,
    output reg         mmio_irq_ret
);
    localparam integer US_DIV   = (CLK_HZ >= 1_000_000) ? (CLK_HZ / 1_000_000) : 1;
    localparam integer BAUD_DIV = (CLK_HZ / UART_BAUD);

    // 1. Dong bo 2-FF ngo vao DE10_IO[15:0] & bat ca canh len [15:0] lan canh xuong [31:16]
    reg  [15:0] gpio_s0, gpio_s1, gpio_prev;
    reg  [15:0] gpio_out_reg, gpio_dir_reg;
    reg  [15:0] gpio_rise_reg, gpio_fall_reg;
    wire [15:0] gpio_rising  = gpio_s1    & (~gpio_prev) & (~gpio_pin_oe);
    wire [15:0] gpio_falling = (~gpio_s1) & gpio_prev    & (~gpio_pin_oe);

    // 1b. Bo loc nhieu 2 us (100 chu ky @ 50 MHz) + Bo dem xung canh tren IO01 (0x4038)
    //     Loai bo nhieu gai cao tan khi rut/cam day; ket hop WEAK_PULL_UP -> rut DO luon 0 xung!
    localparam integer GLITCH_MAX = (CLK_HZ >= 1_000_000) ? ((CLK_HZ / 500_000) - 1) : 2;
    reg  [7:0]  io01_flt_cnt;
    reg         io01_clean, io01_clean_prev;
    reg  [15:0] snd_pulse_cnt;
    wire        io01_clean_edge = (~gpio_pin_oe[1]) & (io01_clean ^ io01_clean_prev);

    // 2. Bo dem micro-giay TIMER_US (1 MHz @ 50 MHz) + Timer Compare (dung chung 1 bo cong 32-bit)
    reg  [7:0]  us_div_cnt;
    reg  [31:0] timer_us;
    reg  [31:0] timer_cmp;
    wire [31:0] timer_us_next    = timer_us + 32'd1;
    wire        timer_tick_pulse = (us_div_cnt >= (US_DIV - 1));
    wire        timer_cmp_match  = timer_tick_pulse && (timer_cmp != 32'd0) && (timer_us_next == timer_cmp);

    // 3. Hai kenh PWM cung 8-bit: PWM0 tren DE10_IO[0] (LED vang!), PWM1 tren DE10_IO[9]
    reg  [7:0]  pwm0_duty, pwm1_duty;
    reg         pwm0_en, pwm1_en;
    reg  [7:0]  pwm_presc, pwm_presc_cnt, pwm_cnt;
    wire        pwm0_out = pwm0_en ? (pwm_cnt < pwm0_duty) : 1'b0;
    wire        pwm1_out = pwm1_en ? (pwm_cnt < pwm1_duty) : 1'b0;

    // 4. Bo phat UART TX 115200bps 8N1 tren DE10_IO[2] (giu sach IO00=LED & IO01=DO!)
    reg         uart_tx_en, uart_busy;
    reg  [9:0]  uart_shift;
    reg  [3:0]  uart_bit_cnt;
    reg  [15:0] uart_baud_cnt;
    wire        uart_tx_line = uart_busy ? uart_shift[0] : 1'b1;

    // Dong bo cong tac SW[9:0] & Bat canh nhan phim KEY[1] cho Ngat
    reg  [9:0]  sw_s0, sw_s1;
    reg         key1_prev;
    wire        key1_rise_edge = board_key1_pressed & (~key1_prev);

    // 5. [NEW 4] Thanh ghi Bo dieu khien Ngat cung (0x403C..0x4054)
    //    irq_global_ie mac dinh = 0 khi Reset -> tuong thich 100% firmware cu!
    reg         irq_global_ie;
    reg  [2:0]  irq_mask;
    reg  [2:0]  irq_pend;
    reg  [31:0] irq_vec_reg;
    wire [2:0]  irq_events   = {timer_cmp_match, key1_rise_edge, io01_clean_edge};
    wire [2:0]  irq_active   = irq_pend & irq_mask;
    assign      irq_src_bits = irq_active;
    assign      irq_req      = irq_global_ie & (~cp0_in_isr_in) & (|irq_active);
    assign      irq_vector   = irq_vec_reg;

    // Chuyen mach ngo ra chan vat ly DE10_IO[15:0]:
    //   IO00 = PWM0 hoac GPIO_OUT[0] (LED vang!)
    //   IO01 = 100% thuan GPIO (DO cam bien am thanh!)
    //   IO02 = UART_TX hoac GPIO_OUT[2]
    //   IO09 = PWM1 hoac GPIO_OUT[9]
    assign gpio_pin_out = {
        gpio_out_reg[15:10],
        pwm1_en    ? pwm1_out     : gpio_out_reg[9],
        gpio_out_reg[8:3],
        uart_tx_en ? uart_tx_line : gpio_out_reg[2],
        gpio_out_reg[1],
        pwm0_en    ? pwm0_out     : gpio_out_reg[0]
    };
    assign gpio_pin_oe = {
        gpio_dir_reg[15:10],
        pwm1_en    ? 1'b1 : gpio_dir_reg[9],
        gpio_dir_reg[8:3],
        uart_tx_en ? 1'b1 : gpio_dir_reg[2],
        gpio_dir_reg[1],
        pwm0_en    ? 1'b1 : gpio_dir_reg[0]
    };

    // Gia tri doc MMIO to hop (tach 2 nhanh can bang -> giu Path 3 nhanh @ 50 MHz)
    reg [31:0] rdata_base, rdata_irq;
    always @(*) begin
        case (mmio_addr[5:2])
            4'h0: rdata_base = {16'd0, gpio_s1};                          // 0x4000 DE10_GPIO_IN
            4'h1: rdata_base = {16'd0, gpio_out_reg};                     // 0x4004 DE10_GPIO_OUT
            4'h2: rdata_base = {16'd0, gpio_dir_reg};                     // 0x4008 DE10_GPIO_DIR
            4'h3: rdata_base = {gpio_fall_reg, gpio_rise_reg};            // 0x400C DE10_GPIO_EDGE
            4'h4: rdata_base = timer_us;                                  // 0x4010 DE10_TIMER_US
            4'h5: rdata_base = {24'd0, pwm0_duty};                        // 0x4014 DE10_PWM0_DUTY
            4'h6: rdata_base = {16'd0, pwm_presc, 6'd0, pwm1_en, pwm0_en};// 0x4018 DE10_PWM_CTRL
            4'h7: rdata_base = {15'd0, board_key1_pressed, 6'd0, sw_s1};  // 0x401C DE10_BOARD_SW
            4'h8: rdata_base = {22'd0, board_led_out};                    // 0x4020 DE10_BOARD_LED
            4'h9: rdata_base = {8'd0,  board_hex_out};                    // 0x4024 DE10_BOARD_HEX
            4'hA: rdata_base = {31'd0, uart_busy};                        // 0x4028 DE10_UART_TX
            4'hB: rdata_base = {31'd0, uart_tx_en};                       // 0x402C DE10_UART_CTRL
            4'hC: rdata_base = {15'd0, adc_a0_valid, 4'd0, adc_a0_data};  // 0x4030 DE10_ADC_A0
            4'hD: rdata_base = {24'd0, pwm1_duty};                        // 0x4034 DE10_PWM1_DUTY
            4'hE: rdata_base = {16'd0, snd_pulse_cnt};                    // 0x4038 DE10_SND_CNT
            4'hF: rdata_base = {28'd0, irq_mask, irq_global_ie};          // 0x403C DE10_IRQ_EN
        endcase
    end
    always @(*) begin
        case (mmio_addr[4:2])
            3'h0: rdata_irq = {29'd0, irq_pend};                          // 0x4040 DE10_IRQ_PEND
            3'h1: rdata_irq = irq_vec_reg;                                // 0x4044 DE10_IRQ_VEC
            3'h2: rdata_irq = cp0_epc_in;                                 // 0x4048 DE10_IRQ_EPC
            3'h3: rdata_irq = cp0_cause_in;                               // 0x404C DE10_IRQ_CAUSE
            3'h4: rdata_irq = timer_cmp;                                  // 0x4050 DE10_TIMER_CMP
            3'h5: rdata_irq = {31'd0, cp0_in_isr_in};                     // 0x4054 DE10_IRQ_RET
            default: rdata_irq = 32'd0;
        endcase
    end
    wire [31:0] rdata_next = (mmio_addr[7:6] == 2'b00) ? rdata_base :
                             (mmio_addr[7:5] == 3'b010) ? rdata_irq : 32'd0;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            gpio_s0       <= 16'd0; gpio_s1 <= 16'd0; gpio_prev <= 16'd0;
            gpio_out_reg  <= 16'd0; gpio_dir_reg <= 16'd0; gpio_rise_reg <= 16'd0; gpio_fall_reg <= 16'd0;
            io01_flt_cnt  <= 8'd0;
            io01_clean    <= 1'b1; io01_clean_prev <= 1'b1;
            snd_pulse_cnt <= 16'd0;
            us_div_cnt    <= 8'd0;  timer_us <= 32'd0; timer_cmp <= 32'd0;
            pwm0_duty     <= 8'd0;  pwm1_duty <= 8'd0; pwm0_en <= 1'b0; pwm1_en <= 1'b0;
            pwm_presc     <= 8'd0;  pwm_presc_cnt <= 8'd0; pwm_cnt <= 8'd0;
            uart_tx_en    <= 1'b0;  uart_busy <= 1'b0;
            uart_shift    <= 10'h3FF; uart_bit_cnt <= 4'd0; uart_baud_cnt <= 16'd0;
            sw_s0         <= 10'd0; sw_s1 <= 10'd0; key1_prev <= 1'b0;
            board_led_out <= 10'd0; board_hex_out <= 24'd0;
            mmio_led_used <= 1'b0;  mmio_hex_used <= 1'b0;
            irq_global_ie <= 1'b0;  irq_mask <= 3'd0; irq_pend <= 3'd0;
            irq_vec_reg   <= 32'h0000_0F00;
            mmio_irq_ret  <= 1'b0;
            mmio_rdata    <= 32'd0;
        end else begin
            // Dong bo 2-FF tin hieu vat ly
            gpio_s0   <= gpio_pin_in;
            gpio_s1   <= gpio_s0;
            gpio_prev <= gpio_s1;
            sw_s0     <= board_sw_in;
            sw_s1     <= sw_s0;
            key1_prev <= board_key1_pressed;

            // Tich luy ca canh len & canh xuong chan INPUT (50 MHz)
            gpio_rise_reg <= gpio_rise_reg | gpio_rising;
            gpio_fall_reg <= gpio_fall_reg | gpio_falling;
            // Loc nhieu 2 us cho IO01 truoc khi dem canh
            io01_clean_prev <= io01_clean;
            if (gpio_s1[1] == io01_clean) begin
                io01_flt_cnt <= 8'd0;
            end else if (io01_flt_cnt >= GLITCH_MAX[7:0]) begin
                io01_clean   <= gpio_s1[1];
                io01_flt_cnt <= 8'd0;
            end else begin
                io01_flt_cnt <= io01_flt_cnt + 8'd1;
            end
            if (io01_clean_edge && (snd_pulse_cnt != 16'hFFFF))
                snd_pulse_cnt <= snd_pulse_cnt + 16'd1;

            // [NEW 4] Chot co ngat cho 3 nguon phan cung (IO01, KEY1, Timer Compare)
            irq_pend <= irq_pend | irq_events;

            // Bo dem 1 MHz (1 us) — dung chung timer_us_next
            if (timer_tick_pulse) begin
                us_div_cnt <= 8'd0;
                timer_us   <= timer_us_next;
            end else begin
                us_div_cnt <= us_div_cnt + 8'd1;
            end

            // Bo dem PWM0 8-bit
            if (pwm0_en || pwm1_en) begin
                if (pwm_presc_cnt >= pwm_presc) begin
                    pwm_presc_cnt <= 8'd0;
                    pwm_cnt       <= pwm_cnt + 8'd1;
                end else begin
                    pwm_presc_cnt <= pwm_presc_cnt + 8'd1;
                end
            end else begin
                pwm_presc_cnt <= 8'd0;
                pwm_cnt       <= 8'd0;
            end

            // Bo phat UART TX 8N1
            if (uart_busy) begin
                if (uart_baud_cnt >= (BAUD_DIV - 1)) begin
                    uart_baud_cnt <= 16'd0;
                    uart_shift    <= {1'b1, uart_shift[9:1]};
                    if (uart_bit_cnt == 4'd9)
                        uart_busy <= 1'b0;
                    else
                        uart_bit_cnt <= uart_bit_cnt + 4'd1;
                end else begin
                    uart_baud_cnt <= uart_baud_cnt + 16'd1;
                end
            end

            // Ghi MMIO tu lenh sw cua CPU
            if (mmio_we) begin
                case (mmio_addr[7:2])
                    6'h01: gpio_out_reg  <= mmio_wdata[15:0];
                    6'h02: gpio_dir_reg  <= mmio_wdata[15:0];
                    6'h03: begin
                        gpio_rise_reg <= (gpio_rise_reg | gpio_rising)  & (~mmio_wdata[15:0]);
                        gpio_fall_reg <= (gpio_fall_reg | gpio_falling) & (~mmio_wdata[31:16]);
                    end
                    6'h05: pwm0_duty     <= mmio_wdata[7:0];
                    6'h06: begin
                        pwm0_en   <= mmio_wdata[0];
                        pwm1_en   <= mmio_wdata[1];
                        pwm_presc <= mmio_wdata[15:8];
                    end
                    6'h0D: pwm1_duty     <= mmio_wdata[7:0];
                    6'h0E: snd_pulse_cnt <= {15'd0, io01_clean_edge}; // Xoa bo dem (giu canh sach neu trung chu ky)
                    6'h08: begin board_led_out <= mmio_wdata[9:0];  mmio_led_used <= 1'b1; end
                    6'h09: begin board_hex_out <= mmio_wdata[23:0]; mmio_hex_used <= 1'b1; end
                    6'h0A: begin
                        if (!uart_busy) begin
                            uart_busy     <= 1'b1;
                            uart_shift    <= {1'b1, mmio_wdata[7:0], 1'b0};
                            uart_bit_cnt  <= 4'd0;
                            uart_baud_cnt <= 16'd0;
                        end
                    end
                    6'h0B: uart_tx_en <= mmio_wdata[0];
                    // --- [NEW 4] Ghi thanh ghi Ngat cung ---
                    6'h0F: begin
                        irq_global_ie <= mmio_wdata[0];
                        irq_mask      <= mmio_wdata[3:1];
                    end
                    6'h10: irq_pend    <= (irq_pend | irq_events) & (~mmio_wdata[2:0]); // W1C
                    6'h11: irq_vec_reg <= {mmio_wdata[31:2], 2'b00};
                    6'h14: timer_cmp   <= mmio_wdata;
                    default: ;
                endcase
            end

            // Dong bo step_en: giu nguyen mmio_rdata & mmio_irq_ret khi Pause (SW[9]=1)
            if (step_en) begin
                mmio_rdata   <= rdata_next;
                mmio_irq_ret <= (mmio_we && (mmio_addr[7:2] == 6'h15) && mmio_wdata[0]);
            end
        end
    end
endmodule


// ============================================================================
// 3b. KHOI DOC ADC 12-BIT TU CHAN A0 (JP8 PIN 1 -> MAX 10 ADC1 CHANNEL 1)
//     - Tren DE10-Lite: chan A0 (ADC_IN0 = PIN_F5) la chan ANALOG CHUYEN BIET,
//       duoc noi cung ben trong silicon vao ADC1_IN1 (Channel 1 = 5'd1).
//       KHONG khai bao A0 la input so trong top-level hay .qsf!
//     - Khi mo phong (chua dinh nghia USE_MAX10_ADC_IP): testbench bom truc tiep
//       dang song analog 12-bit vao thanh ghi sim_adc_a0_val.
//     - Khi chay tren kit that: tao IP "adc_a0_qsys" (ALTPLL 10MHz + Altera
//       Modular ADC Core) trong Platform Designer roi bo comment `define USE_MAX10_ADC_IP.
// ============================================================================
module mcu_adc_a0_reader (
    input  wire        clk_50,
    input  wire        adc_clk_10,
    input  wire        rst_n,
    output reg  [11:0] adc_data,
    output reg         adc_valid
);
`ifdef USE_MAX10_ADC_IP
    wire        cmd_ready;
    wire        resp_valid;
    wire [4:0]  resp_channel;
    wire [11:0] resp_data;
    wire        resp_sop, resp_eop;

    // IP tao bang Platform Designer (Qsys): ten "adc_a0_qsys"
    //   - clk_0 (50 MHz) + altpll_0 (tu adc_clk_10 10 MHz -> c0=10 MHz, locked)
    //   - modular_adc_0 (ADC1, Command-Response mode, Channel 1 = A0 JP8)
    adc_a0_qsys U_ADC_QSYS (
        .clk_clk                    (clk_50),
        .reset_reset_n              (rst_n),
        .adc_pll_clk_in_clk         (adc_clk_10),
        .command_valid              (1'b1),
        .command_channel            (5'd1),        // Channel 1 = A0 (ADC1_IN1 / PIN_F5)
        .command_startofpacket      (1'b1),
        .command_endofpacket        (1'b1),
        .command_ready              (cmd_ready),
        .response_valid             (resp_valid),
        .response_channel           (resp_channel),
        .response_data              (resp_data),
        .response_startofpacket     (resp_sop),
        .response_endofpacket       (resp_eop)
    );

    always @(posedge clk_50 or negedge rst_n) begin
        if (!rst_n) begin
            adc_data  <= 12'd0;
            adc_valid <= 1'b0;
        end else if (resp_valid && (resp_channel == 5'd1)) begin
            adc_data  <= resp_data;
            adc_valid <= 1'b1;
        end
    end
`else
    // Nhanh mo phong (ModelSim / Vivado) & bien dich thu truoc khi tao Qsys IP:
    // Testbench dieu khien truc tiep sim_adc_a0_val de mo phong tin hieu analog A0!
    reg [11:0] sim_adc_a0_val;
    reg        sim_adc_a0_en;

    initial begin
        sim_adc_a0_val = 12'd2048; // Dien ap tinh DC bias ~1.65V cua mic khi yen tinh
        sim_adc_a0_en  = 1'b0;     // =0 khi chua bat IP adc_a0_qsys -> C tu biet dung DO (IO01)!
    end

    always @(posedge clk_50 or negedge rst_n) begin
        if (!rst_n) begin
            adc_data  <= 12'd0;
            adc_valid <= 1'b0;
        end else begin
            adc_data  <= sim_adc_a0_val;
            adc_valid <= sim_adc_a0_en;
        end
    end
`endif
endmodule

// ============================================================================
// 4. LOI CPU MIPS32 PIPELINE 5 TANG CHO MCU (44 LENH + BYTE/HALF + MMIO BUS)
// ============================================================================
module mcu_mips_core (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        step_en,

    output wire [9:0]  imem_addr,
    input  wire [31:0] imem_rdata,

    output wire        bus_we_dmem_ex,
    output wire        bus_we_mmio_ex,
    output wire [3:0]  bus_be_ex,
    output wire [11:0] bus_addr_ex,
    output wire [11:0] bus_addr_mem,
    output wire [31:0] bus_wdata_ex,
    input  wire [31:0] dmem_rdata_mem,
    input  wire [31:0] mmio_rdata_mem,

    // [NEW 4] Giao tiep Ngat cung & Thanh ghi CP0 (EPC / Cause / in_isr)
    input  wire        irq_req,
    input  wire [31:0] irq_vector,
    input  wire [2:0]  irq_src_bits,
    input  wire        mmio_irq_ret,
    output wire        irq_ack,
    output reg  [31:0] cp0_epc,
    output reg  [31:0] cp0_cause,
    output reg         cp0_in_isr,

    output wire [31:0] debug_pc,
    output wire        debug_valid,
    output wire        debug_mem_fault,
    output wire        debug_illegal
);
    // --- Tang 1: IF ---
    wire [31:0] if_pc, if_pc_next, if_pc_plus_4, if_instr, imem_fetch_pc;
    wire        if_pc_ok, pc_en, if_id_en, if_id_clr;

    // --- Tang 2: ID ---
    wire        id_valid;
    wire [31:0] id_pc, id_pc_plus_4, id_instr;
    wire [31:0] id_rd1, id_rd2, id_ext_imm, id_pc_jump;
    wire [15:0] id_imm16;
    wire [4:0]  id_shamt, id_rs, id_rt, id_rd;
    wire        id_RegDst, id_ALUSrc, id_MemtoReg, id_RegWrite, id_MemWrite;
    wire        id_Branch, id_Jump, id_Jal, id_Jr, id_Eret, id_ZeroExt;
    wire [2:0]  id_BranchType;
    wire [1:0]  id_MemSize, id_MovCond;
    wire        id_LoadUnsigned, id_uses_rs, id_uses_rt, id_illegal;
    wire [3:0]  id_ALUControl;
    wire        lw_stall, id_jump_taken, id_ex_clr;

    // --- Tang 3: EX ---
    wire        ex_valid;
    wire [31:0] ex_pc, ex_pc_plus_4;
    wire        ex_RegWrite, ex_MemtoReg, ex_MemWrite;
    wire        ex_Branch, ex_Jump, ex_Jal, ex_Jr, ex_Eret;
    wire [2:0]  ex_BranchType;
    wire [1:0]  ex_MemSize, ex_MovCond;
    wire        ex_LoadUnsigned;
    wire [3:0]  ex_ALUControl;
    wire        ex_ALUSrc, ex_RegDst, ex_illegal;
    wire [31:0] ex_rd1, ex_rd2, ex_ext_imm;
    wire [15:0] ex_imm16;
    wire [4:0]  ex_shamt, ex_rs, ex_rt, ex_rd, ex_write_reg;
    wire [1:0]  ForwardA, ForwardB;
    wire [31:0] ex_src_a, ex_forwarded_b, ex_src_b;
    wire [31:0] ex_alu_result, ex_result, ex_pc_branch, ex_redirect_pc;
    wire        ex_zero, ex_eq, ex_is_zero_a, ex_is_neg_a;
    reg         ex_branch_cond;
    wire        ex_PCSrc, ex_Jr_taken, ex_Eret_taken, ex_redirect;
    wire        ex_is_mem_op, ex_is_dmem_addr, ex_is_mmio_addr;
    wire        ex_align_fault, ex_range_fault, ex_addr_fault, ex_mem_fault;
    wire        ex_mov_ok, ex_RegWrite_eff, ex_MemtoReg_eff, ex_MemWrite_eff, ex_illegal_eff;
    reg  [3:0]  ex_byte_en;
    reg  [31:0] ex_store_data;

    // --- Tang 4: MEM ---
    wire        mem_valid;
    wire [31:0] mem_pc;
    wire        mem_RegWrite, mem_MemtoReg, mem_is_mmio;
    wire [1:0]  mem_size;
    wire        mem_load_unsigned;
    wire [31:0] mem_alu_result;
    wire [4:0]  mem_write_reg;
    wire        mem_fault, mem_illegal;
    reg  [7:0]  mem_byte_val;
    reg  [15:0] mem_half_val;
    reg  [31:0] mem_dmem_fmt;
    wire [31:0] mem_read_data;

    // --- Tang 5: WB ---
    wire        wb_valid, wb_RegWrite, wb_MemtoReg;
    wire [31:0] wb_read_data, wb_alu_result, wb_wd3;
    wire [4:0]  wb_write_reg;

    // --- [NEW 4] Ngat cung Chinh xac (Precise Interrupt - COD §4.9, 100% phi chu trinh) ---
    // Tach irq_pending_id (chi phu thuoc FF) khoi ex_redirect de KHONG lam cham Path 2!
    wire irq_pending_id = irq_req & (~cp0_in_isr) & id_valid;
    wire irq_take       = irq_pending_id & (~ex_redirect) & (~lw_stall);
    assign irq_ack      = step_en & irq_take;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cp0_epc    <= 32'd0;
            cp0_cause  <= 32'd0;
            cp0_in_isr <= 1'b0;
        end else if (step_en) begin
            if (irq_take) begin
                cp0_epc    <= id_pc;
                cp0_cause  <= {1'b1, 15'd0, 8'h01, 5'd0, irq_src_bits}; // 0x01 = Hardware IRQ
                cp0_in_isr <= 1'b1;
            end else if (ex_Eret_taken || mmio_irq_ret) begin
                cp0_in_isr    <= 1'b0;
                cp0_cause[31] <= 1'b0;
            end else if (!cp0_in_isr && (ex_illegal_eff || ex_mem_fault)) begin
                cp0_epc         <= ex_pc;
                cp0_cause[15:8] <= ex_illegal_eff ? 8'h02 : 8'h03;      // 0x02=Ill, 0x03=MemFault
            end
        end
    end

    // ========================================================================
    // STAGE 1: INSTRUCTION FETCH (IF)
    // ========================================================================
    assign if_pc_plus_4    = if_pc + 32'd4;
    wire [31:0] id_next_pc = irq_pending_id       ? irq_vector :
                             (id_valid & id_Jump) ? id_pc_jump : if_pc_plus_4;
    assign if_pc_next      = ex_redirect ? ex_redirect_pc : id_next_pc;

    assign imem_fetch_pc = (step_en && pc_en) ? if_pc_next : if_pc;
    assign imem_addr     = (!rst_n) ? 10'd0 : imem_fetch_pc[11:2]; // 1024 word = 4 KB

    assign if_pc_ok      = (if_pc[1:0] == 2'b00) && (if_pc[31:12] == 20'd0);
    assign if_instr      = (!rst_n || !if_pc_ok) ? 32'd0 : imem_rdata;

    mcu_pc_reg U_PC (
        .clk    (clk),
        .rst_n  (rst_n),
        .en     (step_en & pc_en),
        .pc_next(if_pc_next),
        .pc     (if_pc)
    );

    mcu_IF_ID_reg U_IF_ID (
        .clk         (clk),
        .rst_n       (rst_n),
        .step_en     (step_en),
        .en          (if_id_en),
        .clr         (if_id_clr),
        .if_valid    (rst_n),
        .if_pc       (if_pc),
        .if_pc_plus_4(if_pc_plus_4),
        .if_instr    (if_instr),
        .id_valid    (id_valid),
        .id_pc       (id_pc),
        .id_pc_plus_4(id_pc_plus_4),
        .id_instr    (id_instr)
    );

    // ========================================================================
    // STAGE 2: INSTRUCTION DECODE (ID)
    // ========================================================================
    assign id_rs      = id_instr[25:21];
    assign id_rt      = id_instr[20:16];
    assign id_rd      = id_instr[15:11];
    assign id_shamt   = id_instr[10:6];
    assign id_imm16   = id_instr[15:0];
    assign id_ext_imm = id_ZeroExt ? {16'h0000, id_imm16} : {{16{id_imm16[15]}}, id_imm16};
    assign id_pc_jump = {id_pc_plus_4[31:28], id_instr[25:0], 2'b00};

    mcu_control_unit U_CTRL (
        .Instr           (id_instr),
        .RegWrite        (id_RegWrite),
        .MemWrite        (id_MemWrite),
        .ALUSrc          (id_ALUSrc),
        .MemtoReg        (id_MemtoReg),
        .Branch          (id_Branch),
        .BranchType      (id_BranchType),
        .Jump            (id_Jump),
        .Jal             (id_Jal),
        .Jr              (id_Jr),
        .Eret            (id_Eret),
        .RegDst          (id_RegDst),
        .ZeroExt         (id_ZeroExt),
        .MemSize         (id_MemSize),
        .LoadUnsigned    (id_LoadUnsigned),
        .MovCond         (id_MovCond),
        .uses_rs         (id_uses_rs),
        .uses_rt         (id_uses_rt),
        .ALUControl      (id_ALUControl),
        .illegal_internal(id_illegal)
    );

    mcu_regfile U_RF (
        .clk    (clk),
        .rst_n  (rst_n),
        .step_en(step_en),
        .we3    (wb_valid & wb_RegWrite),
        .a1     (id_rs),
        .a2     (id_rt),
        .a3     (wb_write_reg),
        .wd3    (wb_wd3),
        .rd1    (id_rd1),
        .rd2    (id_rd2)
    );

    mcu_hazard_unit U_HAZARD (
        .id_valid     (id_valid),
        .id_rs        (id_rs),
        .id_rt        (id_rt),
        .id_uses_rs   (id_uses_rs),
        .id_uses_rt   (id_uses_rt),
        .id_Jump      (id_Jump),
        .ex_valid     (ex_valid),
        .ex_MemtoReg  (ex_MemtoReg),
        .ex_rt        (ex_rt),
        .ex_redirect  (ex_redirect),
        .irq_take     (irq_take),
        .lw_stall     (lw_stall),
        .id_jump_taken(id_jump_taken),
        .pc_en        (pc_en),
        .if_id_en     (if_id_en),
        .if_id_clr    (if_id_clr),
        .id_ex_clr    (id_ex_clr)
    );

    mcu_ID_EX_reg U_ID_EX (
        .clk            (clk),
        .rst_n          (rst_n),
        .step_en        (step_en),
        .clr            (id_ex_clr),
        .id_valid       (id_valid),
        .id_pc          (id_pc),
        .id_pc_plus_4   (id_pc_plus_4),
        .id_RegWrite    (id_RegWrite),
        .id_MemtoReg    (id_MemtoReg),
        .id_MemWrite    (id_MemWrite),
        .id_Branch      (id_Branch),
        .id_BranchType  (id_BranchType),
        .id_Jump        (id_Jump),
        .id_Jal         (id_Jal),
        .id_Jr          (id_Jr),
        .id_Eret        (id_Eret),
        .id_MemSize     (id_MemSize),
        .id_LoadUnsigned(id_LoadUnsigned),
        .id_MovCond     (id_MovCond),
        .id_ALUControl  (id_ALUControl),
        .id_ALUSrc      (id_ALUSrc),
        .id_RegDst      (id_RegDst),
        .id_illegal     (id_illegal),
        .id_rd1         (id_rd1),
        .id_rd2         (id_rd2),
        .id_ext_imm     (id_ext_imm),
        .id_imm16       (id_imm16),
        .id_shamt       (id_shamt),
        .id_rs          (id_rs),
        .id_rt          (id_rt),
        .id_rd          (id_rd),
        .ex_valid       (ex_valid),
        .ex_pc          (ex_pc),
        .ex_pc_plus_4   (ex_pc_plus_4),
        .ex_RegWrite    (ex_RegWrite),
        .ex_MemtoReg    (ex_MemtoReg),
        .ex_MemWrite    (ex_MemWrite),
        .ex_Branch      (ex_Branch),
        .ex_BranchType  (ex_BranchType),
        .ex_Jump        (ex_Jump),
        .ex_Jal         (ex_Jal),
        .ex_Jr          (ex_Jr),
        .ex_Eret        (ex_Eret),
        .ex_MemSize     (ex_MemSize),
        .ex_LoadUnsigned(ex_LoadUnsigned),
        .ex_MovCond     (ex_MovCond),
        .ex_ALUControl  (ex_ALUControl),
        .ex_ALUSrc      (ex_ALUSrc),
        .ex_RegDst      (ex_RegDst),
        .ex_illegal     (ex_illegal),
        .ex_rd1         (ex_rd1),
        .ex_rd2         (ex_rd2),
        .ex_ext_imm     (ex_ext_imm),
        .ex_imm16       (ex_imm16),
        .ex_shamt       (ex_shamt),
        .ex_rs          (ex_rs),
        .ex_rt          (ex_rt),
        .ex_rd          (ex_rd)
    );

    // ========================================================================
    // STAGE 3: EXECUTE (EX) — FORWARDING + 6-BRANCH SONG SONG + GIAI MA BUS
    // ========================================================================
    mcu_forwarding_unit U_FWD (
        .ex_rs        (ex_rs),
        .ex_rt        (ex_rt),
        .mem_valid    (mem_valid),
        .mem_RegWrite (mem_RegWrite),
        .mem_MemtoReg (mem_MemtoReg),
        .mem_write_reg(mem_write_reg),
        .wb_valid     (wb_valid),
        .wb_RegWrite  (wb_RegWrite),
        .wb_write_reg (wb_write_reg),
        .ForwardA     (ForwardA),
        .ForwardB     (ForwardB)
    );

    assign ex_src_a       = (ForwardA == 2'b10) ? mem_alu_result :
                            (ForwardA == 2'b01) ? wb_wd3         : ex_rd1;
    assign ex_forwarded_b = (ForwardB == 2'b10) ? mem_alu_result :
                            (ForwardB == 2'b01) ? wb_wd3         : ex_rd2;
    assign ex_src_b       = ex_ALUSrc ? ex_ext_imm : ex_forwarded_b;

    mcu_alu U_ALU (
        .src_a      (ex_src_a),
        .src_b      (ex_src_b),
        .shamt      (ex_shamt),
        .imm16      (ex_imm16),
        .alu_control(ex_ALUControl),
        .alu_result (ex_alu_result),
        .zero       (ex_zero)
    );

    assign ex_write_reg   = ex_Jal ? 5'd31 : (ex_RegDst ? ex_rd : ex_rt);
    assign ex_mov_ok      = (ex_MovCond == 2'b01) ? (ex_forwarded_b == 32'd0) :
                            (ex_MovCond == 2'b10) ? (ex_forwarded_b != 32'd0) : 1'b1;
    assign ex_result      = ex_Jal                ? ex_pc_plus_4 :
                            (ex_MovCond != 2'b00) ? ex_src_a     : ex_alu_result;

    // 6 nhanh song song ALU (khong di qua bo tru 32-bit -> giu Fmax >= 50 MHz)
    assign ex_eq        = (ex_src_a == ex_forwarded_b);
    assign ex_is_zero_a = (ex_src_a == 32'd0);
    assign ex_is_neg_a  = ex_src_a[31];

    always @(*) begin
        case (ex_BranchType)
            3'd0: ex_branch_cond = ex_eq;                           // BEQ
            3'd1: ex_branch_cond = ~ex_eq;                          // BNE
            3'd2: ex_branch_cond = ex_is_neg_a | ex_is_zero_a;      // BLEZ
            3'd3: ex_branch_cond = (~ex_is_neg_a) & (~ex_is_zero_a);// BGTZ
            3'd4: ex_branch_cond = ex_is_neg_a;                     // BLTZ
            3'd5: ex_branch_cond = ~ex_is_neg_a;                    // BGEZ
            default: ex_branch_cond = 1'b0;
        endcase
    end

    assign ex_PCSrc       = ex_valid & ex_Branch & ex_branch_cond;
    assign ex_Jr_taken    = ex_valid & ex_Jr;
    assign ex_Eret_taken  = ex_valid & ex_Eret;
    assign ex_redirect    = ex_PCSrc | ex_Jr_taken | ex_Eret_taken;
    assign ex_pc_branch   = ex_pc_plus_4 + {ex_ext_imm[29:0], 2'b00};
    assign ex_redirect_pc = ex_Eret_taken ? cp0_epc  :
                            ex_Jr_taken   ? ex_src_a : ex_pc_branch;

    // Giai ma Bus: 0x0000..0x0FFF = DMEM 4 KB | 0x4000..0x40FF = MMIO DE10-Lite
    assign ex_is_mem_op    = ex_MemtoReg | ex_MemWrite;
    assign ex_is_dmem_addr = (ex_alu_result[31:12] == 20'd0);
    assign ex_is_mmio_addr = (ex_alu_result[31:8]  == 24'h000040);

    assign ex_align_fault  = (ex_MemSize == 2'b10) ? (ex_alu_result[1:0] != 2'b00) :
                             (ex_MemSize == 2'b01) ? (ex_alu_result[0]   != 1'b0)  : 1'b0;
    assign ex_range_fault  = ~(ex_is_dmem_addr | ex_is_mmio_addr);
    assign ex_addr_fault   = ex_align_fault | ex_range_fault;
    assign ex_mem_fault    = ex_valid & ex_is_mem_op & ex_addr_fault;
    assign ex_illegal_eff  = ex_valid & ex_illegal;

    assign ex_RegWrite_eff = ex_valid & ex_RegWrite & ex_mov_ok & (~(ex_MemtoReg & ex_addr_fault)) & (~ex_illegal);
    assign ex_MemtoReg_eff = ex_valid & ex_MemtoReg & (~ex_addr_fault) & (~ex_illegal);
    assign ex_MemWrite_eff = ex_valid & ex_MemWrite & (~ex_addr_fault) & (~ex_illegal);

    // Tao Byte-Enable & Du lieu ghi Big-Endian cho sb / sh / sw
    always @(*) begin
        case (ex_MemSize)
            2'b00: begin // SB
                ex_store_data = {4{ex_forwarded_b[7:0]}};
                case (ex_alu_result[1:0])
                    2'b00: ex_byte_en = 4'b1000;
                    2'b01: ex_byte_en = 4'b0100;
                    2'b10: ex_byte_en = 4'b0010;
                    2'b11: ex_byte_en = 4'b0001;
                endcase
            end
            2'b01: begin // SH
                ex_store_data = {2{ex_forwarded_b[15:0]}};
                ex_byte_en    = ex_alu_result[1] ? 4'b0011 : 4'b1100;
            end
            default: begin // SW
                ex_store_data = ex_forwarded_b;
                ex_byte_en    = 4'b1111;
            end
        endcase
    end

    // Xuat Bus som tu cuoi EX -> vao DMEM & MMIO (dong bo 1 CK)
    assign bus_we_dmem_ex = ex_MemWrite_eff & ex_is_dmem_addr;
    assign bus_we_mmio_ex = ex_MemWrite_eff & ex_is_mmio_addr;
    assign bus_be_ex      = ex_byte_en;
    assign bus_addr_ex    = ex_alu_result[11:0];
    assign bus_wdata_ex   = ex_store_data;

    mcu_EX_MEM_reg U_EX_MEM (
        .clk              (clk),
        .rst_n            (rst_n),
        .step_en          (step_en),
        .ex_valid         (ex_valid),
        .ex_pc            (ex_pc),
        .ex_RegWrite      (ex_RegWrite_eff),
        .ex_MemtoReg      (ex_MemtoReg_eff),
        .ex_is_mmio       (ex_is_mmio_addr),
        .ex_mem_size      (ex_MemSize),
        .ex_load_unsigned (ex_LoadUnsigned),
        .ex_alu_result    (ex_result),
        .ex_write_reg     (ex_write_reg),
        .ex_mem_fault     (ex_mem_fault),
        .ex_illegal       (ex_illegal_eff),
        .mem_valid        (mem_valid),
        .mem_pc           (mem_pc),
        .mem_RegWrite     (mem_RegWrite),
        .mem_MemtoReg     (mem_MemtoReg),
        .mem_is_mmio      (mem_is_mmio),
        .mem_size         (mem_size),
        .mem_load_unsigned(mem_load_unsigned),
        .mem_alu_result   (mem_alu_result),
        .mem_write_reg    (mem_write_reg),
        .mem_fault        (mem_fault),
        .mem_illegal      (mem_illegal)
    );

    // ========================================================================
    // STAGE 4: MEMORY (MEM) — BIG-ENDIAN FORMATTER & MEM MUX (DMEM / MMIO)
    // ========================================================================
    assign bus_addr_mem = mem_alu_result[11:0];

    always @(*) begin
        case (mem_alu_result[1:0])
            2'b00: mem_byte_val = dmem_rdata_mem[31:24];
            2'b01: mem_byte_val = dmem_rdata_mem[23:16];
            2'b10: mem_byte_val = dmem_rdata_mem[15:8];
            2'b11: mem_byte_val = dmem_rdata_mem[7:0];
        endcase
        mem_half_val = mem_alu_result[1] ? dmem_rdata_mem[15:0] : dmem_rdata_mem[31:16];

        case (mem_size)
            2'b00: mem_dmem_fmt = mem_load_unsigned ? {24'd0, mem_byte_val} : {{24{mem_byte_val[7]}},  mem_byte_val};
            2'b01: mem_dmem_fmt = mem_load_unsigned ? {16'd0, mem_half_val} : {{16{mem_half_val[15]}}, mem_half_val};
            default: mem_dmem_fmt = dmem_rdata_mem;
        endcase
    end

    assign mem_read_data = mem_is_mmio ? mmio_rdata_mem : mem_dmem_fmt;

    mcu_MEM_WB_reg U_MEM_WB (
        .clk           (clk),
        .rst_n         (rst_n),
        .step_en       (step_en),
        .mem_valid     (mem_valid),
        .mem_RegWrite  (mem_RegWrite),
        .mem_MemtoReg  (mem_MemtoReg),
        .mem_read_data (mem_read_data),
        .mem_alu_result(mem_alu_result),
        .mem_write_reg (mem_write_reg),
        .wb_valid      (wb_valid),
        .wb_RegWrite   (wb_RegWrite),
        .wb_MemtoReg   (wb_MemtoReg),
        .wb_read_data  (wb_read_data),
        .wb_alu_result (wb_alu_result),
        .wb_write_reg  (wb_write_reg)
    );

    // ========================================================================
    // STAGE 5: WRITE BACK (WB)
    // ========================================================================
    assign wb_wd3          = wb_MemtoReg ? wb_read_data : wb_alu_result;
    assign debug_pc        = mem_pc;
    assign debug_valid     = mem_valid;
    assign debug_mem_fault = mem_valid & mem_fault;
    assign debug_illegal   = mem_valid & mem_illegal;
endmodule

// ============================================================================
// 5. CAC MODULE CON CUA LOI MCU (PC, RF, ALU, CU 44 LENH, FWD, HAZARD, REGS)
// ============================================================================
module mcu_pc_reg (
    input  wire        clk, rst_n, en,
    input  wire [31:0] pc_next,
    output reg  [31:0] pc
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)  pc <= 32'd0;
        else if (en) pc <= pc_next;
    end
endmodule

module mcu_regfile (
    input  wire        clk, rst_n, step_en, we3,
    input  wire [4:0]  a1, a2, a3,
    input  wire [31:0] wd3,
    output wire [31:0] rd1, rd2
);
    reg [31:0] rf [1:31];
    genvar r_idx;
    generate
        for (r_idx = 1; r_idx < 32; r_idx = r_idx + 1) begin : GEN_RF
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    rf[r_idx] <= 32'd0;
                else if (step_en && we3 && (a3 == r_idx[4:0]))
                    rf[r_idx] <= wd3;
            end
        end
    endgenerate
    assign rd1 = (a1 == 5'd0) ? 32'd0 : ((a1 == a3) && we3) ? wd3 : rf[a1];
    assign rd2 = (a2 == 5'd0) ? 32'd0 : ((a2 == a3) && we3) ? wd3 : rf[a2];
endmodule

module mcu_alu (
    input  wire [31:0] src_a, src_b,
    input  wire [4:0]  shamt,
    input  wire [15:0] imm16,
    input  wire [3:0]  alu_control,
    output reg  [31:0] alu_result,
    output wire        zero
);
    wire signed [31:0] s_a = src_a;
    wire signed [31:0] s_b = src_b;
    always @(*) begin
        case (alu_control)
            4'd0:  alu_result = src_a & src_b;
            4'd1:  alu_result = src_a | src_b;
            4'd2:  alu_result = src_a + src_b;
            4'd3:  alu_result = src_a ^ src_b;
            4'd4:  alu_result = src_b <<  src_a[4:0]; // SLLV
            4'd5:  alu_result = src_a * src_b;
            4'd6:  alu_result = src_a - src_b;
            4'd7:  alu_result = (s_a < s_b)     ? 32'd1 : 32'd0;
            4'd8:  alu_result = (src_a < src_b) ? 32'd1 : 32'd0;
            4'd9:  alu_result = src_b << shamt;
            4'd10: alu_result = src_b >> shamt;
            4'd11: alu_result = s_b >>> shamt;
            4'd12: alu_result = ~(src_a | src_b);
            4'd13: alu_result = {imm16, 16'h0000};
            4'd14: alu_result = src_b >>  src_a[4:0]; // SRLV
            4'd15: alu_result = s_b   >>> src_a[4:0]; // SRAV
            default: alu_result = 32'd0;
        endcase
    end
    assign zero = (alu_result == 32'd0);
endmodule

module mcu_control_unit (
    input  wire [31:0] Instr,
    output reg         RegWrite, MemWrite, ALUSrc, MemtoReg,
    output reg         Branch, Jump, Jal, Jr, Eret, RegDst, ZeroExt,
    output reg  [2:0]  BranchType,
    output reg  [1:0]  MemSize,
    output reg         LoadUnsigned,
    output reg  [1:0]  MovCond,
    output reg         uses_rs, uses_rt,
    output reg  [3:0]  ALUControl,
    output reg         illegal_internal
);
    wire [5:0] opcode = Instr[31:26];
    wire [4:0] rs_fld = Instr[25:21];
    wire [4:0] rt_fld = Instr[20:16];
    wire [5:0] funct  = Instr[5:0];

    always @(*) begin
        RegWrite=0; MemWrite=0; ALUSrc=0; MemtoReg=0;
        Branch=0; BranchType=3'd0; Jump=0; Jal=0; Jr=0; Eret=0;
        RegDst=0; ZeroExt=0; MemSize=2'b10; LoadUnsigned=0; MovCond=2'b00;
        uses_rs=0; uses_rt=0; ALUControl=4'd0; illegal_internal=0;

        if (Instr != 32'h00000000) begin
            case (opcode)
                6'h00: begin
                    case (funct)
                        6'h00: begin RegDst=1; RegWrite=1; ALUControl=4'd9;  uses_rt=1; end             // SLL
                        6'h02: begin RegDst=1; RegWrite=1; ALUControl=4'd10; uses_rt=1; end             // SRL
                        6'h03: begin RegDst=1; RegWrite=1; ALUControl=4'd11; uses_rt=1; end             // SRA
                        6'h04: begin RegDst=1; RegWrite=1; ALUControl=4'd4;  uses_rs=1; uses_rt=1; end  // SLLV
                        6'h06: begin RegDst=1; RegWrite=1; ALUControl=4'd14; uses_rs=1; uses_rt=1; end  // SRLV
                        6'h07: begin RegDst=1; RegWrite=1; ALUControl=4'd15; uses_rs=1; uses_rt=1; end  // SRAV
                        6'h08: begin Jr=1;                                   uses_rs=1; end             // JR
                        6'h0a: begin RegDst=1; RegWrite=1; MovCond=2'b01;    uses_rs=1; uses_rt=1; end  // MOVZ
                        6'h0b: begin RegDst=1; RegWrite=1; MovCond=2'b10;    uses_rs=1; uses_rt=1; end  // MOVN
                        6'h20, 6'h21: begin RegDst=1; RegWrite=1; ALUControl=4'd2;  uses_rs=1; uses_rt=1; end // ADD/ADDU
                        6'h22, 6'h23: begin RegDst=1; RegWrite=1; ALUControl=4'd6;  uses_rs=1; uses_rt=1; end // SUB/SUBU
                        6'h24: begin RegDst=1; RegWrite=1; ALUControl=4'd0;  uses_rs=1; uses_rt=1; end  // AND
                        6'h25: begin RegDst=1; RegWrite=1; ALUControl=4'd1;  uses_rs=1; uses_rt=1; end  // OR
                        6'h26: begin RegDst=1; RegWrite=1; ALUControl=4'd3;  uses_rs=1; uses_rt=1; end  // XOR
                        6'h27: begin RegDst=1; RegWrite=1; ALUControl=4'd12; uses_rs=1; uses_rt=1; end  // NOR
                        6'h2a: begin RegDst=1; RegWrite=1; ALUControl=4'd7;  uses_rs=1; uses_rt=1; end  // SLT
                        6'h2b: begin RegDst=1; RegWrite=1; ALUControl=4'd8;  uses_rs=1; uses_rt=1; end  // SLTU
                        default: illegal_internal = 1'b1;
                    endcase
                end
                6'h01: begin // BLTZ / BGEZ (khong doc rt -> uses_rt=0!)
                    if      (rt_fld == 5'd0) begin Branch=1; BranchType=3'd4; uses_rs=1; end
                    else if (rt_fld == 5'd1) begin Branch=1; BranchType=3'd5; uses_rs=1; end
                    else illegal_internal = 1'b1;
                end
                6'h10: begin // [NEW 4] CP0 ERET (32'h4200_0018) -> Thoat ISR quay ve cp0_epc
                    if ((rs_fld == 5'h10) && (funct == 6'h18)) Eret = 1'b1;
                    else illegal_internal = 1'b1;
                end
                6'h1c: begin // MUL
                    if (funct == 6'h02) begin RegDst=1; RegWrite=1; ALUControl=4'd5; uses_rs=1; uses_rt=1; end
                    else illegal_internal = 1'b1;
                end
                6'h02: begin Jump=1; end                                                                // J
                6'h03: begin Jump=1; Jal=1; RegWrite=1; end                                             // JAL
                6'h04: begin Branch=1; BranchType=3'd0; uses_rs=1; uses_rt=1; end                       // BEQ
                6'h05: begin Branch=1; BranchType=3'd1; uses_rs=1; uses_rt=1; end                       // BNE
                6'h06: begin Branch=1; BranchType=3'd2; uses_rs=1; end                                  // BLEZ
                6'h07: begin Branch=1; BranchType=3'd3; uses_rs=1; end                                  // BGTZ
                6'h08, 6'h09: begin ALUSrc=1; RegWrite=1; ALUControl=4'd2; uses_rs=1; end               // ADDI/ADDIU
                6'h0a: begin ALUSrc=1; RegWrite=1; ALUControl=4'd7; uses_rs=1; end                      // SLTI
                6'h0b: begin ALUSrc=1; RegWrite=1; ALUControl=4'd8; uses_rs=1; end                      // SLTIU
                6'h0c: begin ALUSrc=1; ZeroExt=1; RegWrite=1; ALUControl=4'd0; uses_rs=1; end           // ANDI
                6'h0d: begin ALUSrc=1; ZeroExt=1; RegWrite=1; ALUControl=4'd1; uses_rs=1; end           // ORI
                6'h0e: begin ALUSrc=1; ZeroExt=1; RegWrite=1; ALUControl=4'd3; uses_rs=1; end           // XORI
                6'h0f: begin ALUSrc=1; RegWrite=1; ALUControl=4'd13; end                                // LUI
                6'h20: begin ALUSrc=1; MemtoReg=1; RegWrite=1; ALUControl=4'd2; MemSize=2'b00; LoadUnsigned=0; uses_rs=1; end // LB
                6'h21: begin ALUSrc=1; MemtoReg=1; RegWrite=1; ALUControl=4'd2; MemSize=2'b01; LoadUnsigned=0; uses_rs=1; end // LH
                6'h23: begin ALUSrc=1; MemtoReg=1; RegWrite=1; ALUControl=4'd2; MemSize=2'b10; LoadUnsigned=0; uses_rs=1; end // LW
                6'h24: begin ALUSrc=1; MemtoReg=1; RegWrite=1; ALUControl=4'd2; MemSize=2'b00; LoadUnsigned=1; uses_rs=1; end // LBU
                6'h25: begin ALUSrc=1; MemtoReg=1; RegWrite=1; ALUControl=4'd2; MemSize=2'b01; LoadUnsigned=1; uses_rs=1; end // LHU
                6'h28: begin ALUSrc=1; MemWrite=1; ALUControl=4'd2; MemSize=2'b00; uses_rs=1; uses_rt=1; end // SB
                6'h29: begin ALUSrc=1; MemWrite=1; ALUControl=4'd2; MemSize=2'b01; uses_rs=1; uses_rt=1; end // SH
                6'h2b: begin ALUSrc=1; MemWrite=1; ALUControl=4'd2; MemSize=2'b10; uses_rs=1; uses_rt=1; end // SW
                default: illegal_internal = 1'b1;
            endcase
        end
    end
endmodule

module mcu_forwarding_unit (
    input  wire [4:0] ex_rs, ex_rt,
    input  wire       mem_valid, mem_RegWrite, mem_MemtoReg,
    input  wire [4:0] mem_write_reg,
    input  wire       wb_valid, wb_RegWrite,
    input  wire [4:0] wb_write_reg,
    output reg  [1:0] ForwardA, ForwardB
);
    always @(*) begin
        if (mem_valid && mem_RegWrite && !mem_MemtoReg && (mem_write_reg != 5'd0) && (mem_write_reg == ex_rs))
            ForwardA = 2'b10;
        else if (wb_valid && wb_RegWrite && (wb_write_reg != 5'd0) && (wb_write_reg == ex_rs))
            ForwardA = 2'b01;
        else
            ForwardA = 2'b00;

        if (mem_valid && mem_RegWrite && !mem_MemtoReg && (mem_write_reg != 5'd0) && (mem_write_reg == ex_rt))
            ForwardB = 2'b10;
        else if (wb_valid && wb_RegWrite && (wb_write_reg != 5'd0) && (wb_write_reg == ex_rt))
            ForwardB = 2'b01;
        else
            ForwardB = 2'b00;
    end
endmodule

module mcu_hazard_unit (
    input  wire       id_valid,
    input  wire [4:0] id_rs, id_rt,
    input  wire       id_uses_rs, id_uses_rt, id_Jump,
    input  wire       ex_valid, ex_MemtoReg,
    input  wire [4:0] ex_rt,
    input  wire       ex_redirect,
    input  wire       irq_take,
    output wire       lw_stall, id_jump_taken,
    output wire       pc_en, if_id_en, if_id_clr, id_ex_clr
);
    assign lw_stall      = id_valid && ex_valid && ex_MemtoReg && (ex_rt != 5'd0) &&
                           ((id_uses_rs && (ex_rt == id_rs)) || (id_uses_rt && (ex_rt == id_rt)));
    assign id_jump_taken = id_valid & id_Jump & (~ex_redirect) & (~irq_take);
    assign pc_en         = (~lw_stall) | ex_redirect;
    assign if_id_en      = ~lw_stall;
    assign if_id_clr     = ex_redirect | id_jump_taken | irq_take;
    assign id_ex_clr     = ex_redirect | lw_stall | irq_take;
endmodule

module mcu_IF_ID_reg (
    input  wire        clk, rst_n, step_en, en, clr,
    input  wire        if_valid,
    input  wire [31:0] if_pc, if_pc_plus_4, if_instr,
    output reg         id_valid,
    output reg  [31:0] id_pc, id_pc_plus_4, id_instr
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            id_valid <= 0; id_pc <= 0; id_pc_plus_4 <= 0; id_instr <= 0;
        end else if (step_en) begin
            if (clr) begin
                id_valid <= 0; id_pc <= 0; id_pc_plus_4 <= 0; id_instr <= 0;
            end else if (en) begin
                id_valid <= if_valid; id_pc <= if_pc; id_pc_plus_4 <= if_pc_plus_4; id_instr <= if_instr;
            end
        end
    end
endmodule

module mcu_ID_EX_reg (
    input  wire        clk, rst_n, step_en, clr,
    input  wire        id_valid,
    input  wire [31:0] id_pc, id_pc_plus_4,
    input  wire        id_RegWrite, id_MemtoReg, id_MemWrite,
    input  wire        id_Branch, id_Jump, id_Jal, id_Jr, id_Eret,
    input  wire [2:0]  id_BranchType,
    input  wire [1:0]  id_MemSize,
    input  wire        id_LoadUnsigned,
    input  wire [1:0]  id_MovCond,
    input  wire [3:0]  id_ALUControl,
    input  wire        id_ALUSrc, id_RegDst, id_illegal,
    input  wire [31:0] id_rd1, id_rd2, id_ext_imm,
    input  wire [15:0] id_imm16,
    input  wire [4:0]  id_shamt, id_rs, id_rt, id_rd,
    output reg         ex_valid,
    output reg  [31:0] ex_pc, ex_pc_plus_4,
    output reg         ex_RegWrite, ex_MemtoReg, ex_MemWrite,
    output reg         ex_Branch, ex_Jump, ex_Jal, ex_Jr, ex_Eret,
    output reg  [2:0]  ex_BranchType,
    output reg  [1:0]  ex_MemSize,
    output reg         ex_LoadUnsigned,
    output reg  [1:0]  ex_MovCond,
    output reg  [3:0]  ex_ALUControl,
    output reg         ex_ALUSrc, ex_RegDst, ex_illegal,
    output reg  [31:0] ex_rd1, ex_rd2, ex_ext_imm,
    output reg  [15:0] ex_imm16,
    output reg  [4:0]  ex_shamt, ex_rs, ex_rt, ex_rd
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ex_valid<=0; ex_pc<=0; ex_pc_plus_4<=0;
            ex_RegWrite<=0; ex_MemtoReg<=0; ex_MemWrite<=0;
            ex_Branch<=0; ex_BranchType<=0; ex_Jump<=0; ex_Jal<=0; ex_Jr<=0; ex_Eret<=0;
            ex_MemSize<=2'b10; ex_LoadUnsigned<=0; ex_MovCond<=2'b00;
            ex_ALUControl<=0; ex_ALUSrc<=0; ex_RegDst<=0; ex_illegal<=0;
            ex_rd1<=0; ex_rd2<=0; ex_ext_imm<=0; ex_imm16<=0;
            ex_shamt<=0; ex_rs<=0; ex_rt<=0; ex_rd<=0;
        end else if (step_en) begin
            if (clr) begin
                ex_valid<=0; ex_pc<=0; ex_pc_plus_4<=0;
                ex_RegWrite<=0; ex_MemtoReg<=0; ex_MemWrite<=0;
                ex_Branch<=0; ex_BranchType<=0; ex_Jump<=0; ex_Jal<=0; ex_Jr<=0; ex_Eret<=0;
                ex_MemSize<=2'b10; ex_LoadUnsigned<=0; ex_MovCond<=2'b00;
                ex_ALUControl<=0; ex_ALUSrc<=0; ex_RegDst<=0; ex_illegal<=0;
                ex_rd1<=0; ex_rd2<=0; ex_ext_imm<=0; ex_imm16<=0;
                ex_shamt<=0; ex_rs<=0; ex_rt<=0; ex_rd<=0;
            end else begin
                ex_valid<=id_valid; ex_pc<=id_pc; ex_pc_plus_4<=id_pc_plus_4;
                ex_RegWrite<=id_RegWrite; ex_MemtoReg<=id_MemtoReg; ex_MemWrite<=id_MemWrite;
                ex_Branch<=id_Branch; ex_BranchType<=id_BranchType;
                ex_Jump<=id_Jump; ex_Jal<=id_Jal; ex_Jr<=id_Jr; ex_Eret<=id_Eret;
                ex_MemSize<=id_MemSize; ex_LoadUnsigned<=id_LoadUnsigned; ex_MovCond<=id_MovCond;
                ex_ALUControl<=id_ALUControl; ex_ALUSrc<=id_ALUSrc; ex_RegDst<=id_RegDst;
                ex_illegal<=id_illegal;
                ex_rd1<=id_rd1; ex_rd2<=id_rd2; ex_ext_imm<=id_ext_imm;
                ex_imm16<=id_imm16; ex_shamt<=id_shamt; ex_rs<=id_rs; ex_rt<=id_rt; ex_rd<=id_rd;
            end
        end
    end
endmodule

module mcu_EX_MEM_reg (
    input  wire        clk, rst_n, step_en,
    input  wire        ex_valid,
    input  wire [31:0] ex_pc,
    input  wire        ex_RegWrite, ex_MemtoReg, ex_is_mmio,
    input  wire [1:0]  ex_mem_size,
    input  wire        ex_load_unsigned,
    input  wire [31:0] ex_alu_result,
    input  wire [4:0]  ex_write_reg,
    input  wire        ex_mem_fault, ex_illegal,
    output reg         mem_valid,
    output reg  [31:0] mem_pc,
    output reg         mem_RegWrite, mem_MemtoReg, mem_is_mmio,
    output reg  [1:0]  mem_size,
    output reg         mem_load_unsigned,
    output reg  [31:0] mem_alu_result,
    output reg  [4:0]  mem_write_reg,
    output reg         mem_fault, mem_illegal
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_valid<=0; mem_pc<=0; mem_RegWrite<=0; mem_MemtoReg<=0;
            mem_is_mmio<=0; mem_size<=2'b10; mem_load_unsigned<=0;
            mem_alu_result<=0; mem_write_reg<=0; mem_fault<=0; mem_illegal<=0;
        end else if (step_en) begin
            mem_valid<=ex_valid; mem_pc<=ex_pc;
            mem_RegWrite<=ex_RegWrite; mem_MemtoReg<=ex_MemtoReg;
            mem_is_mmio<=ex_is_mmio; mem_size<=ex_mem_size; mem_load_unsigned<=ex_load_unsigned;
            mem_alu_result<=ex_alu_result; mem_write_reg<=ex_write_reg;
            mem_fault<=ex_mem_fault; mem_illegal<=ex_illegal;
        end
    end
endmodule

module mcu_MEM_WB_reg (
    input  wire        clk, rst_n, step_en,
    input  wire        mem_valid, mem_RegWrite, mem_MemtoReg,
    input  wire [31:0] mem_read_data, mem_alu_result,
    input  wire [4:0]  mem_write_reg,
    output reg         wb_valid, wb_RegWrite, wb_MemtoReg,
    output reg  [31:0] wb_read_data, wb_alu_result,
    output reg  [4:0]  wb_write_reg
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_valid<=0; wb_RegWrite<=0; wb_MemtoReg<=0;
            wb_read_data<=0; wb_alu_result<=0; wb_write_reg<=0;
        end else if (step_en) begin
            wb_valid<=mem_valid; wb_RegWrite<=mem_RegWrite; wb_MemtoReg<=mem_MemtoReg;
            wb_read_data<=mem_read_data; wb_alu_result<=mem_alu_result; wb_write_reg<=mem_write_reg;
        end
    end
endmodule

// ============================================================================
// 6. CHUYEN DOI NHI PHAN 20-BIT -> 6 SO THAP PHAN BCD (DOUBLE-DABBLE)
// ============================================================================
module mcu_bin2bcd_20 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [19:0] bin_in,
    output reg  [23:0] bcd_out
);
    // [FIX 1] Cat doi 20 tang +3 thanh 2 tang pipeline (10 + 10) qua thanh ghi s1_reg
    // Dung rieng i1, i2 tranh loi multi-driver trong Quartus; giam tre Path 5 ~18.9ns -> ~9.5ns
    reg [43:0] s1_comb, s1_reg, s2_comb;
    integer i1, i2;

    always @(*) begin
        s1_comb = (bin_in > 20'd999_999) ? {24'd0, 20'd999_999} : {24'd0, bin_in};
        for (i1 = 0; i1 < 10; i1 = i1 + 1) begin
            if (s1_comb[23:20] >= 4'd5) s1_comb[23:20] = s1_comb[23:20] + 4'd3;
            if (s1_comb[27:24] >= 4'd5) s1_comb[27:24] = s1_comb[27:24] + 4'd3;
            if (s1_comb[31:28] >= 4'd5) s1_comb[31:28] = s1_comb[31:28] + 4'd3;
            if (s1_comb[35:32] >= 4'd5) s1_comb[35:32] = s1_comb[35:32] + 4'd3;
            if (s1_comb[39:36] >= 4'd5) s1_comb[39:36] = s1_comb[39:36] + 4'd3;
            if (s1_comb[43:40] >= 4'd5) s1_comb[43:40] = s1_comb[43:40] + 4'd3;
            s1_comb = s1_comb << 1;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) s1_reg <= 44'd0;
        else        s1_reg <= s1_comb;
    end

    always @(*) begin
        s2_comb = s1_reg;
        for (i2 = 0; i2 < 10; i2 = i2 + 1) begin
            if (s2_comb[23:20] >= 4'd5) s2_comb[23:20] = s2_comb[23:20] + 4'd3;
            if (s2_comb[27:24] >= 4'd5) s2_comb[27:24] = s2_comb[27:24] + 4'd3;
            if (s2_comb[31:28] >= 4'd5) s2_comb[31:28] = s2_comb[31:28] + 4'd3;
            if (s2_comb[35:32] >= 4'd5) s2_comb[35:32] = s2_comb[35:32] + 4'd3;
            if (s2_comb[39:36] >= 4'd5) s2_comb[39:36] = s2_comb[39:36] + 4'd3;
            if (s2_comb[43:40] >= 4'd5) s2_comb[43:40] = s2_comb[43:40] + 4'd3;
            s2_comb = s2_comb << 1;
        end
        bcd_out = s2_comb[43:20];
    end
endmodule

// ============================================================================
// 7. GIAI MA LED 7 DOAN ANODE CHUNG CO TAT HAN DIGIT THUA & BAT CHAM DP
// ============================================================================
module mcu_7seg_blank (
    input  wire [4:0] code,
    input  wire       dp,
    output reg  [7:0] seg
);
    reg [6:0] seg7;
    always @(*) begin
        case (code)
            5'h00: seg7 = 7'b100_0000; // 0
            5'h01: seg7 = 7'b111_1001; // 1
            5'h02: seg7 = 7'b010_0100; // 2
            5'h03: seg7 = 7'b011_0000; // 3
            5'h04: seg7 = 7'b001_1001; // 4
            5'h05: seg7 = 7'b001_0010; // 5
            5'h06: seg7 = 7'b000_0010; // 6
            5'h07: seg7 = 7'b111_1000; // 7
            5'h08: seg7 = 7'b000_0000; // 8
            5'h09: seg7 = 7'b001_0000; // 9
            5'h0A: seg7 = 7'b000_1000; // A
            5'h0B: seg7 = 7'b000_0011; // b
            5'h0C: seg7 = 7'b100_0110; // C
            5'h0D: seg7 = 7'b010_0001; // d
            5'h0E: seg7 = 7'b000_0110; // E
            5'h0F: seg7 = 7'b000_1110; // F
            default: seg7 = 7'b111_1111; // TAT HAN
        endcase
        seg = {~dp, seg7};
    end
endmodule