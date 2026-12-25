# Task: Prove everything provable in the Fountain Ada driver crates

You are working in the `fountain_ada` repository: an Ada 2012/2022 distributed
yard/fountain control project for the Feather RP2040. The driver crates under
`crates/` follow a two-layer design: a pure, hardware-agnostic `*_Codec`
package holding all register maps, math, and framing, and a `*_Driver`
package that talks to hardware only through an abstract bus interface
(`I2C_Writer`, `I2C_Bus`, `Radio_Bus`). RP2040-specific adapters live in the
`*_rp2040` crates.

Your goal: **maximize the amount of code that is analyzed and proved by
GNATprove**, reaching zero unproved checks in every package where that is
achievable, and documenting precisely why anything remaining cannot be
proved. SPEC.md is stale — do not treat it as a source of truth. The code and
the per-crate READMEs are the source of truth.

## Toolchain and verification commands

Use Alire with GNAT and GNATprove installed. Per crate:

```sh
cd crates/<name>
alr build                                  # compile library
gnatprove -P <name>.gpr -j0 --level=2 --checks-as-errors=on --report=all
```

Self-tests are host executables:

```sh
cd crates/ds3231 && gnatmake -P tests/ds3231_selftest.gpr && ./tests/bin/ds3231_selftest
cd crates/sx1231 && gnatmake -P tests/sx1231_selftest.gpr && ./tests/bin/sx1231_selftest
```

(The `sh1107` proof harness lives in `crates/sh1107` — see its README; the
`gfx_1bit` proof harness is in `crates/gfx_1bit/proofs/`.)

## Current state of SPARK coverage

| Package | SPARK_Mode today | Goal |
|---|---|---|
| `sh1107` codec + driver (`crates/sh1107`) | On, fully proved (~125 checks) | Maintain at zero unproved |
| `gfx_1bit` | On, proof harness in `proofs/` | Maintain at zero unproved |
| `ds3231_codec` | On, proved | Maintain; strengthen functional posts |
| `ds3231_driver` | **Off** (spec and body) | **Bring to On and prove** |
| `sx1231_codec` | On, proved | Maintain; strengthen functional posts |
| `sx1231_driver` | **Off** (spec and body) | **Bring to On and prove** (bounded loops, see below) |
| `*_rp2040` adapters, `ui_sim` virtual panel, apps (`hello_usb`, `radio_rx`, `radio_tx`, `rtc_test`, `app_ui`, `bootloader`) | Off (HAL, volatile registers, GTK) | **Stay Off** — this is correct; just document why |

## Recent changes you must account for (verify first!)

`crates/sx1231/src/sx1231_driver.ads/.adb` was just edited **without a
compiler available**. First run a build and fix any compile errors you find
(likely candidates: name resolution, missing qualifiers). The intended new
semantics — documented in `crates/sx1231/README.md` under "Error handling" —
are:

1. `Operating_Mode` gained the literal `Unknown`. `Current_Mode = Unknown`
   means a bus failure made the true chip mode unknowable; the caller must
   call `Initialize` again.
2. `Status` always reports the root-cause (first) error; cleanup/recovery
   failures never mask it. In `Transmit`, a cleanup fault becomes
   `Err_SPI_Fault` only when the attempt itself succeeded (otherwise the
   attempt's error, e.g. `Err_Tx_Timeout`, is preserved and the cleanup
   fault shows up as `Current_Mode = Unknown`).
3. In `Receive`, corrupt length bytes and corrupt frames are recovered via
   Standby -> RX (`Recover_And_Restart_RX`), because the SX1231 only clears
   the FIFO and latched `PayloadReady` on a real mode transition out of RX.
   Recovery failure leaves `Current_Mode = Unknown` and keeps the root cause.

Make sure the code actually implements exactly this before proving anything.

## Ground rules

- **Never make a proof pass by weakening it.** No `pragma Suppress`, no
  `SPARK_Mode (Off)` on new code, no `pragma Assume`, no deleting or softening
  existing `Pre`/`Post` contracts. If a check cannot be proved, restructure
  the code (loop invariants, ghost functions, bounded counters) or, as a last
  resort, isolate the unprovable hardware interaction in a tiny clearly
  commented `SPARK_Mode (Off)` helper and document it in the proof status.
- Keep the public API stable. Additive changes only: new contracts, new ghost
  functions, new enum literals, new internal helpers. If you believe a
  breaking change is required, stop and record it in the final report
  instead of doing it.
- The core crates (`sh1107`, `ds3231`, `sx1231`, `gfx_1bit`) must remain free
  of HAL/BSP/RTOS dependencies and keep compiling on the host.
- The existing self-tests must keep passing at every step.
- Follow the existing contract style. The exemplars to imitate are
  `crates/sh1107/src/sh1107_driver.ads` (full `Global => null` contracts,
  quantified `Post` conditions, ghost functions, `Loop_Invariant` /
  `Loop_Variant` in the body) and `crates/ds3231/src/ds3231_codec.ads`.

### Ada pitfall present in this codebase's style

`Bus_Status` and `Status_Code` both have an `Ok` literal, so comparisons are
written `St = Bus_Status'(Ok)` / `Status_Code'(Ok)`. Because a non-overloadable
declaration hides ALL outer homographs, **never name a parameter, variable,
or local `Ok`** in any scope that also uses those qualified literals — it
would hide the enum literal and break name resolution. The existing code
carefully uses names like `Decode_Ok`, `Cleanup_Ok`, `Restore_Ok`. Keep that
convention.

## Phase 0 — Baseline

1. Build every crate and run both self-tests; fix any breakage from the
   recent sx1231_driver edits (see above) until everything is green.
2. Run `gnatprove` on each of the four core crates and record per-package
   counts (total checks, proved, unproved) in a new top-level
   `PROOF_STATUS.md`. This is the baseline you must never regress.

## Phase 1 — `DS3231_Driver` to `SPARK_Mode (On)`

`crates/ds3231/src/ds3231_driver.ads/.adb` is currently Off. It is loop-free,
so this should be straightforward:

1. Mirror the SH1107 pattern: add `Global => null` contract aspects to the
   abstract `I2C_Bus` operations (`Mem_Write`, `Mem_Read`), exactly like
   `SH1107_Driver.I2C_Writer.Write` does. Hardware side effects live outside
   SPARK's model; this is the established pattern in this repo.
2. Switch spec and body to `SPARK_Mode (On)` and prove. Add contracts:
   - `Read_Time`: `Status /= Ok -> Now = Default_Time` (both error paths
     already assign it), and on `Status = Ok` the `Date_Time` field subtype
     ranges hold (they do by subtype; state what adds value, e.g. via the
     codec's `Decode_Time_Registers` postcondition about
     `Day <= Days_In_Month (Year, Month)`).
   - `Set_Time`: `Status in Ok | Err_IO`.
   - `Check_Oscillator_Stopped`: `Status /= Ok -> not Stopped`.
   - `Init`: `Status /= Ok -> not OSF_Tripped`.
3. Run the ds3231 self-test afterwards.

## Phase 2 — `SX1231_Driver` to `SPARK_Mode (On)`

`crates/sx1231/src/sx1231_driver.ads/.adb` is Off and contains the hard part:
polling loops bounded by a wall-clock deadline via `Bus.Now_Ms`. SPARK cannot
prove termination of a loop whose exit condition depends on an uninterpreted
clock function, so:

1. Add `Global => null` contract aspects to the abstract `Radio_Bus`
   operations, mirroring the `I2C_Writer` pattern. Keep the existing
   `Pre'Class` on `SPI_Transfer`.
2. Give every polling loop a **provable iteration bound** in addition to the
   wall-clock deadline — mirroring the `Poll_Limit` pattern already used in
   `crates/sx1231_rp2040/src/rp2040_sx1231_bus.adb`. Introduce named
   constants in the driver body, e.g.:
   - `Mode_Ready_Poll_Limit : constant := 500;` (50 ms / 100 us polls)
   - `Tx_Done_Poll_Limit : constant := 1_000;` (100 ms / 100 us polls)
   - LBT loop: cap iterations at `LBT_Timeout_Ms * 10 + 1` (each iteration
     delays 100 us), computed once before the loop.
   Each loop gets an attempt counter, a `Loop_Variant (Decreases => ...)` and
   a `Loop_Invariant`; the `Now_Ms` deadline stays as the real-world guard,
   the iteration cap is the provable backstop (it can only fire earlier if
   the clock is broken). If the cap fires, report the same timeout status the
   deadline would have.
3. Then switch to `SPARK_Mode (On)` and add contracts. At minimum formalize
   the new error-handling contract from `crates/sx1231/README.md`:
   - `Initialize`: `Status = Ok -> Current_Mode (R) = RX and then
     Last_RSSI_dBm (R) = -127`; `Status /= Ok -> Current_Mode (R) = Unknown`.
   - `Transmit`: status/mode consistency — e.g. `Current_Mode (R) = RX` on
     normal completion; `Current_Mode (R) = Unknown` only possible after a
     bus fault; on `Err_Payload_Too_Big` and `Err_Channel_Busy` the radio is
     untouched: `Current_Mode (R) = Current_Mode (R)'Old`. Use `'Old` on the
     accessor functions (the type is limited private; `'Old` on function
     calls is the way to express this). Add ghost helpers if you need them.
   - `Receive`: `Status = Ok -> Payload_Len <= Max_Plain_Payload` (already
     by subtype) and dest/payload zeroed whenever `Status /= Ok`;
     `Current_Mode (R) in RX | Standby | Unknown` — derive the exact true
     statement from the code, don't guess: read `Restore_To_RX` and
     `Recover_And_Restart_RX` first.
   - `Is_Payload_Ready`: state it cannot change `R`'s mode.
   Consider whether preconditions such as `Pre => Current_Mode (R) /= TX`
   on `Receive` would be honest — but first check every caller
   (`radio_rx`, `radio_tx`, the self-test) so you do not break them; if a
   precondition would break a caller, record that in the report instead.

## Phase 3 — Strengthen the codec postconditions

Both codecs are proved, but several postconditions are weaker than the code
actually guarantees. Tighten them — the code should already satisfy the
stronger statements, and every proof must stay green:

- `SX1231_Codec.Decode_FIFO_Frame`: the `else` branch does not say why
  decoding failed. Strengthen to an exact characterization:
  `Ok = (Raw_Len >= 1 and then Natural (Raw_Len) <= Raw_Data'Length and then
  Natural (Raw_Len) - 1 <= Max_Len)` — i.e. the `Ok` flag is true exactly
  when the frame is well formed.
- `SX1231_Codec.Encode_FIFO_Frame`: add the exact success condition
  `Ok = (Payload'Length <= (if AES_Enabled then Max_AES_Payload else
  Max_Plain_Payload))` (the failure branch already states it; make it an
  equivalence).
- `DS3231_Codec.Encode_Time_Registers`: also state each register's exact BCD
  content in terms of `Target` (Second, Minute, Hour with bit 6 clear, Day
  of week = 1, Date, Month with century bit clear, Year mod 100).
- `DS3231_Codec.Decode_Time_Registers`: state `Valid` exactly, including the
  `Day <= Days_In_Month` condition and the 12-hour-bit rejection, so that
  `Valid` is true if and only if the register image is a valid 24-hour
  calendar time.
- `SH1107_Codec` / `SH1107_Driver`: already strong. Optional only: extend
  `Flush`'s postcondition to characterize the partial state after a
  mid-flush failure (pages below the failure point are clean, the rest keep
  their old dirty flags). If that turns into a multi-hour proof effort, skip
  it and note it.

## Phase 4 — Extend the host self-tests

`crates/sx1231/tests/sx1231_selftest.adb` has a `Fake_Bus` with a single
global `Fail_SPI` flag. Extend it with **targeted failure injection**, e.g.
`Fail_Writes_After : Natural := Natural'Last` (fail the Nth and subsequent
register writes), and add regression tests for the fixes described above:

1. TX attempt times out (`Auto_Packet_Sent = False`) AND the cleanup writes
   fail: expect `St = Err_Tx_Timeout` (root cause preserved) and
   `Current_Mode (R) = Unknown`.
2. `Receive` with FIFO length byte 0: expect `Err_Bad_Frame`, and verify the
   Fake_Bus saw the Standby (`16#04#`) write followed by the RX (`16#10#`)
   write — record a short mode-write history in `Fake_Bus` for this — and
   `Current_Mode (R) = RX`.
3. `Receive` succeeds but the final return-to-RX write fails: expect
   `Err_SPI_Fault` and `Current_Mode (R) = Unknown`.
4. Failed `Initialize` (SPI fault): `Current_Mode (R) = Unknown`.

Add equivalent error-path cases to `crates/ds3231/tests/ds3231_selftest.adb`
if the Phase 1 contracts are not already exercised there. All tests must
print PASS and exit 0.

## Phase 5 — Final proof run and documentation

1. Re-run `gnatprove --level=2 --checks-as-errors=on --report=all` on all four
   core crates. Target: **zero unproved checks** in `sh1107`, `gfx_1bit`,
   `ds3231` (codec AND driver), `sx1231` (codec AND driver). Use `--level=3`
   for individual stubborn checks if needed and note the runtime.
2. The `*_rp2040` adapter crates stay `SPARK_Mode (Off)` — volatile
   MMIO/HAL access is outside SPARK's model. Add one short paragraph to each
   adapter crate's README saying exactly that, and confirm every loop in
   those adapters is bounded (they use `Poll_Limit`; keep it that way).
3. Update each core crate's README with a "Proof status" section: SPARK mode
   per package, total checks, unproved count, GNATprove level used.
4. Finalize `PROOF_STATUS.md` at the repo root with a table:
   package | SPARK mode | total checks | unproved | notes.
5. Re-run all self-tests one last time. Also build `hello_usb`, `ui_sim`,
   `radio_rx`, `radio_tx`, `rtc_test` if their toolchains are available, to
   confirm nothing downstream broke.

## Definition of done

- [ ] All crates build; all self-tests pass on the host.
- [ ] `sh1107`, `gfx_1bit`, `ds3231_codec`, `ds3231_driver`, `sx1231_codec`,
      `sx1231_driver` are `SPARK_Mode (On)` with zero unproved checks, or
      each remaining unproved check is individually documented in
      `PROOF_STATUS.md` with the reason it cannot be proved.
- [ ] No `pragma Suppress`, no `pragma Assume`, no weakened contracts in the
      diff (verify with `git diff master -- '*.ads'` and check every removed
      or altered `Post` line).
- [ ] New regression tests cover the three fixed sx1231_driver behaviors
      (timeout+cleanup fault, corrupt-length FIFO recovery, restore fault).
- [ ] READMEs and `PROOF_STATUS.md` are updated and accurate.

Work crate by crate, proving after each step, and keep commits scoped to one
phase each so any regression can be bisected.
