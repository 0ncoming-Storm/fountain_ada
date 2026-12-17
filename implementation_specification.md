# Implementation Specification: `fountain_ada`

## 1. Architectural Philosophy & Lessons Learned

This codebase replaces an earlier C++/Arduino (`WindRadio`) prototype. The original prototype suffered from three hardware/driver failure modes on the RP2040:

1. **Radio Driver Lockups & Dropped Packets:** Legacy 8-bit AVR libraries (`LowPowerLab/RFM69`, `RadioHead`) perform heavy byte-by-byte SPI transfers inside GPIO ISRs, detach/re-attach interrupts around mode changes, and spin in unbounded `while` loops waiting for `ModeReady`/`PacketSent`—causing missed `DIO0` edges and PLL wedges on dual-core RP2040 boards.
2. **Half-Duplex ACK Race Conditions & Collisions:** Synchronous blocking `sendtoWait()` calls freeze foreground tasks, while fast 32-bit `ACK` replies (~1.5 ms turnaround) frequently arrive before the sender finishes transitioning from `TX` back to `RX`.
3. **OLED I2C Lockups & Coil Buzz:** Unconditional 500 ms full-screen I2C flushes at 400 kHz with no bus timeout froze Core 0 on clock-stretch glitches and drove the SH1107 charge pump continuously, causing audible capacitor buzz and unnecessary LDO heat.

### Core Design Rules

- **Decoupled Crate Stack:** Separate hardware drivers (`sx1231`, `sh1107`), reliable packet transport (`sx1231_net`), 1-bit graphics (`gfx_1bit`), and yard automation safety logic (`fountain_core`) into independent Alire crates.
- **Hybrid SPARK Verification:** Isolate `HAL.SPI`, `HAL.GPIO`, and `HAL.I2C` calls inside thin `SPARK_Mode => Off` shells while keeping register codecs, packet framing, retry state machines, graphics clipping, and safety interlocks in `SPARK_Mode => On` packages verified with `GNATprove`.
- **Zero-Flag State Machines:** Replace mutable boolean flags with explicit `enum` states, pure functions, and bounded timestamps.
- **No SPI/I2C in ISRs:** Interrupt handlers only signal events or push slot indices to the RP2040 hardware SIO FIFO; all bus transfers execute in thread context.

---

## 2. Alire Crate Dependency Graph

```text
+-------------------------------------------------------------------+
|  Node Firmware Binaries (SPARK_Mode => Off)                       |
|  node_hub | node_wind | node_fountain_cap | node_fountain_opt     |
|  node_gate                                                        |
+-------------------------------------------------------------------+
           |                   |                  |
           v                   v                  v
  +-----------------+  +---------------+  +---------------+
  | fountain_core   |  |  sx1231_net   |  |    sh1107     |
  | (SPARK => On)   |  | (SPARK => On) |  | (SPARK => Off)|
  +-----------------+  +---------------+  +---------------+
           |                   |                  |
           +--------+----------+                  |
                    v                             v
           +-----------------+            +--------------+
           |     sx1231      |            |   gfx_1bit   |
           | Hybrid SPARK/HAL|            | (SPARK => On)|
           +-----------------+            +--------------+
                    |                             |
                    +--------------+--------------+
                                   v
                          +-----------------+
                          | hal / rp2040_hal|
                          +-----------------+
```

---

## 3. Crate Specifications

### 3.1 `sx1231` (RFM69HCW / SX1231 Driver — Hybrid SPARK/HAL)

- **Public Interface (`sx1231.ads`):** Exposes a `tagged limited private` object `SX1231_Radio` bound to `HAL.SPI.Any_SPI_Port` and `HAL.GPIO.Any_GPIO_Point` discriminants (`CS`, `RST`, `DIO0`).
- **Compile-Time Type Safety:**
  - `subtype AES_128_Key is UInt8_Array (1 .. 16)` (rejects wrong key lengths at compile time).
  - `subtype Payload_Length is Natural range 0 .. 62` (enforces the 64-byte AES-128 FIFO ceiling minus `Length` and `Dest_Addr` bytes).
  - `subtype Tx_Power_dBm is Integer range -18 .. 20`.
- **Internal Structure:**
  - `SX1231.Codec` (`SPARK_Mode => On`): Typed register representation clauses (`RegOpMode`, `RegDataModul`, `RegPacketConfig1/2`, `RegIrqFlags1/2`), 24-bit frequency synthesizer math (`Frequency_Hz -> Frf`), RSSI conversion (`-Raw / 2`), and zero-overflow FIFO frame packing (`[Length | Dest_Addr | Payload]`).
  - `SX1231` (`SPARK_Mode => Off`): Bounded SPI register/burst I/O, RSSI Listen-Before-Talk (LBT), automatic `+20 dBm` PA boost switching (`RegTestPa1/2` active strictly during `TX` and reverted before `RX` to protect the LNA), and hardware `Hard_Reset` recovery.
- **RX Drain Model:** `Receive` bursts a packet from FIFO `0x00` while leaving `RegOpMode` in `RX`. Back-to-back frames remain queued in the 66-byte silicon FIFO with `DIO0` asserted until `while Radio.Is_Payload_Ready` finishes draining all frames.

### 3.2 `sx1231_net` (Non-Blocking Reliable Link Layer — `SPARK_Mode => On`)

- **Purpose:** Provides reliable, idempotent `DATA(Seq) -> ACK(Seq)` delivery without virtual inheritance or blocking `sendtoWait()` loops.
- **Execution Model:** Driven by non-blocking `Tick (Now_Ms)` and `On_Rx_Frame (Frame, Now_Ms)` calls returning explicit outbound actions (`None`, `Send_Frame`, `Deliver_Payload`, `Tx_Failed`).
- **Protocol Rules:**
  - **Wire Header:** `[Src_ID (1B) | Msg_Type (1B) | Seq_Num (1B) | Payload (0..59B)]` (following hardware-filtered `Length` and `Dest_Addr`).
  - **Turnaround Delay:** Receivers wait `4 ms` after `On_Rx_Frame` before transmitting an `ACK(Seq)` so the sender has completely finished `TX -> RX` PLL lock.
  - **Idempotent Deduplication:** Tracks `Last_Processed_Seq` per peer node (`0x01 .. 0x05`) using modular wrap-around arithmetic; duplicate retries re-trigger `ACK(Seq)` without re-executing actions.
  - **Bounded Retries:** Outbound reliable slots (`1 .. 4`) cap retries at `Retries_Remaining : Natural range 0 .. 3` with node-ID-seeded backoff (`40 .. 120 ms`).

### 3.3 `gfx_1bit` & `sh1107` (Display Stack)

- **`gfx_1bit` (`SPARK_Mode => On`):** Zero-dependency generic 1-bit canvas (`Width`, `Height`, `Set_Pixel`) with proven bounds clipping (`Clear`, `Put_Pixel`, `Draw_HLine`, `Draw_VLine`, `Fill_Rect`, `Draw_Char`, `Draw_String`).
- **`sh1107` (`SPARK_Mode => Off`):** Targets the Adafruit 128×64 OLED FeatherWing (`0x3C` I2C, 100 kHz standard mode with bounded transfer timeouts).
  - Supports 180° hardware flip (`0xA0`/`0xA1` segment remap + `0xC0`/`0xC8` COM scan direction).
  - **Dirty-Page Tracking & Quiet Charge Pump:** Tracks a 16-bit `Dirty_Pages` mask (`16 pages × 64 bytes`) and only flushes modified pages on state changes (never unconditionally on a timer). Sets moderate contrast (`0x50`) and powers down the DC-DC charge pump (`0x8D, 0x10`) during idle screen blanking to eliminate capacitor buzz and burn-in.

### 3.4 `fountain_core` (Automation & Safety Kernel — `SPARK_Mode => On`)

- **Permanent Time Zone:** Uses permanent **Alberta Time (`UTC-6`, no DST)** directly from the DS3231 RTC. If `Oscillator Stop Flag (OSF) = 1` on boot, sets `RTC_Fault` and forces `Daytime_OK := False`.
- **Two-Tier Wind Hysteresis (Asymmetric Fast-Trip / Slow-Recovery):**
  - **Water Features (`Wind_Water_Safe`):** Trips `False` immediately on any gust `> 15 km/h`; recovers `True` only after wind remains `< 10 km/h` continuously for the cooldown window (3–5 min).
  - **Gate Exit Probe (`Wind_Gate_Safe`):** Trips `False` immediately on any gust `> 30 km/h`; recovers `True` only after wind remains `< 20 km/h` continuously for the cooldown window.
- **Proven Safety Postconditions (`GNATprove`):**
  - `Compute_Pump_State`: `Water = Dry => Off` (absolute invariant, overriding `Manual_Test_Active`). When `not Manual_Test_Active`, requires `Is_Day and Wind_Water_Safe and (Link = Fresh)`.
  - `Compute_Gate_Exit_State`: `Enabled` **iff** `Wind_Gate_Safe and (Link = Fresh)` (independent of `Is_Day`).

---

## 4. Hardware & Field Integration Details

| Node ID | Binary | Hardware & Pin/Bus Notes | Fail-Safe Behavior |
| :--- | :--- | :--- | :--- |
| **`0x01`** | `node_hub` | Feather RP2040 RFM69 + SH1107 OLED FeatherWing (`I2C0` @ 100 kHz, Buttons A/B/C). **Core 0** services `DIO0` & `SPI1` FIFO into a static ring buffer; **Core 1** receives slot indices via hardware 32-bit SIO FIFO and drives UI/OLED. | Dual-core liveness check feeding RP2040 hardware WDT; idle CPU `WFI` sleep between interrupts. |
| **`0x02`** | `node_wind` | Feather RP2040 RFM69 + Anemometer (`ADC`, median-of-3 every 100 ms, 30s peak gust window) + DS3231 RTC (`UTC-6`) + Power Relay FeatherWing -> 120 VAC HVAC contactor (`RC snubber/MOV` across coil `A1/A2`). | Cuts contactor immediately on night window, `RTC_Fault`, or gust `> 15 km/h`; fires 3× unscheduled `GLOBAL_ENV` burst (`50 ms` spacing) on any wind trip. |
| **`0x03`** | `node_fountain_cap` | Feather RP2040 RFM69 + External non-contact capacitive level sensor (fiberglass basin) + Power Relay FeatherWing (aquarium pump). | 3s debounce; pump `Off` if `Dry`, night, wind `> 15 km/h`, or `GLOBAL_ENV` age `> 3 min`. |
| **`0x04`** | `node_fountain_opt` | Feather RP2040 RFM69 + Shaded/downward-mounted optical prism IR level sensor (stone basin) + Power Relay FeatherWing (fountain pump). | Identical 3s debounce, `15 km/h` wind cutoff, and `3 min` link timeout as `0x03`. |
| **`0x05`** | `node_gate` | Feather RP2040 RFM69 + **Latching Relay FeatherWing** (`COM` + `NO` contacts in series with EMX VMD202 magnetic exit probe trigger wire), powered via 5–24V -> 5V buck converter from gate AUX. | **Mandatory boot `RESET` pulse** forces `COM–NO` open (exit disabled) on power-up; only pulses `SET` when `Wind_Gate_Safe` (`<= 30 km/h`) and `Link = Fresh`. Safety beams, keypads, and remotes remain unaffected. |

---

## 5. Development & Build Sequence (Winter -> Spring)

1. **Milestone 1 (`sx1231`):** Implement `sx1231-registers.ads`, `sx1231-codec.ads/.adb` (`SPARK_Mode => On`), and `sx1231.adb` (`HAL.SPI`/`HAL.GPIO`); run `alr gnatprove` on codec/math and publish `sx1231` to Alire.
2. **Milestone 2 (`gfx_1bit` & `sh1107`):** Complete `gfx_1bit` clipping proofs, implement `sh1107` dirty-page I2C flush + 180° flip + idle charge-pump shutdown, test in `ui_sim`, and publish both crates to Alire.
3. **Milestone 3 (`sx1231_net` & `fountain_core`):** Implement non-blocking `DATA(Seq) -> ACK(Seq)`, two-tier wind hysteresis (`15 km/h` / `30 km/h`), and UI state machine; verify all contracts with `alr gnatprove`.
4. **Milestone 4 (Spring Bench & Field Deployment):**
   - Bench-verify 5-node RFM69 link, `GLOBAL_ENV` fast wind-trip bursts, and RP2040 `WFI` thermal/power draw.
   - Install universal 24V dual-swing gate control board + 24V AC transformer + 24V->12V buck converter (for Polaris 12V solenoid lock & EMX probe), sleeve fox-chewed actuator jacket in flexible conduit, and wire `node_gate` (`0x05`) `COM`/`NO` contacts inline with the EMX exit loop.