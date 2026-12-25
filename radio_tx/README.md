# Radio TX (Feather RP2040 headless net beacon)

Ada firmware for an Adafruit Feather RP2040 with an RFM69HCW / SX1231H
transceiver. It is a **headless wall-wart node**: it runs from any 5 V USB
supply with no host, enumerates no USB device, and has no serial console or
settle loop. There is no fatal boot path: a failed radio start or a radio
fault is retried forever from the main loop.

The node sends one acknowledged beacon every 250 ms through the proved
`sx1231_net` link layer.

## Hardware

- Adafruit Feather RP2040
- RFM69HCW / SX1231H 915 MHz transceiver on SPI1:
  SCK = GPIO14, MOSI = GPIO15, MISO = GPIO8, CS = GPIO16, RST = GPIO17,
  DIO0 = GPIO21
- Onboard LED: GPIO13
- No OLED, RTC, or USB serial connection is used

## Wall-wart operation

Power the board from any 5 V USB power supply. Nothing else is needed: there
is no USB device stack, no host enumeration, and no boot wait for a serial
port. After power-up the firmware configures the radio bus, attaches the
`sx1231_net` adapter, initializes the radio, and starts the 2 ms service loop.

## LED semantics

- **Normal heartbeat**: the LED toggles once for every `Submitted` beacon
  (about 4 toggles per second, matching the 250 ms beacon period).
- **Boot failure or radio-fault recovery**: the LED fast-blinks (toggle every
  100 ms) while the firmware retries radio initialization once per second.
- After recovery succeeds, normal beaconing and the 4 Hz heartbeat resume.

## Payload and addresses

- Destination: node `16#01#` (the logging hub / `radio_rx`).
- Local node address: `16#02#`; broadcast address `16#FF#`.
- Net configuration: `Ack_Window_Ms = 30`, `Max_Attempts = 3`,
  `Retry_Gap_Ms = 5`.
- Payload format: `S=<seq>,T=<uptime_s>` where `<seq>` starts at 1 and wraps
  modulo 65536, and `<uptime_s>` is whole seconds since boot.
- The sequence increments only when `Start_Send` returns `Submitted`. An
  `Err_Busy` submission increments a skipped counter and does not consume a
  sequence number.

## Retry and recovery behavior

- The link layer retries each beacon until ACKed or until `Max_Attempts`.
  Completion counters (`Delivered`, `No_Ack`, `Channel_Busy`, `Err_Radio`,
  and `Skipped`) are kept as 64-bit values in RAM.
- On a radio fault (`Send_Result = Err_Radio`), the firmware clears the local
  in-flight flag, re-runs `Adapter.Initialize` with the same radio
  configuration, calls `Net.Reinitialize`, clears the fault state, and
  resumes beaconing. If initialization fails, it keeps fast-blinking and
  retries every 1 s. The node never needs a replug.

## Build

The project uses Alire and local path pins for the radio crates under
`../crates` in `alire.toml`:

- `sx1231` (`../crates/sx1231`): proved codec and radio driver.
- `sx1231_rp2040` (`../crates/sx1231_rp2040`): RP2040 SPI1 adapter.
- `sx1231_net` (`../crates/sx1231_net`): proved link layer and adapter.

The manifest also pins `rp2040_hal` to the upstream `3.x` branch and uses
`crates/rp2040_app_boot` so the application links at `0x10001000`.

```sh
cd crates/sx1231 && alr build
cd ../sx1231_net && alr build
cd ../sx1231_rp2040 && alr build
cd ../../radio_tx && alr build
```

## Flash

Flash the permanent `bootloader` once into sector 0. After that, enter boot
mode by double-tapping the physical **Reset** button (within 400 ms), or by
holding the BOOTSEL button, then load the application ELF:

```sh
picotool load -v -x bin/radio_tx.elf
```

Because `radio_tx.elf` starts at `0x10001000`, flashing it preserves the
bootloader at `0x10000000`.

## Files

- `src/radio_tx.adb`: main program, boot, 2 ms service loop, beacon payload,
  LED heartbeat, and fault recovery.
- `radio_tx.gpr`: GNAT project file.
- `alire.toml`: Alire dependencies and local pins.
