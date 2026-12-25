# Proof status

GNATprove level 2 (`--level=2 --checks-as-errors=on --report=all -j0`) was run
on all four core crates. The proof configuration in each crate project uses a
30 s timeout.

| Package | SPARK mode | Total checks | Unproved | Notes |
| --- | --- | --- | --- | --- |
| `SH1107_Codec` | On | 24 | 0 | Pure codec: geometry, commands, init sequence, bit reversal. |
| `SH1107_Driver` | On | 101 | 0 | `Global => null` on `I2C_Writer.Write`; dirty-page and mirror invariants. |
| `Gfx_1bit` (128x64 instantiation) | On | 51 | 0 | Proof harness in `crates/gfx_1bit/proofs/`. |
| `DS3231_Codec` | On | 110 | 0 | Postconditions now give exact register encoding and exact `Valid` decode characterization (BCD, 12-hour rejection, weekday 1 .. 7, calendar `Days_In_Month`). |
| `DS3231_Driver` | On | 16 | 0 | `Global => null` on `I2C_Bus`; proved error-path postconditions for `Read_Time`, `Set_Time`, `Check_Oscillator_Stopped`, and `Init`. |
| `SX1231_Codec` | On | 91 | 0 | Postconditions give exact `Ok` characterization for `Encode_FIFO_Frame` and `Decode_FIFO_Frame`. |
| `SX1231_Driver` | On | 201 | 0 | `Global => null` on `Radio_Bus`; bounded polling loops with `Loop_Variant`/`Loop_Invariant`; root-cause status and `Unknown` mode postconditions; dead-bus readiness check reports `Err_SPI_Fault`. The public `Is_Payload_Ready` wrapper is the documented exception described below. |
| `SX1231_Driver.Is_Payload_Ready` wrapper | Off | 0 | 0 | SPARK forbids `in out` parameters on functions, and the public API is kept stable. The wrapper only calls the proved `Poll_Payload_Ready` helper and never changes `R`. Its postcondition is preserved for documentation. |
| Crate total: `sh1107` | On | 125 | 0 | |
| Crate total: `gfx_1bit` | On | 51 | 0 | |
| Crate total: `ds3231` | On | 126 | 0 | |
| Crate total: `sx1231` | On | 292 | 0 | |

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

## Intentionally SPARK_Mode (Off) code

The `*_rp2040` adapter crates access volatile RP2040 registers and HAL
peripherals, which are outside SPARK's model. They stay `SPARK_Mode (Off)` and
all their loops are bounded by `Poll_Limit` or array ranges. The `ui_sim`
virtual panel and the firmware applications also stay off; they depend on
HAL/RTOS, volatile registers, or GTK.

The `Global => null` contracts on the abstract bus operations (`I2C_Writer`,
`I2C_Bus`, `Radio_Bus`) are assumed contracts. SPARK never verifies them
against the `SPARK_Mode (Off)` implementations (the RP2040 adapters, the
`ui_sim` virtual panel, and the self-test `Fake_Bus`). Those implementations
are part of the trusted computing base.

## Self-tests

- `crates/ds3231` self-test: passes, including error-path checks for failed
  `Check_Oscillator_Stopped` and `Init` reads, and rejection of weekday 0
  and weekday 8.
- `crates/sx1231` self-test: passes, including regression tests for:
  1. TX timeout with failed cleanup writes (root cause preserved, mode
     `Unknown`);
  2. corrupt FIFO length recovery through Standby then RX (mode-write history
     verified);
  3. successful decode with failed final return-to-RX write (`Err_SPI_Fault`,
     mode `Unknown`, outputs cleared);
  4. failed `Initialize` SPI fault leaving mode `Unknown`;
  5. dead SPI bus while checking Receive readiness returns `Err_SPI_Fault`,
     leaves mode `RX`, and zeroes the outputs.
