
Project Specification: Distributed Yard, Fountain & Gate Control Network (Ada / SPARK)


1. System Overview & Goals

A 5-node, 915 MHz wireless star network running on Adafruit Feather RP2040 RFM69 boards, written in Ada 2012/2022 with SPARK formal verification (GNATprove) on core safety and protocol logic. Built for extreme chinook wind conditions (up to 140 km/h gusts, 10 km north of Waterton / Pincher Creek area).

Primary Goals

1. Bounded, Idempotent Reliability: Operate reliably over half-duplex 915 MHz radio using hardware AES-128 encryption, RSSI Listen-Before-Talk (LBT), jittered transmission slots, and a 2-way DATA(Seq) -> ACK(Seq) protocol (acknowledging that half-duplex radios cannot guarantee zero physical packet drops).
2. Autonomous Two-Tier Wind & Local Fail-Safes: Every field node enforces its own local safety invariants with fast-trip / slow-recovery hysteresis so a dropped radio link, power interruption, or offline hub never burns out a pump, runs an HVAC contactor in wind over 15 km/h, operates fountains at night, or lets wind-flexed metal markers false-trigger the gate exit probe above 30 km/h.
3. Zero-Flag Architecture: Replace mutable boolean flags in networking, safety interlocks, and pump/gate controllers with pure functions and explicit enum state machines to eliminate race conditions and enable GNATprove verification.
4. Reusable Alire Libraries: Publish three minimal-maintenance libraries (sx1231, gfx_1bit, sh1107) to the Alire package index.

2. Alire Workspace & Crate Architecture

Split the codebase into decoupled libraries so hardware drivers remain isolated (SPARK_Mode => Off) while core logic and graphics are portable and formally provable (SPARK_Mode => On):
1. sx1231 (Published Alire Crate — Hardware Driver, SPARK_Mode => Off)
	• Depends only on hal (HAL.SPI, HAL.GPIO).
	• Configures the Semtech SX1231 / RFM69HCW transceiver:
		• Hardware NodeAddress (0x39) and BroadcastAddress (0x3A = 0xFF).
		• Hardware AES-128 encryption (RegAesKey1..16 + AesOn in RegPacketConfig2) for frame authentication and ISM noise rejection.
		• RSSI threshold Listen-Before-Talk (LBT) and 66-byte FIFO packet TX/RX via DIO0 (PayloadReady).
2. gfx_1bit (Published Alire Crate — Pure Logic, SPARK_Mode => On)
	• Zero dependencies (hal-free). Generic over Width, Height, and Set_Pixel(X, Y, On).
	• Primitives: Clear, Put_Pixel (with signed bounds clipping), Draw_HLine, Draw_VLine, Fill_Rect, Draw_Char (5×7 bitmap font in 6×8 cell with Invert), Draw_String.
3. sh1107 (Published Alire Crate — Hardware Driver, SPARK_Mode => Off)
	• Depends only on hal (HAL.I2C).
	• Targets the Adafruit 128×64 OLED FeatherWing (0x3C I2C address).
	• Holds the 1,024-byte framebuffer (16 pages × 64 bytes), handles portrait-to-landscape coordinate mapping, and supports 180° hardware display rotation (0xA0/0xA1 segment remap + 0xC0/0xC8 COM scan direction) so the USB port and A/B/C buttons sit on the preferred side.
4. fountain_core (Application Library — Pure Logic, SPARK_Mode => On)
	• Zero hardware dependencies.
	• Contains byte-exact packet serialization/deserialization, idempotent sequence-number deduplication, two-tier wind hysteresis (15 km/h water / 30 km/h gate), water-level debouncing, UI-to-safety boundary sanitization, and Compute_Pump_State / Compute_Gate_Exit_State safety proofs.
5. ui_sim (Native Linux Test Harness)
	• Renders gfx_1bit to the terminal using UTF-8 half-blocks (█, ▀, ▄) and simulates button presses and telemetry ticks interactively.
6. Node Firmware Binaries (node_hub, node_wind, node_fountain_cap, node_fountain_opt, node_gate)
	• Thin rp2040_hal / pico_bsp entry points wiring GPIO/SPI/I2C interrupts to fountain_core.

3. Hardware Node Topology (5-Node Star Network)


Node 0x01 — Indoor Display Hub & UI Controller

• Hardware: Adafruit Feather RP2040 RFM69 + Adafruit 128×64 OLED FeatherWing (SH1107 over I2C + Buttons A, B, C on active-low GPIOs).
• RP2040 Dual-Core Split (Lock-Free Isolation):
	• Core 0: Dedicated exclusively to RFM69 DIO0 (PayloadReady) interrupts, draining the 66-byte FIFO over internal SPI1 (looping while DIO0 remains asserted so back-to-back packets are never missed), and sending immediate ACK(Seq) frames.
	• Core 1: Runs debounced button sampling, UI state transitions, and I2C OLED rendering.
	• Inter-Core Handoff: Core 0 and Core 1 communicate strictly via the RP2040 hardware 32-bit SIO inter-core FIFO passing slot indices into a statically allocated packet ring buffer—preventing SPI1 contention or shared-memory data races during slow 16-page I2C screen flushes.
• Role: Central telemetry receiver, tracks Last_Seen timestamps per node, displays state-driven "Fountain Empty" alerts, and sends ACK / bounded CMD_TEST_PUMP commands.

Node 0x02 — Wind Sensor + RTC Clock + Pond Contactor (Timekeeper & Global Env)

• Hardware: Feather RP2040 RFM69 + Adafruit Anemometer + DS3231 RTC FeatherWing + Adafruit Power Relay FeatherWing switching a 120 VAC HVAC contactor for the large pond sump pump (with RC snubber/MOV across contactor coil A1/A2 to suppress inductive EMI).
• RTC Configuration: Operates on permanent Alberta Time (UTC-6, no Daylight Saving Time). On boot, checks the DS3231 Oscillator Stop Flag (OSF); if OSF = 1, forces Daytime_OK := False and sets an RTC_Fault bit in STATUS. (Hardware note: Disable/remove the trickle-charge diode on ZS-042 RTC boards when using a non-rechargeable CR2032 cell.)
• Two-Tier Wind Hysteresis (Asymmetric Fast-Trip / Slow-Recovery):
	• Water Tier (Wind_Water_Safe): Trips False immediately on any gust > 15 km/h. Re-enables True only after wind remains < 10 km/h continuously for a cooldown window (e.g., 3–5 minutes) to prevent chinook lull chatter.
	• Gate Tier (Wind_Gate_Safe): Trips False immediately on any gust > 30 km/h. Re-enables True only after wind remains < 20 km/h continuously for the cooldown window.
• Local Fail-Safe: Cuts the HVAC contactor immediately if Current_Time is within the night window OR Wind_Water_Safe = False.
• Network Role:
	• Broadcasts a GLOBAL_ENV packet to 0xFF every 10–15 seconds containing [Hour, Minute, Daytime_OK, Wind_Water_Safe, Wind_Gate_Safe, Wind_Speed].
	• Fast Wind-Trip Burst: Immediately transmits an unscheduled GLOBAL_ENV burst (3× spaced 50 ms apart) whenever either Wind_Water_Safe or Wind_Gate_Safe transitions True -> False so downstream nodes react in < 100 ms.

Node 0x03 — Fiberglass Fountain (Non-Contact Capacitive Sensor)

• Hardware: Feather RP2040 RFM69 + Non-contact capacitive water sensor mounted outside the fiberglass basin + Adafruit Power Relay FeatherWing switching a small aquarium fountain pump.
• Local Fail-Safe: Debounces capacitive readings (~3s to ignore wildlife splashes/ripples). Pump relay is On iff:
	1. Water = Present (debounced), AND
	2. (Is_Day = True and Wind_Water_Safe = True [<= 15 km/h] and Link = Fresh [received GLOBAL_ENV within the last 3 minutes]) OR Manual_Test_Active = True (timer-bounded commissioning test).
• Alerting: Fires a 2-way ACK'd ALERT(Seq) (Fountain_Empty) to 0x01 on transition Present -> Dry, plus a jittered 60s STATUS heartbeat.

Node 0x04 — Stone Basin Fountain (Submerged Optical Level Sensor)

• Hardware: Feather RP2040 RFM69 + Submerged/side-mount optical prism IR liquid level sensor (selected because the thick stone basin blocks non-contact capacitive sensing, and optical sensing avoids exposed-electrode galvanic corrosion and hard-water mineral scale) + Fountain pump relay.
• Optical Mounting & Debounce: Mount the optical prism tip shaded/downward inside the basin to prevent direct midday sunlight from coupling IR glints into the prism, paired with the ~3s debounce filter in fountain_core.
• Local Fail-Safe & Alerting: Identical safety interlocks (Wind_Water_Safe <= 15 km/h), 3-minute link timeout, and ALERT/STATUS reporting as Node 0x03.

Node 0x05 — Gate Exit Magnetic Probe Interlock

• Hardware: Feather RP2040 RFM69 + Adafruit Latching Relay FeatherWing wired in series with the free-exit magnetic probe trigger loop (EMX VMD202 dry-contact pair, leaving all safety obstruction/reversing photo-eyes untouched). Powered from mains/gate AUX via a 5–24V to 5V buck converter.
• Root Cause Addressed: High winds (> 30 km/h) flex a thin metal roadside marker post with a flat tip near the buried magnetic probe, inducing magnetic field changes similar to a vehicle or steel-toe boots and causing phantom gate openings into severe wind gusts.
• Latching Relay Fail-Safe Wiring (COM + NO Contacts):
	• Exit probe trigger wire is routed through the Normally Open (NO) and COM contacts of the Latching Relay FeatherWing (RESET state = contacts physically open / exit probe disabled; SET state = contacts closed / exit probe enabled).
	• Mandatory Boot Reset: On power-up, before entering the radio loop, node_gate immediately pulses the RESET coil so the relay is guaranteed to start in the safe Open (Disabled) state regardless of its state prior to a power interruption.
	• Operating Logic:
		• Pulse SET (enable exit probe) iff Wind_Gate_Safe = True [<= 30 km/h] AND Link = Fresh (received GLOBAL_ENV within the last 3 minutes).
		• Pulse RESET (disable exit probe) immediately whenever Wind_Gate_Safe = False or Link = Stale.
	• Night Operation: Deliberately ignores Is_Day so vehicles can still exit normally at night when wind is safe (<= 30 km/h), while handheld remotes and wired keypads remain active at all times.

4. Radio Protocol Specification (RFM69 66-Byte FIFO + AES-128)

• Silicon Security & Filtering:
	• Hardware AES-128 enabled across all nodes (AesOn = 1).
	• Hardware address filtering enabled (NodeAddress = 0x01..0x05, BroadcastAddress = 0xFF).
	• Deterministic per-node TX jitter (Node_ID * 370 ms) on periodic heartbeats to prevent synchronized air collisions.
• Fixed Packet Frame Layout:
[Length | Dest_ID | Src_ID | Msg_Type | Seq_Num | Payload (0..58 bytes)]
• Message Types:
	• GLOBAL_ENV (0x02 -> 0xFF, unacknowledged broadcast every 10–15s + 3× burst on Wind_Water_Safe or Wind_Gate_Safe drop): Current time (UTC-6), Is_Day, Wind_Water_Safe, Wind_Gate_Safe, wind speed (km/h).
	• STATUS (0x02..0x05 -> 0x01, unacknowledged heartbeat every 60s + node-ID jitter): Water_State, Relay_State, Fault_Flags (e.g., RTC_Fault), node health.
	• ALERT (0x03/0x04 -> 0x01, 2-way ACK'd): Triggered on Water_State transition Present -> Dry. Uses a bounded retry counter (Retries_Remaining : Natural range 0 .. 3) with randomized 40–120 ms backoff.
	• CMD_TEST_PUMP (0x01 -> 0x02/0x03/0x04, 2-way ACK'd): Triggers a bounded, non-renewable commissioning pump run (max 5 seconds) subject to Water = Present.
	• ACK (Dest -> Src): Echoes Seq_Num to confirm receipt. Receivers deduplicate using Last_Processed_Seq so lost ACKs never double-trigger actions.

5. OLED UI State Machine (128×64 Monochrome, Decoupled from Safety Kernel)

• Architecture Note: Because menu screens and button layouts are expected to evolve frequently, the UI layout renderer stays decoupled from fountain_core's safety proofs. The UI passes only a single sanitized, time-bounded Manual_Test_Active : Boolean input into Compute_Pump_State.
• Input Model: Button sampler emits at most one discrete event per tick: Button_Event is (None, Btn_A_Press, Btn_B_Press, Btn_C_Press). When Flipped = True (shared compile-time constant with sh1107), swap physical Btn_A <-> Btn_C.
• Screen States (Screen_Id):
	1. Dashboard: Top bar (HH:MM  W:XXkm/h  [OK/WTR/GATE]), middle status (POND:ON F1:ON F2:OFF GATE:EN), bottom button hints.
	2. Node_Details: Individual sensor readings, fault flags, and Last_Seen age per node (0x02..0x05).
	3. Alert_Banner: High-contrast inverted rectangle (Fill_Rect + Invert => True text) driven by current known state (Water_State = Dry and not acknowledged for the current dry cycle—derived from both ALERT and STATUS packets so missed ALERT retries still surface on the next STATUS heartbeat, and refilling clears the banner automatically).
	4. Manual_Control: Triggers bounded CMD_TEST_PUMP requests for commissioning.
• OLED Burn-In Protection: Idle tick counter blanks display after timeout; first button press wakes screen without triggering a navigation/action side effect.

6. SPARK Verification Targets (fountain_core)

• Pump Safety Postcondition (Compute_Pump_State):
	1. Water = Dry => Compute_Pump_State = Off (absolute, un-bypassable invariant—even during Manual_Test_Active).
	2. (not Manual_Test_Active) and (not Is_Day or not Wind_Water_Safe or Link = Stale) => Compute_Pump_State = Off.
• Gate Exit Interlock Postcondition (Compute_Gate_Exit_State):
	• Compute_Gate_Exit_State = Enabled iff Wind_Gate_Safe and (Link = Fresh) (never enabled when not Wind_Gate_Safe or Link = Stale, and independent of Is_Day).
• Buffer, Sequence & Arithmetic Safety:
	• Prove zero Constraint_Error, zero out-of-bounds array indexing, and zero integer overflows across all 66-byte FIFO packet encoders/decoders, sequence-number wrap-around comparisons, and gfx_1bit clipping routines.

7. Execution Roadmap (Winter Design -> Spring/Summer Build)

1. Step 1 — Radio Driver (sx1231 Crate): Write and test the Semtech SX1231 / RFM69HCW driver over HAL.SPI / HAL.GPIO (register init table, AES-128 key loading, hardware NodeAddress/BroadcastAddress filtering, RSSI LBT, and DIO0 66-byte FIFO TX/RX); publish sx1231 to Alire.
2. Step 2 — OLED Graphics & Display Driver (gfx_1bit + sh1107 Crates): Finish gfx_1bit (SPARK-verified) and implement the sh1107 I2C driver (128×64 page flush + 180° flip commands); validate via ui_sim on Linux and publish both crates to Alire.
3. Step 3 — Automation Logic & UI (fountain_core + ui_sim): Implement the two-tier wind hysteresis (15 km/h / 30 km/h), packet codecs, sequence deduplication, latching-relay boot reset logic, and OLED menu state machine; verify all safety contracts with alr gnatprove.
4. Step 4 — Hardware Deployment & Spring Gate Upgrade:
	• Flash node_hub, node_wind, node_fountain_cap, node_fountain_opt, and node_gate onto the 5 RP2040 Feathers and verify Core 0/Core 1 SIO FIFO isolation on 0x01.
	• Install the submerged optical sensor on 0x04, RC snubber across the pond HVAC contactor coil on 0x02, and wire node_gate (0x05) COM/NO latching relay contacts inline with the EMX VMD202 exit probe alongside the spring 24V gate controller swap.
