`default_nettype none

/* Pure-Fabric Open-Source UART-to-MAC Top-Level for Sipeed Tang Nano 4K
 *
 * Allows 100% open-source synthesis + PnR + bitstream generation (Yosys +
 * nextpnr + gowin_pack) without proprietary Gowin EDA EMPU IP encryption.
 * Assumes BL702 USB-C bridge is cross-connected to Pin 46 (TX) / Pin 44 (RX)
 * at 115200 baud (27 MHz clock -> divider 234).
 *
 * UART Commands (115200 8N1):
 *   'v' / 'V' : Print firmware/gateware ID ("TT-MXFP8-UART-v1\r\n")
 *   't' / 'T' : Run autonomous E4M3 1.0 x 1.0 x 32 dot product ("00002000\r\n")
 *   'r' / 'R' : Reset MAC (4 cycles rst_n=0) and reply 'K'
 *   's' <ui_in> <uio_in> : Single-step MAC (1 cycle ena=1) and reply uo_out byte
 */
module tt_gowin_uart_top #(
    parameter ALIGNER_WIDTH = 40,
    parameter ACCUMULATOR_WIDTH = 40,
    parameter SUPPORT_E4M3 = 1,
    parameter SUPPORT_E5M2 = 1,
    parameter SUPPORT_MXFP6 = 1,
    parameter SUPPORT_MXFP4 = 1,
    parameter SUPPORT_INT8 = 1,
    parameter SUPPORT_PIPELINING = 1,
    parameter SUPPORT_ADV_ROUNDING = 1,
    parameter SUPPORT_MIXED_PRECISION = 1,
    parameter SUPPORT_VECTOR_PACKING = 1,
    parameter SUPPORT_PACKED_SERIAL = 0,
    parameter SUPPORT_INPUT_BUFFERING = 0,
    parameter SUPPORT_MX_PLUS = 1,
    parameter SUPPORT_SERIAL = 0,
    parameter SERIAL_K_FACTOR = 8,
    parameter ENABLE_SHARED_SCALING = 1,
    parameter USE_LNS_MUL = 0,
    parameter USE_LNS_MUL_PRECISE = 0,
    parameter SUPPORT_DEBUG = 1,
    parameter SUPPORT_FLOAT32 = 1,
    parameter CLK_FREQ_HZ = 27000000,
    parameter BAUD_RATE = 115200
)(
    input  wire clk,      // 27 MHz crystal (Pin 45, Bank 1, LVCMOS33)
    input  wire rst_n,    // Active-low S2 button (Pin 15, Bank 3, LVCMOS18)
    input  wire uart_rx,  // Pin 44 (Bank 1, LVCMOS33)
    output reg  uart_tx,  // Pin 46 (Bank 1, LVCMOS33)
    output wire led       // Pin 10 (Bank 0, LVCMOS33, active-low status)
);

    localparam integer BAUD_DIV = CLK_FREQ_HZ / BAUD_RATE; // 234 @ 27 MHz
    localparam integer HALF_BAUD = BAUD_DIV / 2;

    // 2-FF input synchronizers
    reg [1:0] rst_n_sync;
    reg [2:0] rx_sync;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rst_n_sync <= 2'b00;
        end else begin
            rst_n_sync <= {rst_n_sync[0], 1'b1};
        end
    end
    wire sys_rst_n = rst_n_sync[1];

    always @(posedge clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            rx_sync <= 3'b111;
        end else begin
            rx_sync <= {rx_sync[1:0], uart_rx};
        end
    end
    wire rx_bit = rx_sync[2];

    // --- UART Receiver (115200 8N1) ---
    reg [1:0] rx_state;
    reg [8:0] rx_clk_cnt;
    reg [2:0] rx_bit_idx;
    reg [7:0] rx_shift;
    reg [7:0] rx_data;
    reg       rx_valid;

    localparam RX_IDLE  = 2'd0;
    localparam RX_START = 2'd1;
    localparam RX_DATA  = 2'd2;
    localparam RX_STOP  = 2'd3;

    always @(posedge clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            rx_state   <= RX_IDLE;
            rx_clk_cnt <= 9'd0;
            rx_bit_idx <= 3'd0;
            rx_shift   <= 8'd0;
            rx_data    <= 8'd0;
            rx_valid   <= 1'b0;
        end else begin
            rx_valid <= 1'b0;
            case (rx_state)
                RX_IDLE: begin
                    if (!rx_bit) begin
                        rx_state   <= RX_START;
                        rx_clk_cnt <= 9'd0;
                    end
                end
                RX_START: begin
                    if (rx_clk_cnt == HALF_BAUD[8:0]) begin
                        if (!rx_bit) begin
                            rx_state   <= RX_DATA;
                            rx_clk_cnt <= 9'd0;
                            rx_bit_idx <= 3'd0;
                        end else begin
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 9'd1;
                    end
                end
                RX_DATA: begin
                    if (rx_clk_cnt == (BAUD_DIV[8:0] - 9'd1)) begin
                        rx_clk_cnt <= 9'd0;
                        rx_shift   <= {rx_bit, rx_shift[7:1]};
                        if (rx_bit_idx == 3'd7) begin
                            rx_state <= RX_STOP;
                        end else begin
                            rx_bit_idx <= rx_bit_idx + 3'd1;
                        end
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 9'd1;
                    end
                end
                RX_STOP: begin
                    if (rx_clk_cnt == (BAUD_DIV[8:0] - 9'd1)) begin
                        rx_state <= RX_IDLE;
                        if (rx_bit) begin
                            rx_data  <= rx_shift;
                            rx_valid <= 1'b1;
                        end
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 9'd1;
                    end
                end
            endcase
        end
    end

    // --- UART Transmitter (115200 8N1) ---
    reg       tx_active;
    reg [8:0] tx_clk_cnt;
    reg [3:0] tx_bit_idx;
    reg [8:0] tx_shift;
    reg       tx_start;
    reg [7:0] tx_byte;

    always @(posedge clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            uart_tx    <= 1'b1;
            tx_active  <= 1'b0;
            tx_clk_cnt <= 9'd0;
            tx_bit_idx <= 4'd0;
            tx_shift   <= 9'h1FF;
        end else if (!tx_active) begin
            uart_tx <= 1'b1;
            if (tx_start) begin
                tx_active  <= 1'b1;
                tx_clk_cnt <= 9'd0;
                tx_bit_idx <= 4'd0;
                tx_shift   <= {1'b1, tx_byte}; // stop, data[7:0]
                uart_tx    <= 1'b0;            // start bit
            end
        end else begin
            if (tx_clk_cnt == (BAUD_DIV[8:0] - 9'd1)) begin
                tx_clk_cnt <= 9'd0;
                if (tx_bit_idx == 4'd9) begin
                    tx_active <= 1'b0;
                    uart_tx   <= 1'b1;
                end else begin
                    tx_bit_idx <= tx_bit_idx + 4'd1;
                    uart_tx    <= tx_shift[0];
                    tx_shift   <= {1'b1, tx_shift[8:1]};
                end
            end else begin
                tx_clk_cnt <= tx_clk_cnt + 9'd1;
            end
        end
    end

    // --- MAC Instance (Zero-Skew Global Clock + 1-Cycle Synchronous Enable) ---
    reg  [7:0] mac_ui_in;
    reg  [7:0] mac_uio_in;
    reg        mac_ena;
    reg        mac_rst_n;
    wire [7:0] mac_uo_out;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [7:0] mac_uio_out;
    wire [7:0] mac_uio_oe;
    /* verilator lint_on UNUSEDSIGNAL */

    tt_um_chatelao_fp8_multiplier #(
        .ALIGNER_WIDTH(ALIGNER_WIDTH),
        .ACCUMULATOR_WIDTH(ACCUMULATOR_WIDTH),
        .SUPPORT_E4M3(SUPPORT_E4M3),
        .SUPPORT_E5M2(SUPPORT_E5M2),
        .SUPPORT_MXFP6(SUPPORT_MXFP6),
        .SUPPORT_MXFP4(SUPPORT_MXFP4),
        .SUPPORT_INT8(SUPPORT_INT8),
        .SUPPORT_PIPELINING(SUPPORT_PIPELINING),
        .SUPPORT_ADV_ROUNDING(SUPPORT_ADV_ROUNDING),
        .SUPPORT_MIXED_PRECISION(SUPPORT_MIXED_PRECISION),
        .SUPPORT_VECTOR_PACKING(SUPPORT_VECTOR_PACKING),
        .SUPPORT_PACKED_SERIAL(SUPPORT_PACKED_SERIAL),
        .SUPPORT_INPUT_BUFFERING(SUPPORT_INPUT_BUFFERING),
        .SUPPORT_MX_PLUS(SUPPORT_MX_PLUS),
        .SUPPORT_SERIAL(SUPPORT_SERIAL),
        .SERIAL_K_FACTOR(SERIAL_K_FACTOR),
        .ENABLE_SHARED_SCALING(ENABLE_SHARED_SCALING),
        .USE_LNS_MUL(USE_LNS_MUL),
        .USE_LNS_MUL_PRECISE(USE_LNS_MUL_PRECISE),
        .SUPPORT_DEBUG(SUPPORT_DEBUG),
        .SUPPORT_FLOAT32(SUPPORT_FLOAT32)
    ) mac_inst (
        .ui_in(mac_ui_in),
        .uo_out(mac_uo_out),
        .uio_in(mac_uio_in),
        .uio_out(mac_uio_out),
        .uio_oe(mac_uio_oe),
        .ena(mac_ena),
        .clk(clk),
        .rst_n(mac_rst_n)
    );

    // --- Hex ASCII Helper ---
    function automatic [7:0] hex_char(input [3:0] nib);
        begin
            hex_char = (nib < 4'd10) ? (8'd48 + {4'd0, nib}) : (8'd55 + {4'd0, nib});
        end
    endfunction

    // --- Bridge Control FSM ---
    localparam ST_IDLE          = 4'd0;
    localparam ST_WAIT_UI       = 4'd1;
    localparam ST_WAIT_UIO      = 4'd2;
    localparam ST_STEP_WAIT     = 4'd3;
    localparam ST_TX_WAIT       = 4'd4;
    localparam ST_RESET_HOLD    = 4'd5;
    localparam ST_VER_STR       = 4'd6;
    localparam ST_TEST_RESET    = 4'd7;
    localparam ST_TEST_DRIVE    = 4'd8;
    localparam ST_TEST_STEP     = 4'd9;
    localparam ST_TEST_PRINT    = 4'd10;
    localparam ST_STEP_CAPTURE  = 4'd11;

    reg [3:0]  ctrl_state;
    reg [5:0]  step_idx;
    reg [4:0]  str_idx;
    reg [31:0] result_shift;
    reg        tx_pending;

    function automatic [7:0] ver_char(input [4:0] idx);
        begin
            case (idx)
                5'd0:  ver_char = "T";
                5'd1:  ver_char = "T";
                5'd2:  ver_char = "-";
                5'd3:  ver_char = "M";
                5'd4:  ver_char = "X";
                5'd5:  ver_char = "F";
                5'd6:  ver_char = "P";
                5'd7:  ver_char = "8";
                5'd8:  ver_char = "-";
                5'd9:  ver_char = "U";
                5'd10: ver_char = "A";
                5'd11: ver_char = "R";
                5'd12: ver_char = "T";
                5'd13: ver_char = "-";
                5'd14: ver_char = "v";
                5'd15: ver_char = "1";
                5'd16: ver_char = "\r";
                5'd17: ver_char = "\n";
                default: ver_char = "\n";
            endcase
        end
    endfunction

    always @(posedge clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            ctrl_state   <= ST_IDLE;
            mac_ui_in    <= 8'd0;
            mac_uio_in   <= 8'd0;
            mac_ena      <= 1'b0;
            mac_rst_n    <= 1'b0;
            tx_start     <= 1'b0;
            tx_byte      <= 8'd0;
            tx_pending   <= 1'b0;
            step_idx     <= 6'd0;
            str_idx      <= 5'd0;
            result_shift <= 32'd0;
        end else begin
            mac_ena  <= 1'b0;
            tx_start <= 1'b0;

            if (tx_pending) begin
                if (!tx_active) begin
                    tx_start   <= 1'b1;
                    tx_pending <= 1'b0;
                end
            end else begin
                case (ctrl_state)
                    ST_IDLE: begin
                        mac_rst_n <= 1'b1;
                        if (rx_valid) begin
                            if (rx_data == "r" || rx_data == "R") begin
                                mac_rst_n  <= 1'b0;
                                step_idx   <= 6'd0;
                                ctrl_state <= ST_RESET_HOLD;
                            end else if (rx_data == "s" || rx_data == "S") begin
                                ctrl_state <= ST_WAIT_UI;
                            end else if (rx_data == "v" || rx_data == "V") begin
                                str_idx    <= 5'd0;
                                ctrl_state <= ST_VER_STR;
                            end else if (rx_data == "t" || rx_data == "T") begin
                                mac_rst_n    <= 1'b0;
                                step_idx     <= 6'd0;
                                result_shift <= 32'd0;
                                ctrl_state   <= ST_TEST_RESET;
                            end
                        end
                    end

                    ST_RESET_HOLD: begin
                        if (step_idx == 6'd3) begin
                            mac_rst_n  <= 1'b1;
                            tx_byte    <= "K";
                            tx_pending <= 1'b1;
                            ctrl_state <= ST_TX_WAIT;
                        end else begin
                            step_idx <= step_idx + 6'd1;
                        end
                    end

                    ST_WAIT_UI: begin
                        if (rx_valid) begin
                            mac_ui_in  <= rx_data;
                            ctrl_state <= ST_WAIT_UIO;
                        end
                    end

                    ST_WAIT_UIO: begin
                        if (rx_valid) begin
                            mac_uio_in <= rx_data;
                            mac_ena    <= 1'b1;
                            ctrl_state <= ST_STEP_WAIT;
                        end
                    end

                    ST_STEP_WAIT: begin
                        // mac_ena is high during this cycle; capture updated mac_uo_out next cycle
                        ctrl_state <= ST_STEP_CAPTURE;
                    end

                    ST_STEP_CAPTURE: begin
                        tx_byte    <= mac_uo_out;
                        tx_pending <= 1'b1;
                        ctrl_state <= ST_TX_WAIT;
                    end

                    ST_TX_WAIT: begin
                        if (!tx_active) begin
                            ctrl_state <= ST_IDLE;
                        end
                    end

                    ST_VER_STR: begin
                        if (!tx_active) begin
                            tx_byte    <= ver_char(str_idx);
                            tx_pending <= 1'b1;
                            if (str_idx == 5'd17) begin
                                ctrl_state <= ST_TX_WAIT;
                            end else begin
                                str_idx <= str_idx + 5'd1;
                            end
                        end
                    end

                    ST_TEST_RESET: begin
                        if (step_idx == 6'd3) begin
                            mac_rst_n  <= 1'b1;
                            step_idx   <= 6'd0;
                            ctrl_state <= ST_TEST_DRIVE;
                        end else begin
                            step_idx <= step_idx + 6'd1;
                        end
                    end

                    ST_TEST_DRIVE: begin
                        // Drive inputs for Cycle step_idx (divided clock rate via ST_TEST_DRIVE -> ST_TEST_STEP -> next)
                        if (step_idx == 6'd0) begin
                            mac_ui_in  <= 8'h00; // Standard mode
                            mac_uio_in <= 8'h00;
                        end else if (step_idx == 6'd1 || step_idx == 6'd2) begin
                            mac_ui_in  <= 8'd127; // Scale = 1.0
                            mac_uio_in <= 8'h00;  // E4M3
                        end else if (step_idx <= 6'd34) begin
                            mac_ui_in  <= 8'h38; // 1.0 in E4M3
                            mac_uio_in <= 8'h38; // 1.0 in E4M3
                        end else begin
                            mac_ui_in  <= 8'h00;
                            mac_uio_in <= 8'h00;
                        end
                        mac_ena    <= 1'b1;
                        ctrl_state <= ST_TEST_STEP;
                    end

                    ST_TEST_STEP: begin
                        // Wait 1 cycle so mac_inst updates cleanly before next step or reading byte
                        if (step_idx >= 6'd37 && step_idx <= 6'd40) begin
                            result_shift <= {result_shift[23:0], mac_uo_out};
                        end
                        if (step_idx == 6'd40) begin
                            str_idx    <= 5'd0;
                            ctrl_state <= ST_TEST_PRINT;
                        end else begin
                            step_idx   <= step_idx + 6'd1;
                            ctrl_state <= ST_TEST_DRIVE;
                        end
                    end

                    ST_TEST_PRINT: begin
                        if (!tx_active) begin
                            if (str_idx < 5'd8) begin
                                tx_byte <= hex_char(result_shift[31:28]);
                                result_shift <= {result_shift[27:0], 4'd0};
                                tx_pending <= 1'b1;
                                str_idx <= str_idx + 5'd1;
                            end else if (str_idx == 5'd8) begin
                                tx_byte <= "\r";
                                tx_pending <= 1'b1;
                                str_idx <= 5'd9;
                            end else begin
                                tx_byte <= "\n";
                                tx_pending <= 1'b1;
                                ctrl_state <= ST_TX_WAIT;
                            end
                        end
                    end

                    default: ctrl_state <= ST_IDLE;
                endcase
            end
        end
    end

    // Onboard active-low LED indicates activity (lights during UART/MAC work)
    assign led = (ctrl_state == ST_IDLE) && !tx_active;

endmodule
