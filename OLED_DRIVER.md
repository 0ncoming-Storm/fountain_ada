# SH1107 OLED Driver

Status of the SH1107 128x64 OLED FeatherWing display stack. The driver and
firmware were verified on a physical Feather RP2040 + SH1107 FeatherWing at
I2C speeds up to 1 MHz.

## Geometry and hardware model

The FeatherWing panel is natively 64x128 portrait, rotated into 128x64
landscape. The driver therefore stores data as **16 pages x 64 columns**:

- `Page  = X / 8`
- `Column = 63 - Y`
- `Bit   = X mod 8`

Command bytes include:

- `Cmd_DCDC = 0xAD`, `Cmd_DCDC_On = 0x8A`
- `Cmd_Display_Off = 0xAE`, `Cmd_Display_On = 0xAF`
- Page address `0xB0 + Page`, column low/high nibbles
- 23-byte power-on init sequence (`Init_Sequence`)

`Flush` sends only dirty pages. Each page gets one 4-byte command packet
(control byte plus page and column address) followed by a 65-byte data packet
(control byte plus 64 column bytes).

`Set_Flip` mirrors the 16x64 shadow buffer in software in place, reverses each
byte's bits, and marks all 16 pages dirty. It sends no hardware remap commands.
It is a horizontal mirror (`X -> 127 - X`, `Y` unchanged).

`Set_Blank` sends display-off commands when blanking, and the DC-DC/display-on
sequence (`0xAD`, `0x8A`, `0xAF`) when waking. The shadow buffer is preserved,
so waking restores the previous image.

## Three-layer architecture

1. **`SH1107_Codec`** (`crates/sh1107`, `SPARK_Mode => On`)
   - Geometry constants, command bytes, init sequence.
   - Pure functions for page address, column low/high nibbles, page/column/bit
     mapping.
   - Exact postconditions proved by GNATprove.

2. **`SH1107_Driver`** (`crates/sh1107`, `SPARK_Mode => On`)
   - Holds the 1024-byte shadow buffer (`16 x 64`) and dirty flags.
   - Talks to hardware through the limited `I2C_Writer` interface.
   - Operations: `Init`, `Set_Pixel`, `Pixel_On`, `Clear`, `Flush`, `Set_Flip`,
     `Set_Blank`.
   - Accessors: `Flipped`, `Blank`, `Initialized`, `Dirty_Count`, `Dirty`,
     `Shadow_Byte`.
   - Ghost `Reverse_Bits` specification proves in-place bit reversal in
     `Set_Flip`.
   - 125 proof checks, all proved.

3. **I2C writer adapters**
   - `RP2040_I2C_Writer` (`crates/sh1107_rp2040`): Feather RP2040 I2C1 adapter
     (GPIO2 SDA, GPIO3 SCL, 7-bit address 0x3C). Supports runtime baud rates of
     100 kHz, 400 kHz, and 1 MHz.
   - `Virtual_Panel` (`ui_sim`): Linux fake I2C sink that models SH1107 RAM,
     display/DC-DC state, command parsing, and byte-level failure injection.

`app_ui` owns the shared showcase state, button handling, and five drawing
screens for both `hello_usb` and `ui_sim`. It renders through `Gfx_1bit`
(`crates/gfx_1bit`) over the `SH1107_Driver` display buffer. `gfx_1bit`
provides the generic 1-bit drawing operations and font; its 128x64 proof
covers bounds and overflow safety (51 checks, all proved).

## Simulator (`ui_sim`)

`ui_sim` runs the real `Gfx_1bit` and `SH1107_Driver` code against
`Virtual_Panel`, then emits a 1024-byte frame (8 pages x 128 columns) to
`tools/viewer.py`. The pipe protocol is unchanged.

```sh
cd crates/sh1107 && alr build
cd ../gfx_1bit && alr build
cd ../../app_ui && alr build
cd ../ui_sim && alr build
./bin/ui_sim --selftest
python3 tools/viewer.py
```

Self test covers codec math, init sequence, full and partial flush byte counts,
dirty pages, software flip, blank/wake, I2C failure and retry, and graphics
clipping. Expected result: `SELFTEST OK`.

Viewer buttons: `A` next showcase screen, `B` software flip, `C` blank/wake,
`Q`/`Esc` quit.

## Firmware (`hello_usb`)

```sh
cd crates/sh1107 && alr build
cd ../gfx_1bit && alr build
cd ../../app_ui && alr build
cd ../hello_usb && alr build
```

Output: `hello_usb/bin/hello_usb.elf`. The firmware initializes the panel at
1 MHz I2C, draws the shared `app_ui` showcase with a `1MHz` status tag,
debounces the OLED Wing buttons, and retries initialization every second if
startup fails.

Button actions on hardware:

- `A`: cycle through the five showcase screens
- `B`: toggle software mirror flip
- `C`: blank or wake the display

## Proof commands

```sh
cd crates/sh1107 && gnatprove -P sh1107.gpr -j1
cd ../gfx_1bit/proofs && gnatprove -P proof.gpr -j1 --timeout=30
```

`sh1107.gpr` sets proof level 2 and a 30-second timeout in its `Prove` package.
Both proofs must finish with zero errors and zero unproved checks.

## Remaining work

- Optional contrast/brightness API.
- Application-level retry/backoff and I2C bus recovery.
- Idle timer and menu/dashboard UI on top of the shared screen layer.
- `node_hub` integration for the scheduler task on Core 1.
