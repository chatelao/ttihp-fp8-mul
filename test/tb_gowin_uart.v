`default_nettype none
`timescale 1ns/1ps

module tb_gowin_uart;
    reg  clk     = 1'b0;
    reg  rst_n   = 1'b0;
    reg  uart_rx = 1'b1;
    wire uart_tx;
    wire led;

    // Fast clock period scaled for simulation (10 ns period = 100 MHz, CLK_FREQ_HZ=1000000 -> BAUD_DIV=10 -> 100 ns/bit)
    always #5 clk = ~clk;

    tt_gowin_uart_top #(
        .ALIGNER_WIDTH(32),
        .ACCUMULATOR_WIDTH(32),
        .SUPPORT_E4M3(1),
        .SUPPORT_E5M2(1),
        .SUPPORT_MXFP6(0),
        .SUPPORT_MXFP4(1),
        .SUPPORT_INT8(1),
        .SUPPORT_PIPELINING(1),
        .SUPPORT_ADV_ROUNDING(0),
        .SUPPORT_MIXED_PRECISION(1),
        .SUPPORT_VECTOR_PACKING(1),
        .SUPPORT_PACKED_SERIAL(0),
        .SUPPORT_INPUT_BUFFERING(0),
        .SUPPORT_MX_PLUS(1),
        .SUPPORT_SERIAL(0),
        .ENABLE_SHARED_SCALING(1),
        .USE_LNS_MUL(0),
        .USE_LNS_MUL_PRECISE(0),
        .SUPPORT_DEBUG(1),
        .SUPPORT_FLOAT32(0),
        .CLK_FREQ_HZ(1000000),
        .BAUD_RATE(100000)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .uart_rx(uart_rx),
        .uart_tx(uart_tx),
        .led(led)
    );

    localparam integer BIT_NS = 100; // 10 clock cycles * 10 ns

    task uart_send_byte(input [7:0] b);
        integer i;
        begin
            uart_rx = 1'b0; // start bit
            #BIT_NS;
            for (i = 0; i < 8; i = i + 1) begin
                uart_rx = b[i];
                #BIT_NS;
            end
            uart_rx = 1'b1; // stop bit
            #BIT_NS;
            #BIT_NS;
        end
    endtask

    task uart_recv_byte(output [7:0] b);
        integer i;
        begin
            wait (uart_tx === 1'b0);
            #(BIT_NS + BIT_NS/2);
            for (i = 0; i < 8; i = i + 1) begin
                b[i] = uart_tx;
                #BIT_NS;
            end
            if (uart_tx !== 1'b1) begin
                $display("FAIL: Framing error on stop bit");
                $fatal(1);
            end
        end
    endtask

    reg [7:0] rx_b;
    reg [8*18-1:0] rx_str;
    integer idx;

    initial begin
        #50 rst_n = 1'b1;
        #100;

        // 1. Version command 'v' -> "TT-MXFP8-UART-v1\r\n"
        fork
            uart_send_byte("v");
            begin
                for (idx = 0; idx < 18; idx = idx + 1) begin
                    uart_recv_byte(rx_b);
                    rx_str = {rx_str[8*17-1:0], rx_b};
                end
            end
        join
        if (rx_str !== "TT-MXFP8-UART-v1\r\n") begin
            $display("FAIL: Expected version string, got %s", rx_str);
            $fatal(1);
        end
        $display("PASS: UART 'v' returned TT-MXFP8-UART-v1");

        // 2. Autonomous MAC self-test 't' -> "00002000\r\n" (E4M3 1.0 * 1.0 * 32 = 32.0)
        rx_str = 0;
        fork
            uart_send_byte("t");
            begin
                for (idx = 0; idx < 10; idx = idx + 1) begin
                    uart_recv_byte(rx_b);
                    rx_str = {rx_str[8*9-1:0], rx_b};
                end
            end
        join
        if (rx_str[79:0] !== "00002000\r\n") begin
            $display("FAIL: Expected 00002000\\r\\n, got %s", rx_str[79:0]);
            $fatal(1);
        end
        $display("PASS: UART 't' autonomous E4M3 dot product = 00002000");

        // 3. Binary reset 'r' -> 'K'
        fork
            uart_send_byte("r");
            uart_recv_byte(rx_b);
        join
        if (rx_b !== "K") begin
            $display("FAIL: Expected 'K' on reset, got 0x%02x", rx_b);
            $fatal(1);
        end

        // 4. Binary single-step 's' with Loopback Cycle 0 (0x50 ^ 0xA5 = 0xF5)
        fork
            begin
                uart_send_byte("s");
                uart_send_byte(8'h50);
                uart_send_byte(8'hA5);
            end
            uart_recv_byte(rx_b);
        join
        if (rx_b !== 8'hF5) begin
            $display("FAIL: Expected loopback 0xF5, got 0x%02x", rx_b);
            $fatal(1);
        end
        $display("PASS: UART 'r' + 's' binary step loopback = 0x%02x", rx_b);

        $finish;
    end
endmodule
