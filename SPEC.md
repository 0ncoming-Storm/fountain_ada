# Fountain Ada — System Specification

Version 2.0 — 2026-12-25. Replaces the original implementation specification.
This document matches the code as it exists; sections marked PLANNED describe
agreed but unbuilt work.

## 1. Purpose

Distributed yard and fountain control network in Ada 2012/2022 on RP2040.
Replaces an earlier C++/Arduino (`WindRadio`) prototype that suffered three
driver failure modes on RP2040: unbounded polling loops and PLL wedges,
dropped packets from ISR-heavy SPI handling, and unmaintainable HAL coupling.

Design rules inherited from that experience:

- Every polling loop is bounded (wall-clock deadline AND provable iteration
  cap). Nothing can hang.
- Hardware access goes through abstract bus interfaces; core crates have
  zero HAL/RTOS dependencies and run on the host.
- Everything provable is proved with SPARK/GNATprove; the trusted computing
  base is documented, not assumed.

## 2. Hardware platform

- Controller: Adafruit Feather RP2040.
- Display: Adafruit 128x64 SH1107 OLED FeatherWing, I2C address 0x3C.
- Clock: Adafruit DS3231 RTC FeatherWing, I2C address 0x68.
  NOTE: OLED and RTC share I2C1 (GPIO2 = SDA, GPIO3 = SCL). Any concurrent
  access (RTOS tasks) must be serialized with a mutex.
- Radio: RFM69HCW (SX1231H, 915 MHz) on SPI1 (SCK = GPIO14, MOSI = GPIO15,
  MISO = GPIO8) plus CS, RST, DIO0 GPIOs.
- Sensors: anemometer on ADC (wind speed).
- Actuation: Power Relay FeatherWing switching a 120 VAC contactor for the
  pond sump pump; RC snubber / MOV across the contactor coil for inductive
  EMI suppression.

## 3. Crate map and current status

| Crate | Purpose | SPARK | Proof checks | Unproved |
|---|---|---|---|---|
| `sh1107` | SH1107 codec + display driver (`I2C_Writer` interface) | On | 125 | 0 |
| `gfx_1bit` | Generic 1-bit graphics (font, lines, rects) | On | 51 | 0 |
| `ds3231` | DS3231 codec + driver (`I2C_Bus` interface) | On | 126 | 0 |
| `sx1231` | SX1231H/RFM69HCW codec + driver (`Radio_Bus` interface) | On | 292 | 0 |
| `sx1231_rp2040`, `ds3231_rp2040`, `sh1107_rp2040` | RP2040 HAL/register adapters | Off (TCB) | — | — |
| `sx1231_net` | Link layer: send-with-ack + polled cycle | PLANNED (SPARK On target) | — | — |
| `fountain_core` | Control logic, UI state machine | PLANNED (SPARK On target) | — | — |

Proof status details and methodology: `PROOF_STATUS.md`. All four core
crates proved at GNATprove level 2, `--checks-as-errors=on`. No
`pragma Suppress`, no `pragma Assume`. Self-tests run on the host with
fault-injecting fake buses and must pass for every change.

## 4. Driver layer — realized contracts

- `SH1107_Driver`: 16x64 shadow buffer (native 64x128 panel in landscape),
  dirty-page tracking, software `Set_Flip`, `Set_Blank` keeps RAM. Fully
  contracted including ghost-verified mirror operation.
- `DS3231`: exact BCD encode/decode contracts; `Valid` is characterized
  exactly (BCD ranges, 12-hour rejection, weekday 1..7, calendar validity
  incl. `Days_In_Month` for 2000..2099). `Init` converts 12-hour mode to
  24-hour and reports the oscillator-stop flag.
- `SX1231`: 50 kbps GFSK variable-length packets, node/broadcast address
  filtering, LBT before every TX, +20 dBm PA handling with unconditional
  cleanup. Error contract:
  - `Status` always reports the root-cause error; cleanup/recovery faults
    never mask it.
  - `Current_Mode = Unknown` after any bus failure that leaves the chip
    mode unknowable; caller must re-run `Initialize`.
  - Corrupt FIFO length/frame recovers via Standby -> RX (the chip only
    clears FIFO + PayloadReady on a real mode transition).
  - A dead SPI bus during `Receive` is reported as `Err_SPI_Fault`, not
    collapsed into "no packet".
  - Every wait loop has a wall-clock deadline and a provable iteration cap.

Trusted computing base: the `*_rp2040` adapters, the `ui_sim` virtual panel,
self-test fake buses, and the `Global => null` bus contracts are assumed,
not verified against silicon.

## 5. Link layer — `sx1231_net` (PLANNED, next crate)

Publishable, hardware-agnostic, non-blocking (polled `Tick (Now_Ms)` state
machine — no internal delays; works bare-metal and under an RTOS).

Layer 1 — generic acknowledged transfer (reusable, no fountain knowledge):
- `Send_With_Ack`: stop-and-wait ARQ over the `sx1231` driver. Per-attempt
  LBT (from the driver), ACK window ~30 ms, bounded retry count (default
  2 retries), explicit result: `Delivered | No_Ack | Channel_Busy | …`.
- 16-bit sequence numbers, mod-65536 arithmetic, duplicate suppression at
  the receiver with a bounded dedupe window.
- Broadcast is never ACKed.
- All loops and retries bounded; SPARK_Mode On, target zero unproved.

Layer 2 — polied cycle (fountain discipline, built on layer 1):
- Single master. Slaves transmit only when polled — collisions within the
  network are impossible by construction. LBT stays enabled regardless:
  foreign ISM devices (902-928 MHz) do not follow our schedule.
- Cycle: poll each node (wind, clock) in order; reply carries data and
  acknowledges the poll; unanswered poll gets one immediate retry, then the
  node is marked missed and the cycle moves on. Loss costs one cycle of
  staleness, never correctness — every cycle re-reads fresh state.
- After the polling round: command phase. Commands use acknowledged
  transfer, carry a validity window, and expire rather than execute late.
- Master-silence fail-safe: if a node has not been polled within N seconds
  it enters its defined safe state (exact policy per node in `fountain_core`,
  section 7). RP2040 hardware watchdog armed on the master.
- Worst-case cycle time is computed and documented from: node count x
  (exchange + reply timeout + retry slot). The budget is a design artifact,
  not a hope.

## 6. Applications (existing)

- `hello_usb`, `ui_sim`, `app_ui`: OLED showcase, shared UI code, host
  simulator with virtual panel and I2C fault injection.
- `rtc_test`: DS3231 bring-up and sync tool.
- `radio_tx` / `radio_rx`: link stress test. TX sends a sequenced beacon at
  4 Hz (`S=<seq>,T=<uptime_s>`); RX tracks rx/lost/dup counts with mod-65536
  gap logic and emits a machine-parseable serial contract:
  - `STAT,<uptime_ms>,<rx>,<lost>,<dup>,<last_seq>,<rssi_min>,<rssi_avg10>,<rssi_max>` every 5 s
  - `LOSS,<uptime_ms>,<expected>,<recv>,<gap>` on sequence gaps
  - `RESYNC,<uptime_ms>,<last_seq>,<recv>` on TX reboot/jump
  Host-side datalogger `radio_log.py` timestamps output to CSVs and computes
  delivery ratio and RSSI statistics.

## 7. Control logic — `fountain_core` (PLANNED)

- Wind hysteresis, two tiers: pump protection engages at 15 km/h sustained,
  hard cutoff at 30 km/h; release thresholds below engagement (exact values
  TBD from anemometer characterization).
- Timekeeping: permanent Alberta Time (UTC-6, no DST). On boot, check
  DS3231 OSF; if set, raise `RTC_Fault` and force `Daytime_OK := False`
  until time is set.
- Latching relay: boot sequence forces the relay through a defined reset
  pulse so the contactor state is known, never assumed.
- Fail-safe policy (must be explicit and tested): relay node behavior on
  master silence, on stale wind data, and on RTC fault — default is the
  safe state (pump off) unless a documented reason dictates otherwise.

## 8. Concurrency — production firmware (PLANNED)

Target: Ravenscar-profile Ada tasking, provable with SPARK.

- One protocol task owns the radio and the `sx1231_net` state machine.
- Radio drain at priority above rendering; the SX1231 FIFO holds a single
  packet, so the radio must be serviced promptly regardless of display work.
- OLED rendering in its own task, fed by a mailbox/queue; display lag has
  no protocol consequence.
- I2C1 mutex serializing OLED (0x3C) and RTC (0x68) access — they share the
  bus.
- Ambition: the full firmware, including tasking, in the zero-unproved
  column.

## 9. Verification strategy

- Every provable package is `SPARK_Mode (On)`, GNATprove level 2,
  `--checks-as-errors=on`, zero unproved. Exceptions documented in
  `PROOF_STATUS.md`.
- Every driver/link-layer behavior has a host self-test with fault
  injection (fake buses with targeted failure points, mode-write history).
- Field verification is measurement, not impression: sequenced packets,
  delivery-ratio CSVs from multi-hour soaks, deliberate fault injection on
  the bench (TX power-cycles, antenna covering, logger restarts).

## 10. Field results log

- 2026-12, bench, nodes in separate rooms, -50 to -60 dBm RSSI:
  - 1 Hz beacon: no visible packet drops (post FIFO-recovery fix; the
    pre-fix driver dropped occasional packets — cause identified as corrupt
    frame leaving PayloadReady latched, fixed via Standby -> RX recovery).
  - 4 Hz beacon: ~3 lost per 1000 packets (0.3%). Under diagnosis. Open
    question: LBT deferrals (`Err_Channel_Busy` on TX) vs RX FIFO overrun
    (`FifoOverrun` flag) vs genuine RF loss. Counters to be added to
    distinguish.

## 11. Milestones

Done:
1. SH1107 stack: proved codec+driver, RP2040 adapter, simulator. DONE.
2. DS3231 and SX1231 drivers: SPARK On, zero unproved, fault-injected
   self-tests, root-cause error contracts. DONE.
3. Bench link established; sequenced stress tooling (STAT/LOSS/RESYNC +
   datalogger). DONE.

Next:
4. Loss diagnostics: `overrun_total` counter (IrqFlags2 bit 4) on RX,
   LBT-busy visibility on TX; re-measure. THEN
5. `sx1231_net`: generic send-with-ack engine + polled cycle, SPARK On,
   publish-ready Alire crate. THEN
6. `fountain_core`: wind hysteresis, RTC/daytime logic, relay fail-safes,
   UI state machine; SPARK On. THEN
7. Production firmware: Ravenscar tasking, I2C1 mutex, watchdog; prove the
   tasking layer. THEN
8. Field soak of the complete network; publish crates to Alire.

## 12. Open questions / decisions

- Root cause of the 0.3% bench loss (section 10) — pending counters.
- Master-silence safe state per node — decide and document before
  `fountain_core` implementation.
- Command validity-window lengths — derive from cycle time budget.
- Relay node fail-safe direction under freeze risk vs high wind — requires
  an explicit decision (pump off is electrically safe; frozen plumbing may
  not be).
