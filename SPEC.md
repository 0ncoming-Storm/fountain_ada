# Project Specification: Distributed Yard, Fountain & Gate Control Network (Ada / SPARK)

## 1. System Overview & Goals
A 5-node, 915 MHz wireless star network running on Adafruit Feather RP2040 RFM69 boards, written in Ada 2012/2022 with SPARK formal verification (`GNATprove`) on core safety and protocol logic.

### Primary Goals
1. **Bounded, Idempotent Reliability:** Operate reliably over half-duplex 915 MHz radio using hardware AES-128 encryption, RSSI Listen-Before-Talk (LBT), jittered transmission slots, and a 2-way `DATA(Seq) -> ACK(Seq)` protocol (acknowledging that half-duplex radios cannot guarantee zero physical packet drops).
2. **Autonomous Local Fail-Safes:** Every field node enforces its own local safety invariants so a dropped radio link, power interruption, or offline hub never burns out a pump, runs an HVAC contactor in high wind, operates fountains at night, or lets wind-flexed metal markers false-trigger the gate exit probe.
3. **Zero-Flag Architecture:** Replace mutable boolean flags in networking, safety interlocks, and pump/gate controllers with pure functions and explicit `enum` state machines to eliminate race conditions and enable `GNATprove` verification.
4. **Reusable Alire Libraries:** Publish three minimal-maintenance libraries (`gfx_1bit`, `sh1107`, `sx1231`) to the **Alire** package index.

---

## 2. Alire Workspace & Crate Architecture
Split the codebase into decoupled libraries so hardware drivers remain isolated (`SPARK_Mode => Off`) while core logic and graphics are portable and formally provable (`SPARK_Mode => On`):

1. **`gfx_1bit` (Published Alire Crate — Pure Logic, `SPARK_Mode => On`)**
   - Zero dependencies (`hal`-free). Generic over `Width`, `Height`, and `Set_Pixel(X, Y, On)`.
   - Primitives: `Clear`, `Put_Pixel` (with signed bounds clipping), `Draw_HLine`, `Draw_VLine`, `Fill_Rect`, `Draw_Char` (5×7 bitmap font in 6×8 cell with `Invert`), `Draw_String`.
   - *Status:* Core spec/body implemented and verified via terminal simulator.
2. **`sh1107` (Published Alire Crate — Hardware Driver, `SPARK_Mode => Off`)**
   - Depends only on `hal` (`HAL.I2C`).
   - Targets the Adafruit 128×64 OLED FeatherWing (`0x3C` I2C address).
   - Holds the 1,024-byte framebuffer (`16 pages × 64 bytes`), handles portrait-to-landscape coordinate mapping, and supports **180° hardware display rotation** (`0xA0`/`0xA1` segment remap + `0xC0`/`0xC8` COM scan direction) so the USB port and A/B/C buttons sit on the preferred side.
3. **`sx1231` (Published Alire Crate — Hardware Driver, `SPARK_Mode => Off`)**
   - Depends only on `hal` (`HAL.SPI`, `HAL.GPIO`).
   - Configures the Semtech SX1231 / RFM69HCW transceiver:
     - Hardware `NodeAddress` (`0x39`) and `BroadcastAddress` (`0x3A` = `0xFF`).
     - Hardware **AES-128 encryption** (`RegAesKey1..16` + `AesOn` in `RegPacketConfig2`) for frame authentication and ISM noise rejection.
     - RSSI threshold Listen-Before-Talk (LBT) and 66-byte FIFO packet TX/RX via `DIO0` (`PayloadReady`).
4. **`fountain_core` (Application Library — Pure Logic, `SPARK_Mode => On`)**
   - Zero hardware dependencies.
   - Contains byte-exact packet serialization/deserialization, idempotent sequence-number deduplication, wind-speed hysteresis, water-level debouncing, UI-to-safety boundary sanitization, and `Compute_Pump_State` / `Compute_Gate_Exit_State` safety proofs.
5. **`ui_sim` (Native Linux Test Harness)**
   - Renders `gfx_1bit` to the terminal using UTF-8 half-blocks (`█`, `▀`, `▄`) and simulates button presses and telemetry ticks interactively.
6. **Node Firmware Binaries (`node_hub`, `node_wind`, `node_fountain_cap`, `node_fountain_opt`, `node_gate`)**
   - Thin `rp2040_hal` / `pico_bsp` entry points wiring GPIO/SPI/I2C interrupts to `fountain_core`.

---

## 3. Hardware Node Topology (5-Node Star Network)

### Node `0x01` — Display Hub & UI Controller
- **Hardware:** Adafruit Feather RP2040 RFM69 + Adafruit 128×64 OLED FeatherWing (SH1107 over I2C + Buttons A, B, C on active-low GPIOs).
- **RP2040 Dual-Core Split (Lock-Free Isolation):**
  - **Core 0:** Dedicated exclusively to RFM69 `DIO0` (`PayloadReady`) interrupts, draining the 66-byte FIFO over internal `SPI1` (looping while `DIO0` remains asserted so back-to-back packets are never missed), and sending immediate `ACK(Seq)` frames.
  - **Core 1:** Runs debounced button sampling, UI state transitions, and I2C OLED rendering.
  - **Inter-Core Handoff:** Core 0 and Core 1 communicate strictly via the RP2040 hardware **32-bit SIO inter-core FIFO** passing slot indices into a statically allocated packet ring buffer—preventing `SPI1` contention or shared-memory data races during slow 16-page I2C screen flushes.
- **Role:** Central telemetry receiver, tracks `Last_Seen` timestamps per node, displays state-driven *"Fountain Empty"* alerts, and sends `ACK` / bounded `CMD_TEST_PUMP` commands.

### Node `0x02` — Wind Sensor + RTC Clock + Pond Contactor (Timekeeper & Global Env)
- **Hardware:** Feather RP2040 RFM69 + Anemometer + DS3231 RTC Clock + Relay driving a 120 VAC HVAC contactor for the large pond pump.
- **RTC Configuration:** Operates on permanent **Alberta Time (`UTC-6`, no Daylight Saving Time)**. On boot, checks the DS3231 `Oscillator Stop Flag (OSF)`; if `OSF = 1`, forces `Daytime_OK := False` and sets an `RTC_Fault` bit in `STATUS`. *(Hardware note: Disable/remove the trickle-charge diode on ZS-042 RTC boards when using a non-rechargeable CR2032 cell.)*
- **Local Fail-Safe:** Cuts the HVAC contactor immediately if `Current_Time` is within the night window OR `Wind_Speed > High_Threshold` (using hysteresis—trip at high threshold, re-enable only after wind stays below low threshold for a cooldown window—to prevent contactor chatter).
- **Network Role:**
  - Broadcasts a `GLOBAL_ENV` packet to `0xFF` every 10–15 seconds containing `[Hour, Minute, Daytime_OK, Wind_OK, Wind_Speed]`.
  - **Fast Wind-Trip Burst:** Immediately transmits an unscheduled `GLOBAL_ENV` burst (3× spaced 50 ms apart) on the transition `Wind_OK : True -> False` so Node `0x05` (Gate) and pump nodes react in `< 100 ms` instead of waiting up to 15 seconds.

### Node `0x03` — Fiberglass Fountain (Non-Contact Capacitive Sensor)
- **Hardware:** Feather RP2040 RFM69 + Non-contact capacitive water sensor mounted outside the fiberglass bowl + Fountain pump relay.
- **Local Fail-Safe:** Debounces capacitive readings (~3s to ignore deer splashes/ripples). Pump relay is `On` **iff**:
  1. `Water = Present` (debounced), **AND**
  2. (`Is_Day = True` and `Wind_Safe = True` and `Link = Fresh` [received `GLOBAL_ENV` within the last 3 minutes]) **OR** `Manual_Test_Active = True` (hardware/timer-bounded commissioning test).
- **Alerting:** Fires a 2-way ACK'd `ALERT(Seq)` (`Fountain_Empty`) to `0x01` on transition `Present -> Dry`, plus a jittered 60s `STATUS` heartbeat.

### Node `0x04` — Stone Basin Fountain (Submerged Optical Level Sensor)
- **Hardware:** Feather RP2040 RFM69 + Submerged/side-mount **optical prism IR liquid level sensor** (selected because the thick stone basin blocks non-contact capacitive sensing, and optical sensing avoids exposed-electrode galvanic corrosion and hard-water mineral scale) + Fountain pump relay.
- **Optical Mounting & Debounce:** Mount the optical prism tip shaded/downward inside the basin to prevent direct midday sunlight from coupling IR glints into the prism, paired with the ~3s debounce filter in `fountain_core`.
- **Local Fail-Safe & Alerting:** Identical safety interlocks, 3-minute link timeout, and `ALERT`/`STATUS` reporting as Node `0x03`.

### Node `0x05` — Gate Exit Magnetic Probe Interlock
- **Hardware:** Feather RP2040 RFM69 + Low-level signal relay (gold-clad/bifurcated contacts rated for low-current dry-contact switching) wired in series with the **free-exit magnetic probe** trigger loop (leaving all safety obstruction/reversing photo-eyes untouched).
- **Root Cause Addressed:** High winds flex a thin metal roadside marker post with a flat tip near the buried/roadside magnetic probe, inducing magnetic field changes similar to a vehicle (or steel-toe boots) and causing phantom gate openings into high wind.
- **Fail-Safe Relay Polarity (`NO` Contacts):**
  - Wired through the **Normally Open (`NO`)** relay contacts.
  - Relay is energized (`Closed`, exit probe active) **iff** `Wind_OK = True` **AND** `Link = Fresh` (received `GLOBAL_ENV` within the last 3 minutes).
  - **Night Operation:** Deliberately ignores `Is_Day` so vehicles can still exit normally at night when wind is safe.
  - **Fail-Closed Exit / Fail-Safe Gate:** If `Wind_OK = False`, `Link = Stale`, or Node `0x05` loses power, the relay drops open—preventing wind gusts from swinging the gate open while remotes, keypads, and safety reversing beams continue operating normally.

---

## 4. Radio Protocol Specification (RFM69 66-Byte FIFO + AES-128)
- **Silicon Security & Filtering:**
  - Hardware AES-128 enabled across all nodes (`AesOn = 1`).
  - Hardware address filtering enabled (`NodeAddress` = `0x01`..`0x05`, `BroadcastAddress` = `0xFF`).
  - Deterministic per-node TX jitter (`Node_ID * 370 ms`) on periodic heartbeats to prevent synchronized air collisions.
- **Fixed Packet Frame Layout:**
  `[Length | Dest_ID | Src_ID | Msg_Type | Seq_Num | Payload (0..58 bytes)]`
- **Message Types:**
  - `GLOBAL_ENV` (`0x02 -> 0xFF`, unacknowledged broadcast every 10–15s + 3× burst on `Wind_OK` drop): Current time (`UTC-6`), `Is_Day`, `Wind_Safe`, wind speed.
  - `STATUS` (`0x02..0x05 -> 0x01`, unacknowledged heartbeat every 60s + node-ID jitter): `Water_State`, `Relay_State`, `Fault_Flags` (e.g., `RTC_Fault`), node health.
  - `ALERT` (`0x03/0x04 -> 0x01`, 2-way ACK'd): Triggered on `Water_State` transition `Present -> Dry`. Uses a bounded retry counter (`Retries_Remaining : Natural range 0 .. 3`) with randomized `40–120 ms` backoff.
  - `CMD_TEST_PUMP` (`0x01 -> 0x02/0x03/0x04`, 2-way ACK'd): Triggers a bounded, non-renewable commissioning pump run (max 5 seconds) subject to `Water = Present`.
  - `ACK` (`Dest -> Src`): Echoes `Seq_Num` to confirm receipt. Receivers deduplicate using `Last_Processed_Seq` so lost `ACK`s never double-trigger actions.

---

## 5. OLED UI State Machine (128×64 Monochrome, Decoupled from Safety Kernel)
- **Architecture Note:** Because menu screens and button layouts are expected to evolve frequently, the UI layout renderer stays decoupled from `fountain_core`'s safety proofs. The UI passes only a single sanitized, time-bounded `Manual_Test_Active : Boolean` input into `Compute_Pump_State`.
- **Input Model:** Button sampler emits at most one discrete event per tick: `Button_Event is (None, Btn_A_Press, Btn_B_Press, Btn_C_Press)`. When `Flipped = True` (shared compile-time constant with `sh1107`), swap physical `Btn_A <-> Btn_C`.
- **Screen States (`Screen_Id`):**
  1. `Dashboard`: Top bar (`HH:MM  W:XXkm/h  [OK/WIND]`), middle status (`POND:ON F1:ON F2:OFF GATE:EN`), bottom button hints.
  2. `Node_Details`: Individual sensor readings, fault flags, and `Last_Seen` age per node (`0x02`..`0x05`).
  3. `Alert_Banner`: High-contrast inverted rectangle (`Fill_Rect` + `Invert => True` text) driven by **current known state** (`Water_State = Dry` and not acknowledged for the current dry cycle—derived from *both* `ALERT` and `STATUS` packets so missed `ALERT` retries still surface on the next `STATUS` heartbeat, and refilling clears the banner automatically).
  4. `Manual_Control`: Triggers bounded `CMD_TEST_PUMP` requests for commissioning.
- **OLED Burn-In Protection:** Idle tick counter blanks display after timeout; first button press wakes screen without triggering a navigation/action side effect.

---

## 6. SPARK Verification Targets (`fountain_core`)
- **Pump Safety Postcondition (`Compute_Pump_State`):**
  1. `Water = Dry => Compute_Pump_State = Off` (absolute, un-bypassable invariant—even during `Manual_Test_Active`).
  2. `(not Manual_Test_Active) and (not Is_Day or not Wind_Safe or Link = Stale) => Compute_Pump_State = Off`.
- **Gate Exit Interlock Postcondition (`Compute_Gate_Exit_State`):**
  - `Compute_Gate_Exit_State = Enabled` **iff** `Wind_Safe and (Link = Fresh)` (never enabled when `not Wind_Safe` or `Link = Stale`, and independent of `Is_Day`).
- **Buffer, Sequence & Arithmetic Safety:**
  - Prove zero `Constraint_Error`, zero out-of-bounds array indexing, and zero integer overflows across all 66-byte FIFO packet encoders/decoders, sequence-number wrap-around comparisons, and `gfx_1bit` clipping routines.

---

## 7. Summer Execution Roadmap
1. **Phase 1 (Desktop, No Hardware):** Finish `fountain_core` state machines (5-node support), packet codecs, interactive `ui_sim` key-press loop, and pass `alr gnatprove`.
2. **Phase 2 (`sh1107` Crate):** Implement I2C init sequence, 180° flip commands, and 16-page flush on Feather RP2040; publish `gfx_1bit` and `sh1107` to Alire.
3. **Phase 3 (`sx1231` Crate):** Port SX1231 register init table, AES-128 key loading, hardware address filtering, RSSI LBT, and `DIO0` FIFO TX/RX over `HAL.SPI`; publish `sx1231` to Alire.
4. **Phase 4 (Integration & Soak Test):** Deploy firmware across all 5 Feathers, verify lock-free Core 0/Core 1 SIO FIFO isolation on `0x01`, install the submerged optical sensor on `0x04` and signal relay on `0x05`, and tune wind hysteresis outdoors.
