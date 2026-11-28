
# Project Specification: Distributed Yard & Fountain Control Network (Ada / SPARK)

## 1. System Overview & Goals
A 4-node, 915 MHz wireless star network running on Adafruit Feather RP2040 RFM69 boards, written in Ada 2012/2022 with SPARK formal verification on core safety and protocol logic.
- **Primary Goals:**
  1. Reliable wireless telemetry and pump control with **zero dropped packets** during OLED UI updates.
  2. **Autonomous local fail-safes** on every field node so a dropped radio link or offline hub never burns out a pump, runs an HVAC contactor in high wind, or operates at night.
  3. **Zero-flag architecture:** Replace mutable boolean flags in UI, networking, and pump control with pure functions and explicit `enum` state machines to eliminate race conditions and enable `GNATprove` verification.
  4. Publish three reusable, minimal-maintenance libraries (`gfx_1bit`, `sh1107`, `sx1231`) to the **Alire** package index.

---

## 2. Alire Workspace & Crate Architecture
Split the codebase into decoupled libraries so hardware drivers remain isolated (`SPARK_Mode => Off`) while core logic and graphics are portable and provable (`SPARK_Mode => On`):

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
   - Configures the Semtech SX1231 / RFM69HCW transceiver, sets hardware `NodeAddress` (`0x39`) and `BroadcastAddress` (`0x3A` = `0xFF`), and handles 66-byte FIFO packet TX/RX via `DIO0` (`PayloadReady`).
4. **`fountain_core` (Application Library — Pure Logic, `SPARK_Mode => On`)**
   - Zero hardware dependencies.
   - Contains byte-exact packet serialization/deserialization, stateless retry counters, wind-speed hysteresis, water-level debouncing, UI screen state machine, and `Compute_Pump_State` safety proofs.
5. **`ui_sim` (Native Linux Test Harness)**
   - Renders `gfx_1bit` to the terminal using UTF-8 half-blocks (`█`, `▀`, `▄`) and simulates button presses/telemetry ticks interactively.
6. **Node Firmware Binaries (`node_hub`, `node_wind`, `node_fountain_cap`, `node_fountain_dip`)**
   - Thin `rp2040_hal` / `pico_bsp` entry points wiring GPIO/SPI/I2C interrupts to `fountain_core`.

---

## 3. Hardware Node Topology (4-Node Star Network)

### Node `0x01` — Display Hub & UI Controller
- **Hardware:** Adafruit Feather RP2040 RFM69 + Adafruit 128×64 OLED FeatherWing (SH1107 over I2C + Buttons A, B, C on active-low GPIOs).
- **RP2040 Dual-Core Split:**
  - **Core 0:** Dedicated solely to RFM69 `DIO0` interrupts and draining the 66-byte FIFO over internal `SPI1` so packets are never missed during screen flushes.
  - **Core 1:** Runs debounced button sampling, UI state transitions, and I2C OLED rendering.
- **Role:** Central telemetry receiver, tracks `Last_Seen` timestamps per node, displays sticky *"Fountain Empty"* alerts, and sends ACKs/manual commands.

### Node `0x02` — Wind Sensor + RTC Clock + Pond Contactor (Timekeeper & Global Env)
- **Hardware:** Feather RP2040 RFM69 + Anemometer + RTC Clock + Relay driving a 120 VAC HVAC contactor for the large pond pump.
- **Local Fail-Safe:** Cuts the HVAC contactor immediately if `Current_Time` is within the night window OR `Wind_Speed > High_Threshold` (using hysteresis—e.g., trip at high threshold, re-enable only after wind stays below low threshold for a cooldown window—to prevent contactor chatter).
- **Network Role:** Broadcasts a `GLOBAL_ENV` packet to `0xFF` every 10–15 seconds containing `[Hour, Minute, Daytime_OK, Wind_OK, Wind_Speed]`.

### Node `0x03` — Fiberglass Fountain (Non-Contact Capacitive Sensor)
- **Hardware:** Feather RP2040 RFM69 + Non-contact capacitive water sensor mounted outside the fiberglass bowl + Fountain pump relay.
- **Local Fail-Safe:** Debounces capacitive readings (~3s to ignore deer splashes/ripples). Pump relay is `On` **iff**:
  1. `Water = Present` (debounced), **AND**
  2. `Is_Day = True` and `Wind_Safe = True` (from Node `0x02`), **AND**
  3. `Link = Fresh` (received `GLOBAL_ENV` within the last 3 minutes; auto-shuts off if `0x02` goes silent).
- **Alerting:** Fires an ACK'd `ALERT` (`Fountain_Empty`) to `0x01` on transition `Present -> Dry`, plus a 60s `STATUS` heartbeat.

### Node `0x04` — Second Fountain / Basin (Pulsed Dip Electrode)
- **Hardware:** Feather RP2040 RFM69 + Submerged conductivity dip electrode + Fountain pump relay.
- **Electrolysis Protection:** Never apply continuous DC voltage to the submerged probe. Drive the excitation GPIO `HIGH` for ~1–2 ms once per second, sample the sense pin, and pull the excitation GPIO `LOW` immediately.
- **Local Fail-Safe & Alerting:** Identical safety interlocks, debouncing, 3-minute link timeout, and `ALERT`/`STATUS` reporting as Node `0x03`.

---

## 4. Radio Protocol Specification (RFM69 66-Byte FIFO)
- **Hardware Filtering:** Enable RFM69 hardware address filtering (`NodeAddress` = `0x01`..`0x04`, `BroadcastAddress` = `0xFF`) so nodes reject unrelated traffic in silicon.
- **Fixed Packet Frame Layout:**
  `[Length | Dest_ID | Src_ID | Msg_Type | Seq_Num | Payload (0..58 bytes)]`
- **Message Types:**
  - `GLOBAL_ENV` (`0x02 -> 0xFF`, unacknowledged broadcast every 10–15s): Current time, `Is_Day`, `Wind_Safe`, wind speed.
  - `STATUS` (`0x02/0x03/0x04 -> 0x01`, unacknowledged heartbeat every 60s): `Water_State`, `Pump_Command`, node health.
  - `ALERT` (`0x03/0x04 -> 0x01`, acknowledged): Triggered immediately on `Water_State` transition `Present -> Dry`. Uses a bounded retry counter (`Retries_Remaining : Natural range 0 .. 3`) rather than boolean flags.
  - `ACK` (`0x01 -> Src_ID`): Confirms receipt of `ALERT` and clears `Retries_Remaining := 0`.

---

## 5. OLED UI State Machine (128×64 Monochrome)
- **Input Model:** Button sampler emits at most one discrete event per tick: `Button_Event is (None, Btn_A_Press, Btn_B_Press, Btn_C_Press)`. When `Flipped = True`, swap physical `Btn_A <-> Btn_C` so labels stay aligned with the rotated hardware.
- **Screen States (`Screen_Id`):**
  1. `Dashboard`: Top bar (`HH:MM  W:XXkm/h  [OK]`), middle pump/water status (`POND:ON  F1:ON  F2:OFF`), bottom button hints (`[NEXT]  [ACK]  [WAKE]`).
  2. `Node_Details`: Individual sensor readings and `Last_Seen` age per node.
  3. `Alert_Banner`: High-contrast inverted rectangle (`Fill_Rect` + `Invert => True` text) displaying `!! FOUNTAIN X EMPTY !!` until acknowledged or refilled.
  4. `Manual_Control`: Temporary local pump test screen.
- **OLED Burn-In Protection:** Idle tick counter blanks display after timeout; first button press wakes screen without triggering a navigation/action side effect.

---

## 6. SPARK Verification Targets (`fountain_core`)
- **Pump Safety Postcondition:** Prove via `GNATprove` that `Compute_Pump_State` **never** returns `On` if `Water = Dry`, `not Is_Day`, `not Wind_Safe`, or `Link = Stale`.
- **Buffer & Arithmetic Safety:** Prove zero `Constraint_Error`, zero out-of-bounds array indexing, and zero integer overflows across all 66-byte FIFO packet encoders/decoders and `gfx_1bit` clipping routines.

---

## 7. Summer Execution Roadmap
1. **Phase 1 (Desktop, No Hardware):** Finish `fountain_core` state machines, packet codecs, interactive `ui_sim` key-press loop, and pass `alr gnatprove`.
2. **Phase 2 (`sh1107` Crate):** Implement I2C init sequence, 180° flip commands, and 16-page flush on Feather RP2040; publish `gfx_1bit` and `sh1107` to Alire.
3. **Phase 3 (`sx1231` Crate):** Port SX1231 register init table, hardware address filtering, and `DIO0` FIFO TX/RX over `HAL.SPI`; publish `sx1231` to Alire.
4. **Phase 4 (Integration & Soak Test):** Deploy firmware across all 4 Feathers, verify dual-core Core 0/Core 1 isolation on `0x01`, tune wind hysteresis and dip-electrode pulse timing outdoors.
