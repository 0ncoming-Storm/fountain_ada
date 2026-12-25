# Fountain Ada

Ada 2012/2022 implementation of a distributed yard and fountain control network.
The display stack targets the **Adafruit 128x64 SH1107 OLED FeatherWing** on a
**Feather RP2040** and includes a native desktop simulator (`ui_sim`).

## Display architecture

The stack is split into publish-ready Alire crates under `crates/` plus two
applications:

1. **`SH1107_Codec`** (`crates/sh1107`): geometry constants (128x64 landscape,
   native 16 pages x 64 columns), SH1107 command bytes, the 23-byte power-on
   init sequence, and pure page/column/bit functions.
2. **`SH1107_Driver`** (`crates/sh1107`): the 16x64 shadow buffer, dirty-page
   tracking, `Init`, `Set_Pixel`, `Pixel_On`, `Clear`, `Flush`, `Set_Flip`,
   `Set_Blank`, and accessors. It talks to hardware through the `I2C_Writer`
   interface. Both packages are SPARK-proved.
3. **I2C writer adapters**:
   - `RP2040_I2C_Writer` (`crates/sh1107_rp2040`): connects the driver to the
     Feather RP2040 I2C1 bus (GPIO2 = SDA, GPIO3 = SCL, address 0x3C) at
     100 kHz, 400 kHz, or 1 MHz.
   - `Virtual_Panel` (`ui_sim`): models SH1107 command handling, RAM, power
     state, and I2C failure injection on a Linux host.

`gfx_1bit` (`crates/gfx_1bit`) is a proved generic 1-bit drawing library (font,
lines, rectangles, strings). `app_ui` (`app_ui/`) is the shared showcase UI:
it owns the screen state, drawing, and button handling for both `hello_usb` and
`ui_sim`. It depends only on `gfx_1bit` and `sh1107`, so it runs unchanged on
host and on the RP2040.

The SH1107 coordinate mapping is:

- 16 pages x 64 columns (the panel is natively 64x128, rotated in landscape).
- `Page = X / 8`, `Column = 63 - Y`, `Bit = X mod 8`.
- Init uses `Cmd_DCDC = 0xAD` and `Cmd_DCDC_On = 0x8A`.
- `Set_Flip` mirrors the shadow buffer in software and marks all pages dirty;
  it does not send hardware remap commands.

## Project layout

- `crates/sh1107/`: SPARK-proved, hardware-agnostic SH1107 codec, driver, and
  publish-ready Alire crate.
- `crates/sh1107_rp2040/`: RP2040 HAL I2C adapter crate for the SH1107 driver.
- `crates/rp2040_i2c1_bus/`: shared RP2040 HAL I2C1 adapter crate for the
  SH1107 OLED and DS3231 RTC drivers (one bus configuration for both).
- `crates/gfx_1bit/`: generic 1-bit graphics crate, proof harness in
  `proofs/`, and publish-ready Alire metadata.
- `app_ui/`: shared OLED showcase UI (five screens, state, button logic);
  depends only on `gfx_1bit` and `sh1107` through path pins.
- `hello_usb/`: Feather RP2040 firmware with USB serial, button debounce, and
  the shared `app_ui` showcase; depends on the crates and `app_ui` through path
  pins.
- `ui_sim/`: Linux simulator, virtual panel, self test, and GTK viewer in
  `tools/`; runs the shared `app_ui` showcase through path pins.
- `crates/sx1231/`: SPARK-proved SX1231/RFM69HCW codec and driver crate.
- `crates/sx1231_rp2040/`: RP2040 HAL SPI adapter crate for the `sx1231` driver.
- `crates/sx1231_net/`: SPARK-proved hardware-agnostic acknowledged-transfer
  link layer for packet radios (`SX1231_Net`, `Frame_Codec`, `Dedupe`, and the
  `SX1231_Link` adapter) with a fault-injection self-test.
- `radio_tx/`: headless Feather RP2040 wall-wart beacon on `sx1231_net`
  (no USB stack, RTC, or I2C); sends 4 Hz sequenced `S=,T=` beacons.
- `radio_rx/`: Feather RP2040 logging hub on `sx1231_net` with the frozen
  `STAT`/`LOSS`/`RESYNC` serial contract and an OLED delivery dashboard.
- `SPEC.md`: system design.
- `OLED_DRIVER.md`: driver status, geometry, and hardware notes.

## Using the display crates in new projects

The three crates under `crates/` are independent Alire libraries. Point a new
project at them with relative path pins in its `alire.toml`:

```toml
[[depends-on]]
sh1107 = "~0.1.0"
gfx_1bit = "~0.1.0"

[[pins]]
sh1107 = { path = "../fountain_ada/crates/sh1107" }
gfx_1bit = { path = "../fountain_ada/crates/gfx_1bit" }
```

For Feather RP2040 firmware, add the RP2040 adapter crate and the `rp2040_hal`
branch pin:

```toml
[[depends-on]]
sh1107 = "~0.1.0"
sh1107_rp2040 = "~0.1.0"
gfx_1bit = "~0.1.0"

[[pins]]
sh1107 = { path = "../fountain_ada/crates/sh1107" }
sh1107_rp2040 = { path = "../fountain_ada/crates/sh1107_rp2040" }
gfx_1bit = { path = "../fountain_ada/crates/gfx_1bit" }
rp2040_hal = { url = "https://github.com/JeremyGrosser/rp2040_hal", branch = "3.x" }
```

Each crate README has API examples and porting notes:

- `crates/sh1107/README.md`: driver API and a "Porting to New Hardware" guide
  covering the `I2C_Writer` interface, I2C addressing, bus speeds, and panel
  geometry.
- `crates/sh1107_rp2040/README.md`: Feather RP2040 pinout, button GPIOs, and
  RP2040 HAL adapter usage.
- `crates/gfx_1bit/README.md`: `Gfx_1bit` usage, primitives, and reusable UI
  screen structure.

## Build and run the simulator

```sh
cd crates/sh1107 && alr build
cd ../gfx_1bit && alr build
cd ../../app_ui && alr build
cd ../ui_sim && alr build
./bin/ui_sim --selftest
python3 tools/viewer.py
```

The viewer shows the Ada framebuffer at 4x scale with square pixels. Buttons
`A`, `B`, `C` (or the `A`, `B`, `C` keys) send button presses to Ada. `Q` or
`Esc` quits. It needs Python 3 with PyGObject (GTK 4).

Simulator path:
`App_UI` -> `Gfx_1bit` -> `SH1107_Driver` shadow page buffer -> driver flush ->
fake I2C sink (`Virtual_Panel`) -> SH1107 panel model -> viewer.

Simulator buttons (same as hardware):

- `A`: cycle through the five showcase screens (lines and borders,
  rectangles and overdraw, typography, clipping stress, radio telemetry)
- `B`: toggle software mirror flip (marks all 16 pages dirty, then redraws)
- `C`: blank or wake the display
- `r`: refresh the frame without changing state

The self test checks codec math, init bytes, full and partial page flushes,
dirty pages, software flip, blank/wake, I2C failure and retry, and `gfx_1bit`
clipping. It prints `SELFTEST OK` on success.

### Framebuffer protocol

`./bin/ui_sim` reads command bytes on stdin: `a` (next screen), `b` (flip),
`c` (blank/wake), and `r` (refresh). For each accepted byte it writes 1024 raw
bytes on stdout: 8 pages x 128 columns, bit 0 is the top row of each page.
This 1,024-byte protocol is unchanged. EOF on stdin makes it exit.

## Build firmware for the Feather RP2040

```sh
cd crates/sh1107 && alr build
cd ../gfx_1bit && alr build
cd ../../app_ui && alr build
cd ../hello_usb && alr build
```

The output is `hello_usb/bin/hello_usb.elf`. Flash it to the Feather RP2040.
The firmware starts the I2C bus at 1 MHz and shows `1MHz` as the status tag.
On the board the OLED Wing buttons control the same showcase as the simulator:

- `A`: cycle through the five showcase screens
- `B`: toggle software mirror flip
- `C`: blank or wake the display

The SH1107 driver and `hello_usb` firmware are verified on the real Feather
RP2040 + SH1107 FeatherWing at up to 1 MHz I2C.

## Proofs

The `sh1107` (`SH1107_Codec` and `SH1107_Driver`) and `gfx_1bit` crates are
checked with GNATprove:

```sh
cd crates/sh1107 && gnatprove -P sh1107.gpr -j1
cd ../gfx_1bit/proofs && gnatprove -P proof.gpr -j1 --timeout=30
```

The `sh1107` project sets `--level=2 --timeout=30` in its `Prove` package and
proves 125 checks, including driver state invariants and the in-place flip
specification. The `gfx_1bit` proof covers the 128x64 instantiation and proves
51 checks for bounds and overflow safety. If `gnatprove` is not on `PATH`, use
`alr install gnatprove` or add `$HOME/.alire/bin` to `PATH`.

## Target-specific build directories

`gfx_1bit.gpr`, `sh1107.gpr`, `sh1107_rp2040.gpr`, and `app_ui.gpr` keep
object and library output separate per build profile and target
(`obj/<profile>/<target>`, `lib/<profile>/<target>`). This lets host `ui_sim`
builds and cross-compiled `hello_usb` builds coexist in the same workspace.

See `SPEC.md` for the system design and implementation roadmap.
