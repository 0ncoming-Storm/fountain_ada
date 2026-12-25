# Radio RX (Feather RP2040 logging hub)

Ada firmware for an Adafruit Feather RP2040 with an RFM69HCW / SX1231H
transceiver and a 128x64 SH1107 OLED FeatherWing. It receives exactly-once
beacons from `radio_tx` through the proved `sx1231_net` link layer, logs
statistics over USB serial, and shows a live delivery dashboard on the OLED.

## Hardware

- Adafruit Feather RP2040
- RFM69HCW / SX1231H 915 MHz transceiver on SPI1:
  SCK = GPIO14, MOSI = GPIO15, MISO = GPIO8, CS = GPIO16, RST = GPIO17,
  DIO0 = GPIO21
- Adafruit 128x64 SH1107 OLED FeatherWing on I2C1:
  SDA = GPIO2, SCL = GPIO3, bus speed 400 kHz
- Buttons: A = GPIO9, B = GPIO6, C = GPIO5 (active low, internal pull-ups)
- Onboard LED: GPIO13

## Network configuration

- Local node and net address: `16#01#`
- Broadcast address: `16#FF#`
- Net defaults: `Ack_Window_Ms = 30`, `Max_Attempts = 3`, `Retry_Gap_Ms = 5`
- Radio: 915 MHz, 13 dBm, HCW, LBT -85 dBm / 50 ms, AES off

The USB serial interface stays enabled because this node is the logger hub.
The firmware keeps the one-second USB settle sequence before enabling serial
writes. If radio initialization fails, the display shows `ERR`, serial shows
`Status=ERR`, and the main loop retries `Adapter.Initialize` and
`Net.Reinitialize` every 1 s. A runtime radio fault takes the same retry path;
there is no dead-end loop.

## Serial contract (frozen)

The `STAT` line is byte-for-byte unchanged:

```
STAT,<uptime_ms>,<rx>,<lost>,<dup>,<last_seq>,<rssi_min>,<rssi_avg10>,<rssi_max>
```

Under `sx1231_net` the meanings are:

- `rx`: payloads delivered exactly-once by the net.
- `lost`: application sequence gaps among delivered payloads. These are
  sends that exhausted their net retries.
- `dup`: duplicate `S=` values among delivered payloads. This is expected to
  be 0 because the net deduplicates before delivery.
- `last_seq`: last delivered application sequence number.
- `rssi_min`, `rssi_avg10`, `rssi_max`: RSSI statistics in dBm, with the
  average multiplied by 10.

`LOSS` and `RESYNC` events keep their existing format:

```
LOSS,<uptime_ms>,<expected>,<recv>,<gap>
RESYNC,<uptime_ms>,<last_seq>,<recv>
```

Net `Duplicate_Dropped` events (ACK losses healed by retransmit) are counted
in `NETDUP` on the OLED and are not added to `STAT`.

## Display layout and buttons

The 128x64 landscape dashboard is redrawn at most every 250 ms and on a 1 s
heartbeat for `NO LINK` aging. Radio service and queue drain always run
before display work in each main-loop iteration.

- **Header strip**: inverted bar with `RX HUB 01` left and status right:
  `OK`, `ERR` (radio not ready), or `NO LINK` (no frame fetched for more than
  3 s).
- **Big delivery readout**: `Fill_Rect` 3x5 digit font scaled x3, showing
  delivery percent with one decimal (for example `99.7%`) from integer
  per-myriad arithmetic on `Rx_Total` and `Lost_Total`. Shows `--.-%` until
  10 frames have been received.
- **Counters**: `RX`, `LOST`, `DUP`, `NETDUP`, plus
  `SEQ <last_seq> TX T+<tx_uptime>s`.
- **Payload snippet**: the last received payload text (up to 19 characters).
- **RSSI section**: compact last/min/avg/max text, plus a 32-sample bar
  history strip. Samples are clipped to -100 .. -30 dBm and the -127 sentinel
  draws no bar.
- **Footer**: `A:RST B:FLIP C:BLK`.

Buttons:

- **A**: reset statistics, counters, payload snippet, and RSSI history ring.
- **B**: toggle the software display flip. Orientation stays stable across
  redraws by unflipping before drawing and reflipping after.
- **C**: blank or wake the display.

The OLED-not-ready retry pattern is preserved: `Init` and refresh are retried
every 500 ms while the display is not ready.

## RSSI source

Each received frame's RSSI is captured by the `sx1231_net` adapter with the
frame (`Rssi_dBm` from `SX1231_Driver.Last_RSSI_dBm`), stored in the receive
ring slot, and returned by `Get_Received`. The `-127` value means none or
unknown and matches the driver's `Last_RSSI` initial value.

## Logger usage

The existing logger script works unchanged with the frozen serial contract:

```sh
cd radio_rx
tio /dev/ttyACM0 | python3 radio_log.py
# or
cat /dev/ttyACM0 | python3 radio_log.py
```

`radio_log.py` appends timestamped lines to `radio_raw.log`, converts `STAT`
lines to `radio_stats.csv`, and writes `LOSS`/`RESYNC` lines to
`radio_events.csv`. Press Ctrl-C for a summary.

## Build

The project uses Alire and local path pins for the display and radio crates
under `../crates` in `alire.toml`:

- `gfx_1bit` (`../crates/gfx_1bit`): proved 1-bit drawing library.
- `sh1107` (`../crates/sh1107`): proved SH1107 codec and driver.
- `rp2040_i2c1_bus` (`../crates/rp2040_i2c1_bus`): shared I2C1 adapter.
- `sx1231` (`../crates/sx1231`): proved codec and radio driver.
- `sx1231_rp2040` (`../crates/sx1231_rp2040`): RP2040 SPI1 adapter.
- `sx1231_net` (`../crates/sx1231_net`): proved link layer and adapter.

The manifest also pins `rp2040_hal` to the upstream `3.x` branch and uses
`crates/rp2040_app_boot` so the application links at `0x10001000`.

```sh
cd crates/sh1107 && alr build
cd ../gfx_1bit && alr build
cd ../rp2040_i2c1_bus && alr build
cd ../sx1231 && alr build
cd ../sx1231_net && alr build
cd ../sx1231_rp2040 && alr build
cd ../../radio_rx && alr build
```

## Flash

Flash the permanent `bootloader` once into sector 0. After that, enter boot
mode by double-tapping the physical **Reset** button (within 400 ms), or by
holding the BOOTSEL button, then load the application ELF:

```sh
picotool load -v -x bin/radio_rx.elf
```

Because `radio_rx.elf` starts at `0x10001000`, flashing it preserves the
bootloader at `0x10000000`.

## Files

- `src/radio_rx.adb`: main program, USB settle, net receive loop, statistics,
  dashboard renderer, and button handling.
- `radio_log.py`: serial logger for the frozen STAT/LOSS/RESYNC contract.
- `radio_rx.gpr`: GNAT project file.
- `alire.toml`: Alire dependencies and local pins.
