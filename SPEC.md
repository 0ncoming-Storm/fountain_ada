# Fountain Ada — System Specification

Version 3.1 — 2026-12-25. Supersedes v3.0. This document matches the code
and repositories as they exist today: the driver publication sprint is
complete, the drivers live in standalone repositories, and the remaining
index work is maintainer-paced. Sections marked PLANNED describe agreed
but unbuilt work (spring thaw scope).

Where this document and a crate README disagree, the crate README and the
code are the truth; fix the SPEC.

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
- The generic send-with-ack link lives in its own crate (`sx1231_net`);
  fountain polling discipline is application-level, never built into the
  generic crate.

## 2. Hardware platform

- Controller: Adafruit Feather RP2040 with RFM69 (PID 5712) — per-node
  details, pin map and radio settings are in §2.1.
- Display driver note: the published crate is named `sh1107_driver`
  because the index name `sh1107` already belongs to an unrelated 128x128
  driver.
- Shared I2C1: OLED and RTC share I2C1 (GPIO2 = SDA, GPIO3 = SCL) behind
  the single `rp2040_i2c1_bus` adapter object. Any concurrent access (RTOS
  tasks) must be serialized with a mutex — the adapter object is the
  designated future synchronization point; the mutex itself is not yet
  implemented.
- Onboard NeoPixel data is GPIO4 (the CS pin is GPIO16, not the pixel).
  Deferred to the proper production project; no firmware uses it yet.

### 2.1 Production 5-Node Star Topology (PLANNED, spring)

All nodes run on Adafruit Feather RP2040 RFM69 (PID 5712, internal
SPI1: SCK=GPIO14, MOSI=GPIO15, MISO=GPIO8, CS=GPIO16, RST=GPIO17,
DIO0=GPIO21) linked at 0x10001000 via rp2040_app_boot.

* Node 0x01 — Indoor Display & Command Hub (node_hub)
  * Hardware: Feather RP2040 RFM69 + Adafruit 128x64 SH1107 OLED
    FeatherWing (I2C1: GPIO2 SDA, GPIO3 SCL, addr 0x3C; Buttons A/B/C
    on GPIO9/GPIO6/GPIO5).
  * Optional Console: Digi XBee S1 (2.4 GHz, transparent UART mode)
    on UART0 (GPIO0 TX -> XBee DIN, GPIO1 RX <- XBee DOUT, 3.3V/GND)
    for untethered STAT/LOSS/RESYNC logging and bounded ASCII
    commands (TIME SET, WIND THRESH, CMD_TEST_PUMP, STATUS) without
    using the 3-button OLED menu.
  * Runtime: Ravenscar/Jorvik SMP RTOS (embedded-rp2040) + hardware
    watchdog.
* Node 0x02 — Weather, Timekeeper & Pond Contactor (node_wind)
  * Hardware: Feather RP2040 RFM69 + Anemometer (ADC0: GPIO26) +
    DS3231 RTC FeatherWing (I2C1: GPIO2/GPIO3, addr 0x68) +
    Non-latching Power Relay FeatherWing (GPIO10) driving a Zettler
    XMC0-257-FBBC 25A/150A LRA 120 VAC definite-purpose contactor
    (with RC snubber / MOV across contactor coil A1/A2) for the pond
    sump pump.
  * Runtime: Bare-metal superloop (light-cortex-m0p) + WFI +
    hardware watchdog.
* Node 0x03 — Fiberglass Fountain (node_fountain_cap)
  * Hardware: Feather RP2040 RFM69 + External non-contact capacitive
    water sensor (~3 s debounce) + Power Relay FeatherWing switching
    a small 120 VAC aquarium fountain pump (with RC snubber / MOV).
  * Runtime: Bare-metal superloop (light-cortex-m0p) + WFI + hardware
    watchdog.
* Node 0x04 — Stone Basin Fountain (node_fountain_opt)
  * Hardware: Feather RP2040 RFM69 + Shaded/downward-mounted optical
    prism IR liquid level sensor (~3 s debounce, avoids stone-wall
    attenuation and galvanic scale) + Power Relay FeatherWing
    switching an aquarium fountain pump (with RC snubber / MOV).
  * Runtime: Bare-metal superloop (light-cortex-m0p) + WFI + hardware
    watchdog.
* Node 0x05 — Gate Exit Magnetic Probe Interlock (node_gate)
  * Hardware: Feather RP2040 RFM69 + Adafruit Latching Relay
    FeatherWing (COM + NO wired in series with EMX VMD202 magnetic
    exit probe trigger wire) + optional gate controller sense input.
  * Runtime: Bare-metal superloop (light-cortex-m0p) + WFI + hardware
    watchdog.

## 3. Repository map

### 3.1 Monorepo — `0ncoming-Storm/fountain_ada` (`master` @ `1b0cbcb`)

The monorepo now contains applications only. The `crates/` drivers were
extracted to standalone repositories; apps path-pin them at
`../../fountain_drivers/<crate>` (sibling checkouts under `~/Projects/`).

- `radio_tx/` — headless wall-wart beacon node (see §6).
- `radio_rx/` — OLED logging-hub receiver (see §6).
- `hello_usb/` — Feather RP2040 OLED showcase firmware (USB serial).
- `rtc_test/` — DS3231 bring-up / host-sync test firmware.
- `ui_sim/` — Linux host simulator: virtual SH1107 panel, fault
  injection, self-test, GTK viewer (`tools/viewer.py`).
- `app_ui/` — shared showcase UI crate (root-level; depends only on
  `gfx_1bit` and `sh1107_driver` via path pins; runs on host and RP2040).
- `bootloader/` — permanent 4 KB double-tap BOOTSEL bootloader source
  retained in the monorepo; the publication vehicle is the standalone
  `rp2040_feather_bootloader` repo (§3.2). Flash layout: bootloader at
  `0x10000000..0x10000FFF`, applications start at `0x10001000` and link
  via `rp2040_app_boot`'s `app_memmap.ld`.

Stale-docs cleanup, partially done 2026-12-25 (`3b5c5a9`): the obsolete
`OLED_DRIVER.md`, `PROOF_STATUS.md` and `SPARK_PROOF_PROMPT.md` were
deleted. Still outstanding: the root and per-app READMEs still describe
the pre-extraction `crates/` layout and the deleted single-device I2C
adapters, and some app `alire.toml` files still carry
`maintainers-logins = ["ls"]` and empty `website`.

### 3.2 Standalone driver repositories — `~/Projects/fountain_drivers/`

Nine public repositories under `0ncoming-Storm`, default branch `master`,
each tagged `v0.1.0` with tag == HEAD (verified 2026-12-25, after the
README cross-link pass). Cross-links between companion crates are in each
README ("Related crates").

| Repo | HEAD (short) | Role | SPARK checks |
|---|---|---|---|
| `gfx_1bit` | `af96c51` | Generic 1-bit drawing primitives | 51 / 0 |
| `sh1107_driver` | `71985c4` | SH1107 codec + display driver (`I2C_Writer`) | 125 / 0 |
| `ds3231` | `368dba1` | DS3231 codec + RTC driver (`I2C_Bus`) | 126 / 0 |
| `sx1231` | `fed72a0` | SX1231H/RFM69HCW codec + driver (`Radio_Bus`) | 300 / 0 |
| `sx1231_net` | `3aab800` | Acknowledged-transfer link layer | see §5 |
| `sx1231_rp2040` | `46448ee` | RP2040 HAL SPI1 adapter for `sx1231` (TCB) | Off (adapter) |
| `rp2040_i2c1_bus` | `3fa86f2` | Shared RP2040 I2C1 adapter for OLED + RTC (TCB) | Off (adapter) |
| `rp2040_app_boot` | `aa01c6c` | Abstract linker-switch crate; apps at `0x10001000` | — (no Ada) |
| `rp2040_feather_bootloader` | `dc69da0` | Standalone 4 KB Feather bootloader | logic proved |

Deleted and verified gone (GitHub 404): the single-device adapters
`sh1107_rp2040` and `ds3231_rp2040`. `rp2040_i2c1_bus` is the sole RP2040
I2C adapter — one bus object, one `Configure_Bus`, serving both the OLED
and the RTC.

### 3.3 Alire index status

None of the nine crates is indexed yet. Index PR
[`#2556` `gfx_1bit 0.1.0`](https://github.com/alire-project/alire-index/pull/2556)
is OPEN, marked ready, and awaiting the first maintainer workflow
approval / manual review (first releases always get manual review per
AEP-6; this is a gate, not a code failure). Merging is maintainer-paced;
there is no self-service bypass.

Queue when the slot frees (one PR at a time): reopen `#2557` (`ds3231`,
fork branch already synced to `368dba1`), then `sx1231`,
`rp2040_app_boot`, `rp2040_feather_bootloader`, `sh1107_driver`, and
`sx1231_net` last. `sx1231_rp2040` and `rp2040_i2c1_bus` are gated on
`rp2040_hal` 3.x reaching the index (latest indexed is still 2.7.1) plus
their dependencies. A crate enters the index automatically when its PR
merges; *subsequent* PRs do not auto-open — generate each fork branch
manifest explicitly. Second releases of an already-indexed crate can
auto-merge if eligibility holds (maintainer author, no change to
`maintainers-logins`/`provides`/origin/etc., builds green, 1 h cooling).

If a maintainer requests changes on a queued crate: commit in the crate
repo → move tag `v0.1.0` → regenerate/force-update the fork manifest →
the PR updates.

## 4. Driver layer — realized contracts

- **`sh1107_driver`** (125 checks): 16 pages × 64 columns shadow buffer
  for the native 64×128 FeatherWing panel rotated into 128×64 landscape
  (`Page = X/8`, `Column = 63−Y`, `Bit = X mod 8`), dirty-page tracking,
  software `Set_Flip` mirroring, `Set_Blank` keeping RAM contents. The
  geometry is constant-parameterized, but the init sequence and transposed
  mapping are FeatherWing-specific: a different rotated-landscape SH1107
  panel needs init edits + reprove; native portrait panels and the
  (different-controller) SH1106 are not drop-in.
- **`gfx_1bit`** (51 checks): generic `Width`/`Height`/`Set_Pixel`
  drawing primitives (5×7 font, lines, rects, strings), all clipping.
  The 128×64 instantiation is what the proof harness covers. Known
  cosmetic defect: the big-digit font masks are mirrored (dismissed —
  works, it's a test UI; one-line `Cell_On` fix exists if wanted).
- **`ds3231`** (126 checks): exact BCD/calendar contracts (leap years
  2000..2099, 12-hour-mode rejection on decode, conversion on `Init`),
  oscillator-stop (OSF) detection; `Set_Time` clears OSF while preserving
  alarm flags. Status-code errors (`Ok`/`Err_IO`/`Err_Bad_Data`), no
  exceptions. Deliberately different from HAL `RTC_Device` drivers
  (e.g. JeremyGrosser's): this is a proved, HAL-independent core behind
  its own `I2C_Bus` interface.
- **`sx1231`** (300 checks: codec 91 + driver 209): 915 MHz-default
  (~50 kbit/s) GFSK variable-length packet mode, FIFO frame
  `[Length | Dest_Addr | Payload]` (plain payload ≤ 62 B; ≤ 48 B with
  AES enabled), node/broadcast address filtering, listen-before-talk
  before every TX, +20 dBm PA boost handling with unconditional cleanup.
  Radio configuration is intentionally fixed apart from
  frequency/power/address/LBT/AES fields (see the crate README scope
  section); `RegRssiThresh`/`RegLna` gain are deliberately left at chip
  defaults. Preamble is 8 bytes (author's manual bench setting; roughly
  halved the dropped-packet rate vs 4 bytes in author's testing —
  setup-dependent, do not reduce without re-measuring). Error contract:
  - `Status` always reports the root-cause error; cleanup/recovery
    faults never mask it.
  - `Current_Mode = Unknown` after any bus failure that leaves the chip
    mode unknowable; caller must re-run `Initialize`.
  - Corrupt FIFO recovers via Standby → RX (datasheet Table 19: only a
    real transition clears FIFO + PayloadReady; RX→Standby and
    Standby→Tx do not).
  - Every TX first writes the FifoOverrun clear bit (`0x10` to
    `RegIrqFlags2`) after entering Standby, so an unread RX packet cannot
    corrupt the outgoing frame (Table 19 again).
  - No packet ready returns `Err_No_Packet`; a dead bus during the
    readiness check returns `Err_SPI_Fault` — never conflated.
  - All waits are polled (DIO0/IRQ) with a wall-clock deadline AND a
    proved iteration cap. There are no interrupt callbacks, by design.
- **Adapters** (`rp2040_i2c1_bus`, `sx1231_rp2040`): `SPARK_Mode (Off)`,
  trusted computing base. `sx1231_rp2040` also provides
  `Boot_Session_Id`: 32 samples of RP2040 ROSC `RANDOMBIT` bit 0,
  XOR-folded into a byte (uniqueness only, not security; back-to-back
  samples may correlate — see §12).

Pending review fixes (post-thaw backlog, not yet applied): SH1107
misleading constant renames, Init flush-before-display-on ordering,
merging the duplicate bit-reversal helpers, removing the unused
`Port`/`Status` from `SH1107.Set_Flip`, documenting DS3231 `Set_Time`
partial completion, and stuck-I2C-bus recovery.

## 5. Link layer — `sx1231_net` (BUILT)

Hardware-agnostic, SPARK-proved, non-blocking acknowledged-transfer
engine over any radio implementing the abstract `Link_Radio` interface.
Polled `Service` — no internal delays, no tasking, no interrupts.

Wire format (carried in the radio payload):

| Offset | Field | Meaning |
|---|---|---|
| 1 | `Ctrl` | bit 7: 0 = DATA, 1 = ACK; bits 6..0 must be zero |
| 2 | `Src` | sender node address |
| 3 | `Session` | sender boot-session id (per-boot unique) |
| 4 | `Seq` | sequence, modulo 256 |
| 5.. | Payload | DATA only, ≤ 58 bytes |

- `Header_Size = 4`, `Max_Frame_Size = 62`, `Max_Net_Payload = 58`,
  `Max_Rx_Buffered = 4`. `Net_Config` has **no default** `Session_Id`
  (a default would silently reintroduce the reboot bug); defaults are
  `Ack_Window_Ms = 30`, `Max_Attempts = 3`, `Retry_Gap_Ms = 5`.
- Stop-and-wait: at most one outstanding acknowledged send. ACK matches
  on Dest/Src/Seq only (ACK session ignored on receipt). Results:
  `Delivered | No_Ack | Channel_Busy | Err_Radio`.
- Dedupe keyed by `(Src, Session)`: a frame is a duplicate only if the
  pair matches a tracked peer and `Last_Seq − Seq < 16` (mod 256). A
  rebooted peer restarting at Seq 0 under a new session is always
  delivered — this is the fix the hardware reboot test (§10) verifies.
  Per-peer table holds 8 entries (round-robin eviction).
- Receiver holds a 4-slot FIFO ring with per-slot RSSI. Duplicates are
  re-ACKed immediately (even when the ring is full) and never stored
  twice; new DATA on a full ring is dropped *without* recording dedupe,
  so the sender's retransmission is accepted once a slot frees.
  Broadcast DATA is delivered but never ACKed.
- `SX1231_Link` binds `Link_Radio` to `SX1231_Driver.Radio`; the
  address-conversion glue (`Conv_Pkg`) and driver-call glue are
  documented TCB (`SPARK_Mode (Off)`), everything else proved.
- Proof: per-unit proved checks 62 + 64 + 42 + 17 over the four units;
  the canonical joint GNATprove run with the `sx1231` dependency totals
  554 checks (300 `sx1231` + 254 `sx1231_net`), 0 unproved. Host
  self-test: 22 fault-injection scenarios pass.
- Out of scope (by design): the fountain polled master/slave cycle
  (application discipline — §7), multi-hop routing, fragmentation,
  broadcast retransmission, encryption at this layer, RTOS binding.

## 6. Applications (existing)

- **`radio_tx`** — headless beacon node (`16#02#` → `16#01#`). Runs
  plugged into any USB wall wart: no USB stack, no host, no fatal path;
  boot/radio faults retry from the main loop forever. Sends a sequenced
  `S=<seq>,T=<uptime_s>` payload at 4 Hz over `sx1231_net`.
- **`radio_rx`** — logging hub (`16#01#`) with OLED delivery dashboard
  (`gfx_1bit` over `sh1107_driver`) and the frozen serial contract
  (byte-for-byte; do not change casually):
  - `STAT,<uptime_ms>,<rx>,<lost>,<dup>,<last_seq>,<rssi_min>,<rssi_avg10>,<rssi_max>`
    every 5 s, where `rx` = payloads delivered exactly-once by the net,
    `lost` = app-seq gaps among delivered payloads, `dup` = duplicate
    `S=` values among delivered payloads (expected 0).
  - `LOSS,<uptime_ms>,<expected>,<recv>,<gap>` on sequence gaps.
  - `RESYNC,<uptime_ms>,<last_seq>,<recv>` on TX reboot/jump.
  - Net `Duplicate_Dropped` events (ACK losses healed by retransmit)
    appear on the OLED as NETDUP and are not part of STAT.
  Host datalogger `radio_log.py` timestamps output to CSVs
  (`radio_stats.csv`, `radio_events.csv`, raw log) and computes
  delivery ratio and RSSI statistics.
- **`hello_usb` / `ui_sim` / `app_ui`** — OLED showcase: shared UI code
  in `app_ui`, firmware in `hello_usb`, host simulator with virtual
  panel and I2C fault injection in `ui_sim`.
- **`rtc_test`** — DS3231 bring-up/sync tool (`sync_rtc.py`).
- **`bootloader`** — see §3.1. Applications link at `0x10001000` via
  `rp2040_app_boot`; double-tap reset enters USB BOOTSEL.

## 7. Control logic — `fountain_core` (PLANNED, spring)

- Wind hysteresis, two tiers: superseded by §7.1 — fast-trip on the 30 s
  rolling ADC peak with slow-recovery cooldown windows. §7.1 is the single
  authority; no other hysteresis rule applies.
- Timekeeping: permanent Alberta Time (UTC-6, no DST). On boot, check
  DS3231 OSF; if set, raise `RTC_Fault` and force `Daytime_OK := False`
  until time is set.
- Relay states at boot: the gate latching relay (0x05) is pulse-reset to
  physically Open before the superloop (§7.1), and the pond contactor
  (0x02) is a non-latching NO pilot relay — state is known, never assumed.
- Fail-safe policy (must be explicit and tested): the per-node contracts
  are §7.1. Default is the safe state (pump off / gate probe disabled);
  master silence maps to Hub poll age exceeding 3 minutes (§7.1).
- The polled fountain cycle (single master polls each node; unanswered
  poll gets one immediate retry, then the node is marked missed for that
  cycle; command phase with validity windows; master-silence fail-safe)
  is built on `sx1231_net` at this layer — it is application logic, not
  part of the generic crate.

### 7.1 Per-Node Autonomous Fail-Safes & SPARK Postconditions

* Two-Tier Chinook Wind Hysteresis (Node 0x02, asymmetric fast-trip /
  slow-recovery):
  * Water Tier (Wind_Water_Safe): Trips False immediately on any gust
    > 15 km/h (100 ms median-of-3 ADC sampling, 30 s rolling peak);
    recovers True only after wind stays < 10 km/h continuously for
    the cooldown window (3-5 min).
  * Gate Tier (Wind_Gate_Safe): Trips False immediately on any gust
    > 30 km/h (prevents roadside marker-post flex from
    false-triggering the EMX exit probe); recovers True only after
    wind stays < 20 km/h continuously for the cooldown window.
* Pond Contactor (0x02): Non-latching pilot relay (NO); cuts
  contactor immediately if not Daytime_OK, RTC_Fault (OSF = 1), not
  Wind_Water_Safe, or Hub poll age exceeds 3 minutes.
* Fountain Pumps (0x03, 0x04 — Compute_Pump_State):
  * Water = Dry => Compute_Pump_State = Off (un-bypassable invariant,
    including during bounded <= 5 s CMD_TEST_PUMP commissioning runs).
  * (not Manual_Test_Active) and (not Is_Day or not Wind_Water_Safe
    or Link = Stale) => Compute_Pump_State = Off.
* Gate Exit Interlock (0x05 — Compute_Gate_Exit_State):
  * Mandatory Boot Reset: On power-up before entering the superloop,
    pulse RESET coil so COM/NO contacts start physically Open (exit
    probe disabled).
  * Compute_Gate_Exit_State = Enabled iff Wind_Gate_Safe and
    (Link = Fresh) (independent of Is_Day so vehicles can exit at
    night when wind <= 30 km/h).
* Optional UART0 Command Port (0x01): Pure-SPARK bounded line buffer
  (Max_Line_Len = 64, discards on overflow) fed by a non-blocking
  Poll_Byte interface (SPARK_Mode Off RP2040 UART0 adapter;
  stdin/script source in ui_sim).

## 8. Concurrency — production firmware (PLANNED, spring)

Per-node runtime split (§2.1): the hub node (0x01) runs a Ravenscar-profile
Ada tasking firmware (Jorvik / embedded-rp2040 SMP RTOS), provable with
SPARK; the other four nodes (0x02–0x05) are bare-metal superloop firmware
(`light-cortex-m0p`) with WFI. Tasking detail below applies to the hub.

- One high-priority protocol task owns the radio and the `sx1231_net`
  state machine.
- Radio drain at priority above rendering; the SX1231 FIFO holds a
  single packet, so the radio must be serviced promptly regardless of
  display work.
- OLED rendering in its own lower-priority task, fed by a mailbox/queue;
  display lag has no protocol consequence.
- OLED & Optional XBee Console Task (Core 1 / Lower Priority):
  Renders dirty SH1107 pages from a mailbox/queue, samples debounced
  A/B/C buttons (GPIO9/6/5, swapping A <-> C when Flipped = True),
  and drains UART0 (GPIO0/1, 32-byte hardware RX FIFO) into the
  bounded fountain_core command parser. Display or UART lag has zero
  impact on the high-priority sx1231_net protocol task.
- I2C1 mutex serializing OLED (0x3C) and RTC (0x68) access inside the
  `rp2040_i2c1_bus` adapter object.
- RP2040 hardware watchdog armed on every node (§2.1).
- Ambition: the full firmware, including tasking, in the zero-unproved
  column.

## 9. Verification strategy

- Every provable package is `SPARK_Mode (On)`, GNATprove level 2,
  30 s timeout, zero unproved. Proof counts: `sx1231` 300, `ds3231`
  126, `sh1107_driver` 125, `gfx_1bit` 51, `sx1231_net` per §5.
  Documented exceptions: `sx1231`'s `Is_Payload_Ready` SPARK-off wrapper
  (SPARK forbids in-out function parameters; the proved helper does the
  work) and `sx1231_net`'s `Conv_Pkg`/glue TCB. No `pragma Suppress`,
  no `pragma Assume`.
- Host self-tests with fault-injecting fake buses (targeted failure
  points, mode-write history) must pass for every change:
  `sx1231_net` (22 scenarios), `ds3231`, `ui_sim`.
- Proof covers the abstracted contracts; it does not cover silicon.
  The RP2040 adapters are `SPARK_Mode (Off)` TCB — their correctness is
  by hardware test.
- Field verification is measurement, not impression: sequenced packets,
  delivery-ratio CSVs from multi-hour soaks, deliberate fault injection
  on the bench (TX power-cycles/reboots, signal fades).
- Build artifacts (`obj/`, `bin/`, `lib/`, `config/`, `alire/` caches,
  logs) are gitignored. `git clean -fdX` removes ignored files only —
  tracked sources are never touched by it.

## 10. Field results log

Bench topology note: nodes close together at 13 dBm overload the RX
front end (RSSI −34..−17 dBm, garbled frames). Measurements below are
with nodes separated (different rooms), RSSI ≈ −50..−60 dBm.

- 2026-12, pre-`sx1231_net` firmware, 4 Hz beacon: ~3 lost per 1000
  packets (~0.3%) raw. Post-FIFO-recovery-fix the driver itself was
  sound; the residual loss was the environment/link margin, addressed
  by the acknowledged link layer below.
- 2026-12-25, `sx1231_net` hardware tests:
  - Test 1 (basic delivery): 400 packets delivered, no loss.
  - Test 2 (TX reboot): seven rapid TX reboots; the first data frame
    after every reboot was delivered (`lost = 0`, `dup = 0` throughout,
    each reboot classified RESYNC not LOSS because the TX was down).
    The discriminating case passed: an old-session `Last_Seq` byte of
    15 would have made pre-session code ACK-drop Seq 0..15 — instead
    Seq 1 landed immediately. The `(Src, Session)` dedupe fix works on
    hardware.
  - Test 3 (unread packet left in RX FIFO on TX): NOT RUN — stock
    firmware drains constantly, so the scenario cannot arise; the fix
    is a datasheet-backed register write (Table 19). Deferred to a
    scratch app if ever needed.
- 2026-12-25, overnight soak (still running at last report): 44,351
  frames delivered, 11 lost, 0 duplicates (loss ≈ 0.025%), avg RSSI
  ≈ −56 dBm, max −49 dBm. Nine of the 11 losses were one ~2.5 s burst
  (3 lost, 1 delivered at −97 dBm, 6 lost) that self-cleared — a
  transient fade/interference event, not link degradation. Zero
  duplicates across the whole run: exactly-once delivery holds under
  retransmission.

## 11. Milestones

Done:

1. SH1107 stack: proved codec+driver, RP2040 adapter, simulator. DONE.
2. DS3231 and SX1231 drivers: SPARK On, zero unproved, fault-injected
   self-tests, root-cause error contracts. DONE.
3. Bench link established; sequenced stress tooling (STAT/LOSS/RESYNC +
   datalogger). DONE.
4. `sx1231_net`: generic acknowledged-transfer link layer with session
   byte, SPARK On, host self-test green; apps migrated onto it
   (`radio_tx` headless, `radio_rx` OLED dashboard); hardware-verified
   incl. reboot and multi-hour soak. DONE.
5. Drivers extracted to nine standalone repositories, tagged `v0.1.0`,
   README cross-links synced, index fork branches prepared. DONE
   (index merging itself is maintainer-paced — §3.3).
6. Radio review fixes on hardware: TX FIFO clear, `Err_No_Packet`,
   session dedupe (tests 1–2 pass; test 3 deferred). DONE.
7. SPEC v3.1 design: 5-node topology (§2.1) and per-node fail-safe
   contracts (§7.1) documented; implementation spring. DONE.

Next (spring thaw):

7. `fountain_core`: implement the §7.1 contracts (wind hysteresis,
   RTC/daytime logic, pump/gate fail-safes, UI state machine); SPARK On.
8. Production polled cycle on `sx1231_net` (master polls/clock/wind,
   command phase with validity windows).
9. Production firmware: Ravenscar tasking, I2C1 mutex, watchdog,
   NeoPixel status indication (GPIO4); prove the tasking layer.
10. Relay hardware build-out; field soak of the complete network.
11. Post-thaw backlog: OLED/RTC review fixes (§4), remaining monorepo
    README stale-layout cleanup (§3.1), app manifest metadata
    (`maintainers-logins`, `website`), `radio_tx` unused-`use` warning,
    `sx1231_net` membership-test warnings.
12. DEFERRED contingency (not a committed milestone): modem bandwidth
    profiles — trigger and design sketch in §12.

## 12. Open questions / decisions

- Index queue pace (§3.3): monitor PR #2556; when a slot frees, reopen
  #2557 (`ds3231`) and proceed down the queue. Respond to maintainer
  change requests via the §3.3 procedure.
- Adapters (`sx1231_rp2040`, `rp2040_i2c1_bus`) cannot be indexed until
  `rp2040_hal` 3.x is — decide whether to wait or submit anyway once
  their other deps are in.
- ROSC session sampling: 32 back-to-back `RANDOMBIT` reads may be
  correlated (datasheet/forum reports of low per-sample entropy).
  Seven hardware reboots produced seven distinct sessions in practice;
  if field session collisions ever appear, space the samples over boot
  delays inside `sx1231_rp2040` only.
- Master-silence safe state per node — decide and document before
  `fountain_core` implementation.
- Command validity-window lengths — derive from cycle time budget once
  the node count and cycle are fixed.
- Relay node fail-safe direction under freeze risk vs high wind —
  requires an explicit decision (pump off is electrically safe; frozen
  plumbing may not be).
- Recurring multi-second RF fades (if the soak shows a pattern):
  hunt for a neighbouring duty-cycled transmitter; one-off bursts are
  treated as RF weather and absorbed by the application cycle.
- Modem bandwidth profiles — DEFERRED contingency (decided
  2026-12-25): `sx1231` stays fixed ~50 kbit/s GFSK packet mode for now;
  the overnight soak (223,615 delivered, 11 lost, 0 dup, avg RSSI
  −52.4 dBm) leaves ~50 dB link margin, so profiles solve no current
  problem. Interim knob: `Radio_Config.Power_dBm` up to 20 (+7 dB over
  the current 13 dBm) — no code change. Trigger to implement: the
  spring site survey at installed positions shows any link averaging
  worse than about −85..−90 dBm or loss > 0.1% over a few thousand
  frames. If triggered (design sketch, not scheduled): `Modem_Profile`
  enum in `SX1231_Codec` with a proved settings table (`Standard_50k`
  default bit-identical; `Medium_19k2`; `Long_9k6`; `Long_4k8` stair;
  deviation ~ bitrate; RxBw/AfcBw stair 83.3/83.3, 41.7/83.3, 20.8/41.7,
  20.8/41.7 kHz single-sided — 20.8 not 10.4 kHz at 4.8k for
  crystal-offset margin at 915 MHz); TX timeout + poll cap derived from
  the profile in `sx1231`; fix `sx1231_net` `Sent_At` to re-read
  `Now_Ms` after `Send_Frame` returns; ack windows then 30/50/75/150 ms
  supplied by the app from one profile constant; release
  `sx1231`/`sx1231_net` as 0.2.0. Do NOT add this to driver READMEs
  yet — SPEC only.
