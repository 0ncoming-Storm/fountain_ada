# sx1231

Hardware-agnostic, SPARK-proved driver and codec for the Semtech SX1231H /
HopeRF RFM69HCW 915 MHz transceiver.

The crate has two layers:

- **`SX1231_Codec`** (`SPARK_Mode => On`): register map, 24-bit frequency
  math, PA truth tables, RSSI conversion, and variable-length FIFO frame
  encode/decode. All checks are proved with GNATprove.
- **`SX1231_Driver`** (`SPARK_Mode => On`): reset, chip ID check, 915 MHz
  GFSK setup, listen-before-talk, transmit with automatic +20 dBm PA boost and
  unconditional cleanup, and FIFO-drain receive over the abstract `Radio_Bus`
  interface. Polling loops have proved iteration backstops
  (`Mode_Ready_Poll_Limit = 500`, `Tx_Done_Poll_Limit = 1_000`, and an LBT
  cap of `LBT_Timeout_Ms * 10 + 1`) in addition to the wall-clock deadline.
  The public `Is_Payload_Ready` function keeps its in-out signature and is a
  thin `SPARK_Mode (Off)` wrapper around the proved `Poll_Payload_Ready`
  helper, because SPARK forbids in-out function parameters.

The crate has zero BSP, RTOS, or HAL dependencies.

## Registers and framing

- `Reg_Version` (`0x10`) must read `0x24` on SX1231H silicon.
- `Frequency_To_Frf (915_000_000)` returns `(0xE4, 0xC0, 0x00)`.
- FIFO frame format: `[Length | Dest_Addr | Payload]`, where `Length` counts
  `Dest_Addr` plus payload bytes.
- Plain payload limit is 62 bytes. With AES enabled the limit is 48 bytes
  (datasheet Section 5.5.5.2).
- `Compute_PA_Config` uses PA_BOOST for RFM69HCW modules. At 18 .. 20 dBm it
  returns `Ocp_Reg = 0x0F`, `Test_Pa1 = 0x5D`, and `Test_Pa2 = 0x7C`; lower
  powers use `0x1A`, `0x55`, and `0x70`.

## Radio configuration and AES

`Initialize` writes the 915 MHz GFSK packet configuration. One value is a
deliberate manual setting: the preamble length is 8 bytes
(`Reg_Preamble_Msb = 0x00`, `Reg_Preamble_Lsb = 0x08`). Keep this value as-is;
do not revert it to the shorter default.

`Radio_Config` includes `AES_Enabled` (default `False`) and `AES_Key` (the
128-bit `AES_128_Key`, default all-zero). AES support works as follows:

- `Set_AES_Key (R, Bus, Key, Status)` writes the key registers. Its contract:
  on `Status = Ok` the radio mode is unchanged; on a bus failure
  `Status = Err_SPI_Fault` and `Current_Mode` becomes `Unknown`, so
  `Initialize` must be called again. `Status` is only `Ok` or
  `Err_SPI_Fault`.
- `Initialize` reloads the key from `Config.AES_Key` on every call whenever
  `Config.AES_Enabled` is set, because the chip loses the key registers on
  reset.
- Caution: enabling `AES_Enabled` with the default all-zero `AES_Key`
  encrypts with an all-zero key. Callers must supply a real key before
  enabling AES.

## Usage

Implement `SX1231_Driver.Radio_Bus` for your platform, then create a `Radio`
and call the driver:

```ada
with SX1231_Codec;
with SX1231_Driver; use SX1231_Driver;

procedure Example is
   type My_Bus is new Radio_Bus with null record;

   overriding procedure SPI_Transfer
     (Bus     : in out My_Bus;
      Tx_Data : SX1231_Codec.Byte_Array;
      Rx_Data : out SX1231_Codec.Byte_Array;
      Status  : out Bus_Status)
   is
   begin
      Rx_Data := (others => 0);
      Status := Bus_Status.Ok;
   end SPI_Transfer;

   overriding procedure Set_Reset
     (Bus : in out My_Bus; Active : Boolean) is
   begin
      null;
   end Set_Reset;

   overriding function Read_DIO0 (Bus : My_Bus) return Boolean is
     (False);

   overriding procedure Delay_Us
     (Bus : in out My_Bus; Us : Positive) is
   begin
      null;
   end Delay_Us;

   overriding function Now_Ms (Bus : My_Bus) return SX1231_Codec.U64 is
     (0);

   Bus     : My_Bus;
   R       : Radio;
   St      : Status_Code;
   Payload : constant SX1231_Codec.Byte_Array := (1 => 16#42#);
begin
   Initialize (R, Bus, (others => <>), St);
   if St = Ok then
      Transmit (R, Bus, 16#FF#, Payload, St);
   end if;
end Example;
```

`Transmit` checks the RSSI first while in RX, switches to standby, writes the
frame to FIFO in one burst, enters TX, and polls DIO0 or the `PacketSent` IRQ
bit for up to 100 ms. It always reverts `Reg_Test_Pa1`, `Reg_Test_Pa2`,
`Reg_Ocp`, and `Reg_Dio_Mapping_1`, then returns the radio to RX, even on a
timeout or SPI fault.

`Receive` reads RSSI and one FIFO length byte, validates the length, burst
reads the frame, decodes it, and leaves the radio in RX so additional queued
frames stay ready. Malformed lengths return `Err_Bad_Frame` without raising
`Constraint_Error`.

## Error handling

- `Status` always reports the first (root-cause) error of an operation. A
  later cleanup or recovery failure never masks it.
- If a bus failure makes it impossible to return the radio to RX, the new
  `Unknown` literal of `Operating_Mode` is reported by `Current_Mode`.
  Call `Initialize` again whenever `Current_Mode` returns `Unknown`.
- In `Transmit`, a cleanup fault only becomes `Err_SPI_Fault` when the TX
  attempt itself succeeded; otherwise the attempt's own error (for example
  `Err_Tx_Timeout`) is preserved and the cleanup fault is visible as
  `Current_Mode = Unknown`.
- In `Receive`, a corrupt length byte or corrupt frame is recovered by
  passing through Standby before re-entering RX. The SX1231 only clears the
  FIFO and the latched `PayloadReady` flag on a real mode transition out of
  RX, so simply rewriting the RX mode byte would leave `PayloadReady` set
  and livelock a polled receive loop on the same garbage frame.
- In `Receive`, no packet ready returns `Err_Bad_Frame`; a bus failure while
  checking readiness returns `Err_SPI_Fault`. When decode succeeded but the
  final return-to-RX write fails (`Status = Err_SPI_Fault`), the received
  frame is discarded and the outputs are zeroed by contract.

## Build, proof, and self-test

```sh
cd crates/sx1231
alr build
gnatprove -P sx1231.gpr -j1
gnatmake -P tests/sx1231_selftest.gpr
./tests/bin/sx1231_selftest
```

An RP2040 HAL SPI adapter is available in the companion crate `sx1231_rp2040`.

## Proof status

| Package | SPARK mode | Total checks | Unproved | Notes |
| --- | --- | --- | --- | --- |
| `SX1231_Codec` | On | 91 | 0 | Exact frame encode/decode success characterizations. |
| `SX1231_Driver` | On | 208 | 0 | `Global => null` bus contracts; bounded polling loops with variants; root-cause status and `Unknown` mode postconditions; dead-bus readiness check reports `Err_SPI_Fault`; `Set_AES_Key` contract and AES key reload in `Initialize`. |
| `Is_Payload_Ready` wrapper | Off | 0 | 0 | Documented exception: SPARK forbids in-out function parameters; wrapper only calls proved `Poll_Payload_Ready` and never changes `R`. |
| Crate total | On | 299 | 0 | GNATprove level 2 (project default), 30 s timeout. |

## License

MIT. See `LICENSE`.
