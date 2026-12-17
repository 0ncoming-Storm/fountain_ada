# Project & Implementation Specification: `fountain_ada`

A distributed yard, fountain, and gate control network written in **Ada 2012/2022** with **SPARK formal verification (`GNATprove`)** on core protocol and safety logic. Built on Adafruit Feather RP2040 RFM69 boards (915 MHz) for extreme chinook wind conditions (up to 140 km/h gusts, 10 km north of Waterton / Pincher Creek area).

## 1. Architectural Philosophy & Lessons Learned

This codebase replaces an earlier C++/Arduino (`WindRadio`) prototype that suffered from three hardware/driver failure modes on the RP2040:

1. **Radio Driver Lockups & Dropped Packets:** Legacy 8-bit AVR libraries (`LowPowerLab/RFM69`, `RadioHead`) perform heavy byte-by-byte SPI transfers inside GPIO ISRs, detach/re-attach interrupts around mode changes, and spin in unbounded `while` loops waiting for `ModeReady`/`PacketSent`—causing missed `DIO0` edges and PLL wedges on dual-core RP2040 boards.

2. **Half-Duplex Collisions & Blocking Loops:** Sequential polling with blind multi-packet retries collided in midair, while synchronous `sendtoWait()` calls blocked foreground tasks.

3. **OLED I2C Lockups & Coil Buzz:** Unconditional 500 ms full-screen I2C flushes at 400 kHz with no bus timeout froze Core 0 on clock-stretch glitches and drove the SH1107 charge pump continuously, causing audible capacitor buzz and unnecessary LDO heat.

### Core Engineering Rules

* **Master-Slave Polled Topology (Zero Air Collisions):** The Indoor Hub (`0x01`) initiates all radio exchanges (`Poll` or `Command` → single `Status Reply`). Field nodes (`0x02`–`0x05`) never transmit unprompted, eliminating midair collisions without complex backoff state machines.

* **RTOS on Hub, Bare-Metal on Field Nodes:** Node `0x01` runs Ada's native **Ravenscar / Jorvik SMP RTOS (`embedded-rp2040`)** to cleanly separate periodic radio polling (`Core 0`) from OLED/button UI (`Core 1`), while field nodes (`0x02`–`0x05`) run deterministic zero-footprint bare-metal superloops (`light-cortex-m0p`) with `WFI` idle sleep and the RP2040 hardware watchdog enabled for sub-second recovery from EMI or peripheral lockups.

* **Hybrid SPARK Verification:** Isolate `HAL.SPI`, `HAL.GPIO`, and `HAL.I2C` calls inside thin `SPARK_Mode => Off` shells while keeping register codecs, packet framing, retry state machines, graphics clipping, and safety interlocks in `SPARK_Mode => On` packages verified with `GNATprove`.

* **Zero-Flag State Machines:** Replace mutable boolean flags with explicit `enum` states, pure functions, and bounded timestamps.

* **No SPI/I2C in ISRs:** Interrupt handlers only wake tasks or signal events; all bus transfers execute in thread context.

## 2. Alire Workspace & Crate Dependency Graph

```text
+-------------------------------------------------------------------+
|  Node Firmware Binaries (SPARK_Mode => Off)                       |
|  node_hub (Ravenscar/Jorvik SMP)                                  |
|  node_wind | node_fountain_cap | node_fountain_opt | node_gate    |
|  (Bare-Metal light-cortex-m0p)                                    |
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

### Crate Breakdown

1. **`sx1231`** *(Published Alire Crate — Hardware & Data Agnostic RFM69HCW Driver)*

   * **Dependencies:** `hal` (`HAL.SPI`, `HAL.GPIO`) only—zero BSP or RTOS dependencies.

   * **Public Interface (`sx1231.ads`):** Exposes a `tagged limited private` object `SX1231_Radio` parameterized by `HAL.SPI.Any_SPI_Port`, `HAL.GPIO.Any_GPIO_Point` (`CS`, `RST`, `DIO0`), and portable timing access hooks (`Delay_Us`, `Now_Ms`). Operates on raw `HAL.UInt8_Array` payloads so it works on any microcontroller and any application protocol.

   * **Compile-Time Type Safety:**

     * `subtype AES_128_Key is UInt8_Array (1 .. 16)` (rejects wrong key lengths at compile time).

     * `subtype Payload_Length is Natural range 0 .. 62` (enforces the 64-byte AES-128 FIFO ceiling minus `Length` and `Dest_Addr` bytes).

     * `subtype Tx_Power_dBm is Integer range -18 .. 20`.

   * **Internal Split:**

     * `SX1231.Codec` (`SPARK_Mode => On`): Typed register representation clauses (`RegOpMode`, `RegDataModul`, `RegPacketConfig1/2`, `RegIrqFlags1/2`, `RegOcp`), 24-bit frequency synthesizer math (`Frequency_Hz -> Frf`), RSSI conversion (`-Raw / 2`), and zero-overflow FIFO packing (`[Length | Dest_Addr | Payload]`).

     * `SX1231` (`SPARK_Mode => Off`): Bounded SPI register/burst I/O, RSSI Listen-Before-Talk (LBT), automatic `+20 dBm` PA boost switching (`RegTestPa1/2` enabled and `RegOcp` disabled via `0x0F` / `OcpOn = 0` strictly during `TX`, then reverted with `RegOcp := 0x1A` before `RX` to protect the LNA and avoid PA current starvation), and hardware `Hard_Reset` recovery.

   * **RX Drain Model:** `Receive` bursts a packet from FIFO `0x00` while leaving `RegOpMode` in `RX`. Back-to-back frames remain queued in the 66-byte silicon FIFO with `DIO0` asserted until `while Radio.Is_Payload_Ready` finishes draining all frames.

2. **`sx1231_net`** *(Published Alire Crate — Non-Blocking Polled Link Layer, `SPARK_Mode => On`)*

   * **Purpose:** Provides reliable, idempotent `Request(Seq) -> Status_Reply(Seq)` transactions without virtual inheritance or blocking `sendtoWait()` loops.

   * **Execution Model:** Driven by non-blocking `Tick (Now_Ms)` and `On_Rx_Frame (Frame, Now_Ms)` calls returning explicit outbound actions (`None`, `Send_Frame`, `Deliver_Payload`, `Tx_Failed`).

   * **Protocol Rules:**

     * **Wire Header:** `[Src_ID (1B) | Msg_Type (1B) | Seq_Num (1B) | Payload (0..59B)]` (following hardware-filtered `Length` and `Dest_Addr`).

     * **Turnaround Delay:** Field nodes wait `4 ms` after receiving a request before transmitting their status reply so the Hub has finished `TX -> RX` PLL lock (`ModeReady`).

     * **Idempotent Deduplication:** Tracks `Last_Processed_Seq` per peer using modular wrap-around arithmetic; retransmitted commands re-send the current status snapshot without double-triggering side effects.

     * **Sequential Poll Completion:** The Hub completes all retries (`Retries_Remaining : Natural range 0 .. 2`, `60 ms` timeout per attempt) for one node before polling the next node in the cycle.

3. **`gfx_1bit` & `sh1107`** *(Published Alire Crates — Display Stack)*

   * **`gfx_1bit` (`SPARK_Mode => On`):** Zero-dependency generic 1-bit canvas (`Width`, `Height`, `Set_Pixel`) with proven bounds clipping (`Clear`, `Put_Pixel`, `Draw_HLine`, `Draw_VLine`, `Fill_Rect`, `Draw_Char`, `Draw_String`) and a 5×7 printable ASCII font. Clipping is proved for the 128×64 instantiation.

   * **`sh1107`:** Targets the Adafruit 128×64 OLED FeatherWing (`0x3C` I2C, 100 kHz standard mode). `SH1107_Codec` is `SPARK_Mode => On` and proved. `SH1107_Driver` is `SPARK_Mode => Off` and uses an abstract `I2C_Writer` interface. A real HAL adapter with bounded transfer timeouts is still to be added.

     * Supports 180° hardware flip (`0xA0`/`0xA1` segment remap + `0xC0`/`0xC8` COM scan direction).

     * **Dirty-Page Tracking & Quiet Charge Pump:** Uses a 1024-byte shadow buffer (`8 pages × 128 columns`) with a dirty flag per page, and only flushes modified pages on state changes (never unconditionally on a timer). Sets moderate contrast (`0x50`) and powers down the DC-DC charge pump (`0x8D, 0x10`) during screen blanking to eliminate capacitor buzz and burn-in. See `OLED_DRIVER.md` for status and hardware bring-up work.

4. **`fountain_core`** *(Application Library — Pure Logic, `SPARK_Mode => On`)*

   * Zero hardware dependencies.

   * Contains payload codecs, two-tier wind hysteresis (`15 km/h` water / `30 km/h` gate), water-level debouncing, schedule evaluation, UI-to-safety boundary sanitization, and `Compute_Pump_State` / `Compute_Gate_Exit_State` safety proofs.

5. **`ui_sim`** *(Native Linux Test Harness)*

   * Drives the real `gfx_1bit` and `sh1107` code against a virtual SH1107 panel and fake I2C sink. It reads button bytes on stdin and writes one 1024-byte frame per command on stdout. `tools/viewer.py` is a GTK 4 window that shows the frame with square pixels and sends A/B/C button presses. `--selftest` checks codec math, init bytes, flush and dirty pages, flip, blank/wake, I2C failure and retry, and graphics clipping.

## 3. Hardware Node Topology (5-Node Polled Star Network)

> **Adafruit Feather RP2040 RFM69 Pin Mapping:** The onboard RFM69HCW connects to internal **`SPI1`** (`SCK=GPIO14`, `MOSI=GPIO15`, `MISO=GPIO8`) with `CS=GPIO16`, `RST=GPIO17`, and `DIO0=GPIO21`. Board bindings are isolated inside each node binary's top-level setup.

### Node `0x01` — Indoor Display Hub & Master Controller (`node_hub`)

* **Hardware:** Adafruit Feather RP2040 RFM69 + Adafruit 128×64 OLED FeatherWing (`I2C0` @ 100 kHz + Buttons A/B/C on active-low GPIOs).

* **RTOS Architecture (`embedded-rp2040` Ravenscar / Jorvik SMP):**

  * **Radio & Control Task (`pragma CPU (1)` — Core 0, High Priority):** Wakes on exact `delay until` intervals (`5–10 s` fast poll of `0x02` Wind/RTC; `20–30 s` poll of `0x03`–`0x05`), evaluates global safety rules (`15 km/h` water / `30 km/h` gate), dispatches idempotent state commands, and updates a `protected` system state object.
    * **Gust-Trip Preemption:** Whenever `0x02` reports a state transition to unsafe (`Wind_Water_Safe = False` or `Wind_Gate_Safe = False`), the control task immediately preempts the 20–30 s background poll schedule and dispatches disable commands to `0x03`–`0x05` on the very next poll cycle to minimize gust propagation latency.

  * **UI & OLED Task (`pragma CPU (2)` — Core 1, Lower Priority):** Samples debounced buttons A/B/C, manages menu states, and flushes dirty pages to the SH1107 OLED.

  * **Thermal & Watchdog Management:** Per-core RTOS idle tasks automatically execute hardware `WFI` sleep between interrupts/timers; dual-core liveness counters feed the RP2040 hardware watchdog.

### Node `0x02` — Wind Sensor + RTC Clock + Pond Contactor (`node_wind`)

* **Hardware:** Feather RP2040 RFM69 + Adafruit Anemometer (`ADC`) + DS3231 RTC FeatherWing + Power Relay FeatherWing switching a 120 VAC HVAC contactor for the large pond sump pump (RC snubber / MOV across contactor coil `A1`/`A2` to suppress inductive EMI).

* **Runtime:** Bare-metal superloop (`light-cortex-m0p`) with `WFI` idle sleep and RP2040 hardware watchdog fed once per superloop iteration.

* **Sensor & RTC Rules:**

  * **Wind Sampling:** Samples anemometer every 100 ms (median-of-3 ADC reads) and maintains a 30-second rolling peak gust (`Max_Gust_30s`) plus instantaneous gust tracking.

  * **Two-Tier Wind Hysteresis (Asymmetric Fast-Trip / Slow-Recovery):**

    * **Water Tier (`Wind_Water_Safe`):** Trips `False` immediately on any gust `> 15 km/h`; recovers `True` only after wind stays `< 10 km/h` continuously for the cooldown window (3–5 min).

    * **Gate Tier (`Wind_Gate_Safe`):** Trips `False` immediately on any gust `> 30 km/h`; recovers `True` only after wind stays `< 20 km/h` continuously for the cooldown window.

  * **Permanent Time Zone:** Operates on permanent Alberta Time (`UTC-6`, no DST). On boot, checks the DS3231 Oscillator Stop Flag (`OSF`); if `OSF = 1`, sets `RTC_Fault` and forces `Daytime_OK := False`.

* **Autonomous Local Fail-Safe:** Cuts the pond HVAC contactor immediately if `Current_Time` is outside the daytime window, `RTC_Fault = True`, `Wind_Water_Safe = False`, or Hub poll age exceeds 3 minutes.

### Node `0x03` — Fiberglass Fountain (`node_fountain_cap`)

* **Hardware:** Feather RP2040 RFM69 + External non-contact capacitive water sensor mounted outside the fiberglass basin + Power Relay FeatherWing switching a small aquarium fountain pump.

* **Runtime:** Bare-metal superloop (`light-cortex-m0p`) with `WFI` idle sleep and RP2040 hardware watchdog.

* **Autonomous Local Fail-Safe:** Debounces water sensor readings (~3 s). Pump relay is `On` **iff**:

  1. `Water = Present` (debounced), **AND**

  2. (`Hub_Command = On` and `Link = Fresh` [polled by `0x01` within the last 3 minutes]) **OR** `Manual_Test_Active = True` (bounded max 5 s commissioning run).

* **Reporting:** Answers `0x01` polls with `[Water_State, Relay_State, Fault_Flags]`.

### Node `0x04` — Stone Basin Fountain (`node_fountain_opt`)

* **Hardware:** Feather RP2040 RFM69 + Shaded/downward-mounted optical prism IR liquid level sensor (selected because the thick stone basin blocks non-contact capacitive sensing and optical sensing avoids galvanic corrosion/mineral scale) + Power Relay FeatherWing.

* **Runtime & Fail-Safe:** Identical bare-metal superloop with RP2040 hardware watchdog, ~3 s optical debounce, `Water = Dry` cutoff, and 3-minute Hub poll timeout as Node `0x03`.

### Node `0x05` — Gate Exit Magnetic Probe Interlock (`node_gate`)

* **Hardware:** Feather RP2040 RFM69 + Adafruit Latching Relay FeatherWing wired in series with the EMX VMD202 magnetic exit probe trigger wire (`COM` + `NO` contacts), plus optional GPIO sense input from the gate controller. Powered from mains / gate AUX via a 5–24V → 5V buck converter.

* **Runtime:** Bare-metal superloop (`light-cortex-m0p`) with `WFI` idle sleep and RP2040 hardware watchdog.

* **Root Cause Addressed:** High winds (`> 30 km/h`) flex a thin metal roadside marker post near the buried magnetic probe, inducing false vehicle triggers and swinging the gate open into severe chinook gusts.

* **Latching Relay Fail-Safe Wiring (`COM` + `NO`):**

  * `RESET` state = contacts physically open (exit probe disabled); `SET` state = contacts closed (exit probe enabled).

  * **Mandatory Boot Reset:** On power-up, before entering the main loop, `node_gate` immediately pulses the `RESET` coil so the relay is guaranteed to start in the safe Open (Disabled) state regardless of its state prior to a power interruption.

  * **Operating Logic:**

    * Pulse `SET` (enable exit probe) **iff** `Hub_Command = Enabled` (`Wind_Gate_Safe = True` [`<= 30 km/h`]) **AND** `Link = Fresh` (polled within the last 3 minutes).

    * Pulse `RESET` (disable exit probe) immediately if `Hub_Command = Disabled` or `Link = Stale`.

  * **Night & Safety Independence:** Ignores `Is_Day` so vehicles can exit at night when wind is `<= 30 km/h`. Handheld remotes, wired keypads, and safety reversing beams remain active at all times.

## 4. OLED UI State Machine (`node_hub`, 128×64 Monochrome)

* **Decoupled Boundary:** UI rendering and menu editing live outside `fountain_core`'s safety proofs, passing only sanitized settings and a time-bounded `Manual_Test_Active : Boolean` flag into the safety kernel.

* **Input Model:** Debounced sampler emits discrete events (`None`, `Btn_A_Press`, `Btn_B_Press`, `Btn_C_Press`), swapping `Btn_A <-> Btn_C` when `Flipped = True`.

* **Screens:**

  1. **`Dashboard`:** Top bar (`HH:MM  W:XXkm/h  [OK/WTR/GATE]`), middle status (`POND:ON F1:ON F2:OFF GATE:EN`), bottom button hints.

  2. **`Node_Details`:** Per-node relay state, water sensor state, fault flags, and poll age (`0x02`–`0x05`).

  3. **`Alert_Banner`:** High-contrast inverted banner driven by current known state (`Water_State = Dry` or node/RTC fault reported in poll replies; auto-clears when refilled/resolved).

  4. **`Settings_&_Manual_Test`:** Edits RAM wind limits/schedules and triggers bounded (`<= 5 s`) `CMD_TEST_PUMP` commissioning runs.

* **Burn-In & Buzz Protection:** Idle timer blanks screen and shuts down the SH1107 charge pump (`0x8D, 0x10`); first button press wakes the display without firing a navigation action.

## 5. SPARK Verification Targets (`fountain_core` & `sx1231.codec`)

1. **Pump Safety Postcondition (`Compute_Pump_State`):**

   * `Water = Dry => Compute_Pump_State = Off` (un-bypassable invariant, even during `Manual_Test_Active`).

   * `(not Manual_Test_Active) and (not Is_Day or not Wind_Water_Safe or Link = Stale) => Compute_Pump_State = Off`.

2. **Gate Exit Interlock Postcondition (`Compute_Gate_Exit_State`):**

   * `Compute_Gate_Exit_State = Enabled` **iff** `Wind_Gate_Safe and (Link = Fresh)` (independent of `Is_Day`).

3. **Codec & Buffer Safety (`sx1231.codec`, `sx1231_net`, `gfx_1bit`):**

   * Prove zero `Constraint_Error`, zero out-of-bounds indexing, and zero integer overflows across 24-bit `Frf` frequency math, 66-byte FIFO packet encoders/decoders, modular `Seq_Num` wrap-around comparisons, and `gfx_1bit` clipping routines.

## 6. Execution Roadmap (Winter Design → Spring/Summer Build)

1. **Milestone 1 (`sx1231` Crate):** Implement `sx1231-registers.ads`, `sx1231-codec.ads/.adb` (`SPARK_Mode => On`), and `sx1231.adb` (`HAL.SPI`/`HAL.GPIO` + `Delay_Us`/`Now_Ms` hooks); verify codec/math with `alr gnatprove` and publish `sx1231` to Alire.

2. **Milestone 2 (`gfx_1bit` & `sh1107` Crates):** Complete `gfx_1bit` clipping proofs, implement `sh1107` dirty-page I2C flush + 180° flip + idle charge-pump shutdown, validate in `ui_sim` on Linux, and publish both crates to Alire.

3. **Milestone 3 (`sx1231_net` & `fountain_core`):** Implement non-blocking polled `Request(Seq) -> Reply(Seq)`, two-tier wind hysteresis (`15 km/h` / `30 km/h`), latching-relay boot reset logic, and OLED menu state machine; verify all contracts with `alr gnatprove`.

4. **Milestone 4 (Spring Bench & Field Deployment):**

   * Flash `node_hub` (Ravenscar/Jorvik SMP) and `node_wind`, `node_fountain_cap`, `node_fountain_opt`, `node_gate` (bare-metal); bench-verify dual-core SMP scheduling, poll recovery, watchdog recovery, and `WFI` thermal draw.

   * Install universal 24V dual-swing gate control board + 24V AC transformer + 24V→12V buck converter (for Polaris 12V solenoid lock & EMX exit probe), sleeve fox-chewed actuator jacket in flexible conduit, install submerged optical sensor on `0x04` and RC snubber on `0x02`, and wire `node_gate` (`0x05`) `COM`/`NO` contacts inline with the EMX exit loop.
  
Menu flowchart:
```text
                        [ OLED SLEEP / BLANK ]
                        (Charge Pump Off 0x10)
                           |              ^
               Any Button  |              | Idle Timeout (e.g., 60s)
          (Wake & Swallow) v              |
                  +-------------------------------+

                  |          MAIN SCREEN          |
                  |  Top:    HH:MM    W:XX km/h   |
                  |  Mid:    G:EN P:ON F1:ON F2:--|
                  |  Footer: [A:DEV] [B:SYS]      |
                  +-------------------------------+

                    |      |                     ^
    Active Fault    |      | [A]                 |
  (Offline, Dry,    |      |                     | [B]
   RTC, Future)     |      |                     |
         v          |      v                     |
+-----------------+ |  +-----------------------+ |  +-----------------------+

|  ERROR SCREEN   | |  |     DEVICE INFO       | |  |     SYSTEM MENU       |
| ! SYSTEM FAULT! | |  | [Gate|Pond|F1|F2]     | |  | > Screen Flip (0/180) |
| - FOUNT1 DRY    | |  | Relay: ON | Water: OK | |  |   Radio / Node Health |
| - GATE OFFLINE  | |  | Wind<15 | 08:00-20:00 | |  |   Active Faults Log   |
| [ANY: DISMISS]  | |  | [A:PREV][B:EDIT][C:NXT| |  |   Sleep Screen Now    |
+-----------------+ |  +-----------------------+ |  |   Back                |

         |          |     |       |              |  +-----------------------+
         +----------+     |       | [B]          |     |                 ^
         (60s Mute)       |       v              |     | [B] Select      |

                          |  +-----------------------+ |     v                 |
                          |  |    DEVICE SETTINGS    | |  +-----------------------+
                          |  | > Schedule            | |  |  SYSTEM SUB-VIEWS     |
                          |  |   Wind Limit          | |  | - Node RSSI & Age (s) |
                          |  |   Mode (Off/Auto/Tst) | |  | - Fault Bitmask Dump  |
                          |  |   Back                | |  | [ANY: BACK]           |
                          |  +-----------------------+ |  +-----------------------+
                          |     |           |          |
                          |     | [B:Back]  | [B]      |
                          |     +-----------+          |
                          |                 |          |
                          |                 v          |
                          |  +-----------------------+ |
                          |  |     INLINE EDITOR     | |
                          |  | - Time: HH:MM - HH:MM | |
                          |  | - Wind: XX km/h       | |
                          |  | - Mode: Off/Auto/5s   | |
                          |  | [A:+/Prev][B:OK][C:-] | |
                          |  +-----------------------+ |
                          |             |              |
                          |             +--------------+ (Menu Idle 30s)
                          +----------------------------+ (Info Idle 15s)

```


Plan for the ui part:
Phase 1: Pure Data Types & State Contracts (fountain_ui-types.ads)

Define all UI state, inputs, and outputs as tight, bounded Ada types with zero dynamic memory (String allocations) and zero hardware dependencies:
• Inputs (UI_Event): Discrete edge events (None, Btn_A, Btn_B, Btn_C, Tick_1s), plus a single Now : Timestamp_Ms parameter passed down from the caller.
• Screen & Navigation Types:
	• Screen_Id: (Blank, Main, Error_Alert, Device_Info, Device_Menu, Edit_Schedule, Edit_Wind, Edit_Mode, System_Menu, System_Health, System_Faults)
	• Device_Id: (Gate, Pond, Fountain_1, Fountain_2)
	• Explicit field enums per editor (Schedule_Field = Start_Hr .. Back, Wind_Field = Limit_Val .. Back) instead of raw 0..5 integers.
• Self-Contained UI_State Record: Holds current Screen, Selected_Dev, Cursor, Edit_Buf, Dismissed_Until (indexed strictly by Fault_Code), Last_Activity_Ms, and Flipped : Boolean.
• Outputs (UI_Command): Discriminated record emitted only when the user commits a change (None, Save_Device_Settings, Trigger_Test_5s, Set_Display_Flip, Force_Sleep).

Phase 2: Pure State Machine (fountain_ui-sm.ads/.adb, SPARK_Mode => On)

Implement all navigation, timeouts, and fault-dismissal rules in a single pure procedure:
• procedure Step (State : in out UI_State; Event : UI_Event; Now : Timestamp_Ms; Snap : System_Snapshot; Cmd : out UI_Command) with Global => null.
• Execution Order Inside Step:
	1. Wake-from-Blank Swallow: If State.Screen = Blank and Event in Btn_A .. Btn_C, wake to Main, reset Last_Activity_Ms := Now, and return immediately without triggering navigation.
	2. Inactivity Timeouts (on Tick_1s): Return Device_Info -> Main after 15 s, Menus/Editors -> Main after 30 s (discarding uncommitted Edit_Buf changes), and Main -> Blank after 60 s.
	3. Fault Override Check: On Main, if Snap has any active fault whose Dismissed_Until timestamp has expired, transition automatically to Error_Alert. Any button on Error_Alert sets Dismissed_Until := Now + 60_000 for active faults and returns to Main.
	4. Screen Dispatch: Clean case State.Screen handling softkeys (A, B, C), direct Device_Info -> Device_Menu jump, and schedule validation (Start /= End).

Phase 3: Stateless Gfx_1bit Renderer (fountain_ui-render.ads/.adb, SPARK_Mode => On)

Separate pixel drawing completely from state transitions:
• generic with package Gfx is new Gfx_1bit (<>);
• procedure Render (State : UI_State; Snap : System_Snapshot);
• Fixed-Buffer Text Formatting: Use small stack-allocated String (1 .. 21) formatters (e.g., Format_Time, Format_Wind) instead of heap strings.
• Solid Inverted Selection: Highlight active menu rows and editor fields with Fill_Rect + inverted text rather than a 400 ms blink timer, so the OLED only updates when state actually changes.

Phase 4: Desktop Validation in ui_sim (ui_sim.adb)

Before touching hardware, plug Fountain_UI into your existing GTK4 ui_sim viewer:
• Add a 1 Hz timer or 't' key in ui_sim to fire Tick_1s events (verifying the 15s / 30s / 60s inactivity timeouts and 60s fault-mute expiry).
• Add a hotkey (e.g., 'f') in ui_sim to toggle fake faults (Fountain_1 Dry, Gate Offline) in System_Snapshot to verify Error_Alert preemption and dismissal.
• Run alr gnatprove on fountain_ui-* to prove zero array out-of-bounds or integer overflow issues.

Phase 5: RP2040 Core 1 Integration (node_hub)

Drop the proven Fountain_UI package straight into node_hub's Core 1 UI task:
• Debouncer (Button_Sampler): Pure record-based 25 ms debouncer (no static locals) that swaps Btn_A <-> Btn_C automatically when State.Flipped = True.
• Dirty-Only I2C Flush: Call Render (State, Snap) into SH1107_Driver, and call Flush only when Dirty_Count (Display) > 0 (plus Set_Blank / Set_Flip only on edge transitions).
• Protected Mailbox: Read System_Snapshot and push UI_Command through a single Ravenscar protected object—zero blocking calls into the radio driver.
Would you like to:
Start Phase 1 & 2 by drafting fountain_ui-types.ads and fountain_ui-sm.ads with SPARK_Mode => On contractsSketch out the exact 128×64 pixel coordinates for each screen in Phase 3 firstUpgrade ui_sim first to support Tick_1s and simulated fault injection
