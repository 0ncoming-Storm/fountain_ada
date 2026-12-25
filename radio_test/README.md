# Radio Test

Unified Feather RP2040 firmware that detects its hardware role at boot
and exercises the OLED, RTC, and RFM69HCW radio together.

## Roles

- **Receiver (`0x01`)**: an SH1107 OLED FeatherWing answers at I2C `0x3C`.
  The firmware draws the received RTC date/time and radio status on the
  OLED, handles buttons A (reset), B (flip), and C (blank/wake), and logs
  received packets over USB serial.
- **Transmitter (`0x02`)**: no OLED is found, so the firmware uses the
  DS3231 RTC and sends `YYYY-MM-DD HH:MM:SS` (or `RTC_ERR`) once per second.

## Pins

- I2C1: SDA = GPIO2, SCL = GPIO3 (400 kHz)
- SPI1: SCK = GPIO14, MOSI = GPIO15, MISO = GPIO8
- Radio: CS = GPIO16, RST = GPIO17, DIO0 = GPIO21
- OLED buttons: A = GPIO9, B = GPIO6, C = GPIO5 (active low)
- LED: GPIO13

## Build

```sh
cd radio_test
alr update
alr build
```

The output is `bin/radio_test.elf`, linked at `0x10001000` so it works with
the permanent bootloader at sector 0.

## Monitor

```sh
tio /dev/ttyACM0
```

Receiver log lines look like:

```text
[RX] 2026-12-24 16:21:00 | RSSI=-62dBm
```

Transmitter log lines look like:

```text
[TX] 2026-12-24 16:21:00 -> OK
```
