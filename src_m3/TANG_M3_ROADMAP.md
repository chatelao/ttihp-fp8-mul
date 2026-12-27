# Tang Nano 4K Cortex-M3 Testbench Roadmap

1. [x] **Hardware Setup (Gowin EDA & Pure-Fabric UART)**
    - [x] Instantiate `Gowin_EMPU_Top` IP core in the project (Implemented in `../src_gowin/tt_gowin_top_m3.v`).
    - [x] Configure IP: Enable AHB (`0xA0000000`), APB (`0x40002400`), UART0, and 16-bit internal fabric GPIO0.
    - [x] Allocate 32KB UserFlash / 16KB+ SRAM (Defined in `link.ld`).
    - [x] Connect fabric signals: 16-bit multiplexed interface (GPIO[7:0] Data, GPIO[10:8] Addr, GPIO[11] Clk, GPIO[12] Rst, GPIO[13] Ena, GPIO[14] WEN).
    - [x] Add pure-fabric open-source UART bridge (`../src_gowin/tt_gowin_uart_top.v`, `tangnano4k_uart.cst`) for OSS Yosys/nextpnr/gowin_pack bitstreams.
2. [x] **M3 Software Implementation**
    - [x] Define verified `GW1NS-4C` base addresses: UART0 (`0x40004000`, `BAUDDIV = 234` at `+0x10`) and CMSDK GPIO0 (`0x40010000`, `DATAOUT`/`OUTENSET`/`OUTENCLR`) in `main.c`.
    - [x] Implement low-level UART drivers (`uart_putc`, `uart_puts`, `uart_getc`).
    - [x] Implement GPIO, APB, AHB, and AHB-DMA drivers (`make MODE=GPIO|APB|AHB|AHB_DMA`) in `main.c`.
    - [x] Develop interactive CLI in `main()` with support for E4M3, E5M2, INT8 (`Q1.6`), Packed FP4, MX+, and Short Protocol tests.
    - [x] Implement LNS mode toggling for dynamic multiplier research.
3. [x] **Toolchain and Compilation**
    - [x] Set up Arm GNU Toolchain (`arm-none-eabi-gcc`) in local flow and CI.
    - [x] Configure linker script (`link.ld`) for 32KB UserFlash + 16KB SRAM with `ALIGN(4)`.
    - [x] Compile `main.c` and use `objcopy` to generate raw binary (`testbench.bin`) (Automated with `Makefile`).
4. [x] **Verification & Co-Simulation**
    - [x] Verify all 4 modes (`GPIO`, `APB`, `AHB`, `AHB_DMA`) in Unicorn + cocotb CPU–RTL co-simulation (`../test/Makefile_m3_cosim`).
    - [ ] Flash Gowin EDA `bitstream.fs` + `testbench.bin` via `openFPGALoader -b tangnano4k -f bitstream.fs --mcufw testbench.bin` on physical hardware.
    - [ ] Connect serial terminal at 115200 baud over cross-connected BL702 USB-C bridge (Pins 44/46, Bank 1 `LVCMOS33`).
5. [x] **Troubleshooting and Refinement**
    - [x] Evacuate JTAG/DONE pins (`7, 8, 9`) and move UART0 to Bank 1 3.3V Pins 44/46 (`../src_gowin/tangnano4k_m3.cst`).
    - [x] Verify `GPIO0_DATAOUT` read-modify-write and edge-triggered `mac_ena` pulse timing.
    - [x] Audit physical pin usage and bank voltages (`docs/TANG_NANO_4K_REVIEW.md`).
