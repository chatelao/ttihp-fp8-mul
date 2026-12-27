# Tang Nano 4K Cortex-M3 Testbench Guide

This guide describes how to use the on-chip **Cortex-M3 (EMPU)** of the Sipeed Tang Nano 4K to test the OCP MXFP8 Streaming MAC Unit. Using the internal M3 allows for high-speed protocol verification and complex CLI-based testing without external hardware controllers.

## 1. Overview

The Gowin GW1NSR-4C FPGA includes a hard-core Cortex-M3 processor (EMPU). By connecting the M3's GPIOs to the MAC unit's input and output ports within the FPGA fabric, you can drive the 41-cycle streaming protocol entirely from C code.

### Benefits
- **High Speed**: The M3 can toggle GPIOs much faster than an external MCU over long wires.
- **Self-Contained**: No need for a Raspberry Pi Pico or logic analyzer for basic verification.
- **Serial Feedback**: Results are printed directly to the Tang Nano 4K's UART interface.

---

## 2. Serial Communication Setup

The Cortex-M3 communicates with your PC via **UART0**. There are two ways to connect:

### A. On-board USB-to-UART Bridge (BL702)
The Tang Nano 4K's on-board **BL702** USB-C controller is assumed cross-connected to the FPGA/M3 serial pins (`Pin 46` TX, `Pin 44` RX on 3.3 V Bank 1).
- **Connection**: Connect a USB-C cable from the Tang Nano 4K to your PC.
- **Port**: Appears as `/dev/ttyUSBx` (Linux) or a COM port (Windows).
- **Settings**: 115200 Baud, 8 Data bits, 1 Stop bit, No Parity (27 MHz clock / divider `234`).

### B. External FTDI / UART Adapter
If connecting an external 3.3 V USB-UART adapter directly to the Bank 1 header pins:

| Tang Nano 4K Pin | Signal | Bank / Voltage | External Adapter Pin |
|:---:|:---:|:---:|:---:|
| **44** | `uart_rx` | Bank 1 (3.3 V) | TXD |
| **46** | `uart_tx` | Bank 1 (3.3 V) | RXD |
| **GND** | Ground | — | GND |

*Note: Only Bank 0/1 pins are 3.3 V. Never apply 3.3 V to Bank 3 pins (13–23), which are powered at **1.8 V** for the internal HyperRAM.*

---

## 3. Hardware Setup (Gowin EDA & Pure-Fabric OSS Flow)

- **Gowin EDA Cortex-M3 Flow (`src_gowin/tt_gowin_top_m3.v`):** Instantiate the **`Gowin_EMPU_Top`** IP core (`gowin_empu_gw1ns4`) with `UART0`, internal fabric `GPIO0`, AMBA APB2 Master Slot 1 (`0x40002400`), and AMBA AHB2 Master/Slave (`0xA0000000`) enabled.
- **Pure-Fabric Open-Source UART Flow (`src_gowin/tt_gowin_uart_top.v`):** Built automatically by Yosys + `nextpnr` + `gowin_pack` in CI (`tangnano4k_UART.fs`), providing a standalone 115200-baud CLI/step bridge on Pins 44/46 without proprietary Gowin EDA IP.

### IP Configuration (`Gowin_EMPU_Top`)
1. **System**: Enable `AHB` (`TARGEXP0` / `INITEXP0`) and `APB` (`Slot 1`) buses.
2. **Peripherals**:
   - Enable `UART0` (for CLI).
   - Enable internal fabric `GPIO0` (`gpioin`, `gpioout`, `gpioouten`).
3. **Memory**: `GW1NSR-LV4C` provides 32 KB Embedded UserFlash (`0x00000000`) and 16 KB+ SRAM (`0x20000000`).

### Fabric Connections (16-bit Multiplexed Interface)
To accommodate the Cortex-M3's (EMCU) physical **16-pin GPIO limit**, a multiplexed interface is used. This mapping provides full access to the Tiny Tapeout buses (`ui`, `uo`, `uio`, `uioe`) and control signals.

#### GPIO Pin Mapping
| M3 GPIO Pin | Signal | Description |
|:---:|:---:|---|
| **[7:0]** | `DATA` | 8-bit Bidirectional Data Bus |
| **[10:8]** | `ADDR` | 3-bit Address Select |
| **[11]** | `clk` | MAC System Clock Edge (`mac_ena` pulse on rising edge) |
| **[12]** | `rst_n` | Reset (Active Low) |
| **[13]** | `ena` | Enable |
| **[14]** | `WEN` | Write Strobe (Active High) |
| **[15]** | - | Reserved |

#### Multiplexed Address Map
| Address (ADDR) | Function | Direction (from M3) |
|:---:|---|:---:|
| **0** | `ui_in` | Write |
| **1** | `uio_in` | Write |
| **2** | `uo_out` | Read |
| **3** | `uio_out` | Read |
| **4** | `uio_oe` | Read |

---

## 4. M3 Software CLI (C Implementation)

`src_m3/main.c` supports all four transport modes via `make MODE=GPIO|APB|AHB|AHB_DMA`.

### Register Map (Gowin `GW1NS-4C` EMPU, `IPUG931`)
- **UART0**: `0x40004000` (`BAUDDIV` at `+0x10`, `234` for 27 MHz @ 115200 baud)
- **GPIO0**: `0x40010000` (`DATA` `+0x00`, `DATAOUT` `+0x04`, `OUTENSET` `+0x10`, `OUTENCLR` `+0x14`)
- **APB2 Slot 1**: `0x40002400`
- **AHB2 Master (`TARGEXP0`)**: `0xA0000000`

### `main.c` Reference
For the full source, refer to `main.c`. Below are the core driver and interactive loop details.

#### Software Access (C Abstraction)
The firmware handles address selection and data-bus direction switching automatically through helper functions:

```c
// Latch a value into the MAC's ui_in bus
void write_ui_in(uint8_t val);

// Read the current output from the MAC's uo_out bus
uint8_t read_mac_uo();
```

#### Interactive CLI Commands

| Command | Mode | Format / Operation | Expected Result (1.0 x 1.0 x 32) |
|:---:|:---:|---|---|
| `t` | Standard | **E4M3** | `0x00002000` (32.0) |
| `e` | Standard | **E5M2** | `0x00002000` (32.0) |
| `i` | Standard | **INT8** (`0x40` = 1.0 in Q1.6) | `0x00002000` (32.0) |
| `y` | Standard | **INT8_SYM** (`0x40` = 1.0 in Q1.6) | `0x00002000` (32.0) |
| `p` | Packed | **Packed FP4** (Dual Lane) | `0x00002000` (32.0) |
| `m` | MX+ | **MX+ Extension** (E4M3, Offset=1, BM=Idx31) | `0x021107C0` (135431.75) |
| `s` | Short | **Short Protocol** (Reuse Scales) | `0x00002000` (32.0) |
| `l` | Toggle | **LNS Mode** (0:Std, 1:LNS, 2:Hybrid) | Varies |
| `v` | Info | **Firmware Version** | `1.3.0-M3-MXFP8` |

---

## 5. Verification Workflow

### Emulated Co-Simulation (Unicorn + cocotb)
You can run the real compiled ARM Cortex-M3 firmware against the full Verilog RTL locally without hardware across all four integration modes (`GPIO`, `APB`, `AHB`, `AHB_DMA`):

```bash
make -C test -f Makefile_m3_cosim all_modes
```

### Example: Verifying E4M3 Dot Product
1. Open your serial terminal (115200 baud).
2. Press `t`.
3. The M3 will drive the MAC unit with 32 elements of `1.0` (E4M3: `0x38`) and unit scales.
4. **Expected Output**:
   ```text
   E4M3 Standard...
   Result: 0x00002000
   ```
   *Explanation: `0x2000` is 8192 in fixed-point. $8192 / 256.0 = 32.0$.*

### Example: Verifying MX+ (High Precision)
1. Press `m`.
2. This mode uses a non-zero NBM Offset (`1`) and designates element 31 as the Block Max (`BM`, mantissa bits `{1'b1, data[6:0]}` at max exponent).
3. **Expected Output**:
   ```text
   MX+ Precision Research (E4M3, Offset=1, BM=Idx31)...
   Result: 0x021107C0
   ```
   *Explanation: 31 non-BM elements contribute $31 \times 0.5 \times 0.5 = 7.75$ (`0x07C0`), and the BM element contributes $368.0^2 = 135424.0$ (`0x02110000`).*

---

## 6. Execution

### Step 1: Compilation
Use the **Arm GNU Toolchain** (`arm-none-eabi-gcc`) to compile the firmware for any integration mode:

```bash
cd src_m3
make MODE=GPIO    # or APB, AHB, AHB_DMA
```

This produces `testbench.elf` and `testbench.bin` (raw Cortex-M3 machine code for the 32 KB UserFlash at `0x00000000`).

### Step 2: Bitstream & MCU UserFlash Flashing
1. Synthesize `src_gowin/tt_gowin_top_m3.v` with the encrypted `Gowin_EMPU_Top` IP generated in **Gowin EDA** to produce `bitstream.fs`.
2. Flash both the FPGA bitstream and the Cortex-M3 UserFlash firmware:

```bash
openFPGALoader -b tangnano4k -f bitstream.fs --mcufw testbench.bin
```

3. Connect a serial terminal (e.g., `picocom` or `screen`) at **115200 baud**, press Reset (`S2`, Pin 15), and observe the CLI banner.

---

## 7. Troubleshooting

- **No Serial Output**: Verify `UART0` is mapped to Pins **44 (`uart_rx`)** and **46 (`uart_tx`)** (Bank 1, 3.3 V) and the baud divider is `234` for the 27 MHz crystal.
- **Wrong Result**: Ensure `GPIO0_DATAOUT` (not `GPIO0_DATA`) is used for read-modify-write control updates so `BIT_RST` is preserved.
- **Gowin Open-Source Bitstream**: Project Apicula cannot configure the hard `EMCU` tile; use `src_gowin/tt_gowin_uart_top.v` (`tangnano4k_UART.fs`) for a pure-fabric open-source bitstream.
