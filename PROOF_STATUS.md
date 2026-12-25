# Proof status

GNATprove level 2 (`--level=2 --checks-as-errors=on --report=all -j0`) was run
on all four core crates. The proof configuration in each crate project uses a
30 s timeout.

| Package | SPARK mode | Total checks | Unproved | Notes |
| --- | --- | --- | --- | --- |
| `SH1107_Codec` | On | 24 | 0 | Pure codec: geometry, commands, init sequence, bit reversal. |
| `SH1107_Driver` | On | 101 | 0 | `Global => null` on `I2C_Writer.Write`; dirty-page and mirror invariants. |
| `Gfx_1bit` (128x64 instantiation) | On | 51 | 0 | Proof harness in `crates/gfx_1bit/proofs/`. |
| `DS3231_Codec` | On | 106 | 0 | Postconditions now give exact register encoding and exact `Valid` decode characterization (BCD, 12-hour rejection, calendar `Days_In_Month`). |
| `DS3231_Driver` | On | 16 | 0 | `Global => null` on `I2C_Bus`; proved error-path postconditions for `Read_Time`, `Set_Time`, `Check_Oscillator_Stopped`, and `Init`. |
| `SX1231_Codec` | On | 91 | 0 | Postconditions give exact `Ok` characterization for `Encode_FIFO_Frame` and `Decode_FIFO_Frame`. |
| `SX1231_Driver` | On | 200 | 0 | `Global => null` on `Radio_Bus`; bounded polling loops with `Loop_Variant`/`Loop_Invariant`; root-cause status and `Unknown` mode postconditions. The public `Is_Payload_Ready` wrapper is the documented exception described below. |
| `SX1231_Driver.Is_Payload_Ready` wrapper | Off | 0 | 0 | SPARK forbids `in out` parameters on functions, and the public API is kept stable. The wrapper only calls the proved `Poll_Payload_Ready` helper and never changes `R`. Its postcondition is preserved for documentation. |
| Crate total: `sh1107` | On | 125 | 0 | |
| Crate total: `gfx_1bit` | On | 51 | 0 | |
| Crate total: `ds3231` | On | 122 | 0 | |
| Crate total: `sx1231` | On | 291 | 0 | |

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
- `Step_Read` in `Initialize` is a procedure instead of a function because
  SPARK forbids functions that modify an outer `Bus` global.
- `Transmit` and `Receive` use `Pre'Class` for their preconditions because the
  `Radio_Bus'Class` parameter makes them dispatching operations. The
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

## Self-tests

- `crates/ds3231` self-test: passes, including new error-path checks for failed
  `Check_Oscillator_Stopped` and `Init` reads.
- `crates/sx1231` self-test: passes, including regression tests for:
  1. TX timeout with failed cleanup writes (root cause preserved, mode
     `Unknown`);
  2. corrupt FIFO length recovery through Standby then RX (mode-write history
     verified);
  3. successful decode with failed final return-to-RX write (`Err_SPI_Fault`,
     mode `Unknown`, outputs cleared);
  4. failed `Initialize` SPI fault leaving mode `Unknown`.
