# RTC Test (Feather RP2040 DS3231 hardware test)

Ada firmware for an Adafruit Feather RP2040 with a DS3231 RTC FeatherWing.
It prints the clock once per second over USB serial and accepts single-character
commands to set the time, toggle the I2C bus speed, and re-run initialization.

## Hardware

- Adafruit Feather RP2040
- Adafruit DS3231 Precision RTC FeatherWing (I2C address `0x68`)
- I2C pins: SDA = GPIO2, SCL = GPIO3 (I2C1)
- Onboard LED: GPIO13

## Serial commands

- `s` or `S`: set the clock to `2026-12-24 16:21:00` and clear OSF
- `f` or `F`: toggle the I2C bus speed between 100 kHz and 400 kHz
- `i` or `I`: re-run `DS3231_Driver.Init` and print the OSF and I/O status
- `h`, `H`, or `?`: print the command legend

The LED on GPIO13 toggles once per second as a heartbeat.

## Build

The manifest uses local path pins for the RTC crates and `rp2040_app_boot`
under `../crates`, and pins `rp2040_hal` to the upstream `3.x` branch.

```sh
cd rtc_test
alr update
alr build
```

The firmware is written to `bin/rtc_test.elf`.

## Flash

Flash the permanent `bootloader` once into sector 0. After that, enter boot
mode by double-tapping the physical **Reset** button (within 400 ms), or by
holding the BOOTSEL button, then load the application ELF:

```sh
picotool load -v -x bin/rtc_test.elf
```

Because `rtc_test.elf` starts at `0x10001000`, flashing it preserves the
bootloader at `0x10000000`.

## Monitor

```sh
tio /dev/ttyACM0
```

The firmware prints one line per second, for example:

```text
2026-12-24 16:21:00 | OSF=FALSE | Rate=400kHz | Status=OK
```

## Files

- `src/rtc_test.adb`: main program, USB serial output, commands, and heartbeat.
- `rtc_test.gpr`: GNAT project file.
- `alire.toml`: Alire dependencies and local pins.
