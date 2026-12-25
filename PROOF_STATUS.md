# Proof status

GNATprove level 2 (`--level=2 --checks-as-errors=on --report=all -j0`) was run
on all core crates. The proof configuration in each crate project uses a
30 s timeout.

Drivers now live in their standalone repositories at
`~/Projects/fountain_drivers/*` (`sh1107_driver`, `ds3231`, `gfx_1bit`,
`sx1231`, `sx1231_net`, `sx1231_rp2040`, `rp2040_i2c1_bus`,
`rp2040_app_boot`). `crates/` has been removed from this monorepo and the apps
path-pin the sibling driver repos. Counts below are from the standalone repos:
`sx1231` 300 checks (was 299), `sx1231_net` 254 checks in the canonical run
with its `sx1231` dependency (was 243; 554 total with `sx1231`'s 300, was 542),
0 unproved. `sx1231_net` host-build status: standalone host `alr build` now
**passes** (the earlier `E0003` early-call-region failure in `SX1231_Link` is
fixed by keeping both `Ada.Unchecked_Conversion` instantiations in the
`SPARK_Mode (Off)` `Conv_Pkg` spec); its self-test passes all 22 scenarios.

| Package | SPARK mode | Total checks | Unproved | Notes |
| --- | --- | --- | --- | --- |
| `SH1107_Codec` | On | 24 | 0 | Pure codec: geometry, commands, init sequence, bit reversal. |
| `SH1107_Driver` | On | 101 | 0 | `Global => null` on `I2C_Writer.Write`; dirty-page and mirror invariants. |
| `Gfx_1bit` (128x64 instantiation) | On | 51 | 0 | Proof harness in `crates/gfx_1bit/proofs/`. |
| `DS3231_Codec` | On | 110 | 0 | Postconditions now give exact register encoding and exact `Valid` decode characterization (BCD, 12-hour rejection, weekday 1 .. 7, calendar `Days_In_Month`). |
| `DS3231_Driver` | On | 16 | 0 | `Global => null` on `I2C_Bus`; proved error-path postconditions for `Read_Time`, `Set_Time`, `Check_Oscillator_Stopped`, and `Init`. |
| `SX1231_Codec` | On | 91 | 0 | Postconditions give exact `Ok` characterization for `Encode_FIFO_Frame` and `Decode_FIFO_Frame`. |
| `SX1231_Driver` | On | 209 | 0 | `Global => null` on `Radio_Bus`; bounded polling loops with `Loop_Variant`/`Loop_Invariant`; root-cause status and `Unknown` mode postconditions; dead-bus readiness check reports `Err_SPI_Fault`; FIFO-clear on TX; `Err_No_Packet` for no-packet receive; `Set_AES_Key` contract and AES key reload in `Initialize`. The public `Is_Payload_Ready` wrapper is the documented exception described below. |
| `SX1231_Driver.Is_Payload_Ready` wrapper | Off | 0 | 0 | SPARK forbids `in out` parameters on functions, and the public API is kept stable. The wrapper only calls the proved `Poll_Payload_Ready` helper and never changes `R`. Its postcondition is preserved for documentation. |
| `SX1231_Net` | On | 62 | 0 | Polled link engine: sender/receiver state machine, 4-byte header with Session byte, 4-slot receive ring invariant with per-slot RSSI, `Outstanding_Sends <= 1` ghost invariant, fault/`Reinitialize` contracts, loop invariants and variants. |
| `SX1231_Net.Frame_Codec` | On | 64 | 0 | Exact wire encode/decode success characterizations with Session byte; reserved Ctrl bits rejected and ACK frames with payload rejected. |
| `SX1231_Net.Dedupe` | On | 42 | 0 | Peer table invariant keyed by `(Src, Session)`; separate `Is_Duplicate` query and `Record_Peer` update; duplicate leaves table unchanged; new frame records `(Src, Session, Seq)`. |
| `SX1231_Net.SX1231_Link` | On | 17 | 0 | Adapter status mapping including explicit `Err_No_Packet -> Rx_Empty`, bounded conversion loops, membership in `Link_Radio`, RSSI forwarding. |
| `SX1231_Link` `Conv_Pkg` / `Glue` | Off | 0 | 0 | Documented TCB glue: address-to-pointer conversion and `SX1231_Driver` calls. |
| Crate total: `sh1107_driver` | On | 125 | 0 | |
| Crate total: `gfx_1bit` | On | 51 | 0 | |
| Crate total: `ds3231` | On | 126 | 0 | |
| Crate total: `sx1231` | On | 300 | 0 | Sum of `SX1231_Codec` (91) and `SX1231_Driver` (209). |
| Crate total: `sx1231_net` | On | 185 | 0 | Sum of the four `sx1231_net` package rows (proved proof checks per unit). The canonical run on `sx1231_net.gpr` also proves the `sx1231` dependency (300 checks) and totals 554 checks (254 from `sx1231_net` including flow/dependency checks), 0 unproved; was 542 before the session byte. |

Counting method: each row counts every passed check reported per unit (flow
checks plus proof checks); the crate total is the sum of its package rows.

## Proof-supporting code changes

- `DS3231_Driver` was switched from `SPARK_Mode (Off)` to `SPARK_Mode (On)`.
  `I2C_Bus` operations now carry `Global => null`, and the loop-free driver is
  proved at level 2.
- `SX1231_Driver` was switched from `SPARK_Mode (Off)` to `SPARK_Mode (On)`.
  `Radio_Bus` operations carry `Global => null` while keeping the existing
  `Pre'Class` on `SPI_Transfer`. Each polling loop has a bounded attempt
  counter with `Loop_Invariant` and `Loop_Variant`:
  - mode-ready polling: `Mode_Ready_Poll_Limit = 500`;
  - TX completion polling: `Tx_Done_Poll_Limit = 1_000`;
  - LBT polling: iterations capped at `LBT_Timeout_Ms * 10 + 1`, clamped at
    `Natural'Last` to avoid overflow on extreme configuration values.
- `Receive` zeroes `Dest_Addr`, `Payload`, and `Payload_Len` on a failed final
  return-to-RX write so the error contract holds on every failure path.
- `Receive` checks readiness inline instead of calling `Poll_Payload_Ready`,
  so a bus failure while reading the IRQ flags returns `Err_SPI_Fault` rather
  than `Err_Bad_Frame`. `Poll_Payload_Ready` and the public `Is_Payload_Ready`
  are unchanged.
- `DS3231_Codec.Decode_Time_Registers` now rejects a day-of-week outside
  1 .. 7, matching the datasheet, and its exact `Valid` postcondition and the
  self-test were updated to match.
- `Step_Read` in `Initialize` is a procedure instead of a function because
  SPARK forbids functions that modify an outer `Bus` global.
- `Transmit` and `Receive` use `Pre'Class` for their preconditions because
  they are primitive operations of the tagged type `Radio`. The
  `Current_Mode (R)` and `Last_RSSI_dBm (R)` accessors are used with `'Old` in
  postconditions; `pragma Unevaluated_Use_Of_Old (Allow)` makes the Ada rule
  for `'Old` inside conditional postconditions legal. It does not weaken any
  proof check.
- No `pragma Suppress`, no `pragma Assume`, and no weakened existing
  preconditions or postconditions were added.
- `SX1231_Net` adds a `Ghost` sender model `Outstanding_Sends` proved to stay
  at most 1, a `Link_Invariant` postcondition on every public operation, and
  `Pre'Class` on the `Link` operations. `SX1231_Net.SX1231_Link` exposes the
  full `Adapter` record and keeps both address conversions (`To_Address` and
  `Conv`) inside the `SPARK_Mode (Off)` `Conv_Pkg` package spec; this avoids
  GNAT's `E0003` early-call-region error for a private extension of a limited
  interface and for generic instantiations anywhere in the package body.
  The driver call glue `Glue` is declared `SPARK_Mode (On)` with
  `Global => null` contracts and its body stays `SPARK_Mode (Off)` at the end
  of the body with no generic instantiations. The standalone host `alr build`
  now passes.

## Intentionally SPARK_Mode (Off) code

The `*_rp2040` adapter crates and the shared `rp2040_i2c1_bus` bus adapter
access volatile RP2040 registers and HAL peripherals, which are outside
SPARK's model. They stay `SPARK_Mode (Off)` and all their loops are bounded by
`Poll_Limit` or array ranges. The `ui_sim`
virtual panel and the firmware applications also stay off; they depend on
HAL/RTOS, volatile registers, or GTK. The `SX1231_Net.SX1231_Link` `Conv_Pkg`
and `Glue` units stay off for the address-to-pointer conversion and driver
calls described above; all other `sx1231_net` units are `SPARK_Mode (On)`.

The `Global => null` contracts on the abstract bus operations (`I2C_Writer`,
`I2C_Bus`, `Radio_Bus`) are assumed contracts. SPARK never verifies them
against the `SPARK_Mode (Off)` implementations (the RP2040 adapters, the
`ui_sim` virtual panel, and the self-test `Fake_Bus`). Those implementations
are part of the trusted computing base.

The `Global => null` contracts on `SX1231_Net.Link_Radio` (`Send_Frame`,
`Recv_Frame` with per-frame `Rssi_dBm`, `Now_Ms`) are assumed contracts as
well. No implementation is
proved, including the self-test `Fake_Radio`. In `SX1231_Net.SX1231_Link`, the
`Conv_Pkg` subpackage and the `Glue` package body are `SPARK_Mode (Off)`
because they convert a stored bus address to an access-to-class-wide object
and call the `SPARK_Mode (On)` `SX1231_Driver`; they are part of the trusted
computing base. The adapter's `SPARK_Mode (On)` subprograms are proved.

## Self-tests

- `~/Projects/fountain_drivers/ds3231` self-test: passes, including error-path
  checks for failed `Check_Oscillator_Stopped` and `Init` reads, and rejection
  of weekday 0 and weekday 8.
- `~/Projects/fountain_drivers/sx1231` self-test: passes, including regression
  tests for:
  1. TX timeout with failed cleanup writes (root cause preserved, mode
     `Unknown`);
  2. corrupt FIFO length recovery through Standby then RX (mode-write history
     verified);
  3. successful decode with failed final return-to-RX write (`Err_SPI_Fault`,
     mode `Unknown`, outputs cleared);
  4. failed `Initialize` SPI fault leaving mode `Unknown`;
  5. dead SPI bus while checking Receive readiness returns `Err_SPI_Fault`,
     leaves mode `RX`, and zeroes the outputs;
  6. no packet ready returns `Err_No_Packet` and leaves mode `RX`;
  7. TX attempt clears the FIFO before the burst write (8 attempt writes
     before cleanup).
- `~/Projects/fountain_drivers/sx1231_net` self-test: passes all 22 scenarios
  (`frame codec` with Session byte, `dedupe` including same-src/different-
  session Seq 0, `clean delivery`, `data drop retry`, `ack drop duplicate`,
  `all attempts dropped`, `channel busy`, `radio fault recover`, `broadcast
  data`, `sequence wraparound`, `dedupe window`, `peer eviction`, `late ack
  ignored`, `rx ring fifo`, `rx ring full`, `busy submit`, `too long`, `wrong
  dest`, `wrong ack src and seq`, `mixed busy and sent`, `session reboot`
  delivering Seq 0 after a re-Configure with a new session and then
  deduping it, `rssi association`) and prints `SELFTEST OK`.
