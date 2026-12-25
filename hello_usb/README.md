# Hello USB (Feather RP2040 OLED demo)

Ada firmware for an Adafruit Feather RP2040 with a 128x64 SH1107 OLED FeatherWing.

It runs the shared `app_ui` OLED showcase with the three FeatherWing buttons to cycle screens, flip the display, and blank or wake it. The I2C bus starts at 1 MHz and the status tag shows `1MHz`. A USB serial device stays active for host access.

## Hardware

- Adafruit Feather RP2040
- Adafruit 128x64 OLED FeatherWing (SH1107, I2C address `0x3C`)
- I2C pins: SDA = GPIO2, SCL = GPIO3 (I2C1)
- Buttons: A = GPIO9, B = GPIO6, C = GPIO5 (active low, internal pull-ups)
- Onboard LED: GPIO13

## Controls

- **Button A**: cycle through the five showcase screens (lines and borders, rectangles and overdraw, typography, clipping stress, radio telemetry).
- **Button B**: mirror the display left-to-right.
- **Button C**: blank or wake the display.

The current status tag is shown in the top-right corner of the display, for example `1MHz`.

## Build

The project uses Alire and local path pins for the display crates under `../crates` in `alire.toml`:

- `sh1107` (`../crates/sh1107`): codec and display driver.
- `sh1107_rp2040` (`../crates/sh1107_rp2040`): RP2040 I2C1 adapter.
- `gfx_1bit` (`../crates/gfx_1bit`): 1-bit graphics primitives.
- `app_ui` (`../app_ui`): shared showcase screens, state, and button handling.

The manifest also pins `rp2040_hal` to the upstream `3.x` branch and uses
`crates/rp2040_app_boot` so the application links at `0x10001000`.

```sh
cd ../crates/sh1107 && alr build
cd ../gfx_1bit && alr build
cd ../../app_ui && alr build
cd ../hello_usb && alr build
```

## Flash

Flash the permanent `bootloader` once into sector 0. After that, enter boot
mode by double-tapping the physical **Reset** button (within 400 ms), or by
holding the BOOTSEL button, then load the application ELF:

```sh
picotool load -v -x bin/hello_usb.elf
```

Because `hello_usb.elf` starts at `0x10001000`, flashing it preserves the
bootloader at `0x10000000`. No serial log output is sent by the application.

## Files

- `src/hello_usb.adb`: main program, I2C setup, button polling, and display flush.
- `hello_usb.gpr`: GNAT project file.
- `alire.toml`: Alire dependencies and local pins.
- `../app_ui`: shared showcase UI (five screens, state, button logic).
- `../crates/sh1107`: SH1107 driver library (codec, driver, init sequence, shadow buffer).
- `../crates/sh1107_rp2040`: RP2040 I2C1 adapter (`RP2040_I2C_Writer`) for the SH1107 driver.
- `../crates/gfx_1bit`: 1-bit graphics library (lines, rectangles, text).

## Display notes

The FeatherWing SH1107 panel is natively 64x128, so landscape data is stored as 16 pages of 64 columns:

- page = `X / 8`
- column = `63 - Y`
- bit = `X mod 8`

The flip is done in software by mirroring the shadow buffer left-to-right; the caller must flush after it. The panel needs the `0xD3 0x60` display offset in its init sequence. Hardware flip commands did not work with that offset.
