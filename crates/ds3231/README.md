# ds3231

Hardware-agnostic, SPARK-proved driver for the DS3231 real-time clock
(for example the Adafruit DS3231 RTC FeatherWing).

The crate has two layers:

- **`DS3231_Codec`** (`SPARK_Mode => On`): register map, bitmasks, BCD
  conversions, seven-byte time frame encoding and validation, 12-hour to
  24-hour conversion, and oscillator-stop flag helpers. All checks are
  proved with GNATprove.
- **`DS3231_Driver`** (`SPARK_Mode => On`): `Read_Time`, `Set_Time`,
  `Check_Oscillator_Stopped`, and `Init` over the abstract `I2C_Bus`
  interface, with `Global => null` bus contracts and proved error-path
  postconditions.

The crate has zero BSP, RTOS, or HAL dependencies.

## Registers and time format

- I2C 7-bit address: `0x68` (`16#68#`).
- `0x00` seconds, `0x01` minutes, `0x02` hours, `0x03` day, `0x04` date,
  `0x05` month, `0x06` year.
- `0x0E` control, `0x0F` status (bit 7 is `OSF`, bits 1:0 are `A2F`/`A1F`),
  `0x11` temperature MSB.

The codec uses 24-hour mode and clears bit 6 of the hours register. The day
register (`0x03`) is written as 1. `Decode_Time_Registers` masks unused
register bits, including the month century bit, and rejects invalid BCD
nibbles, 12-hour mode, out-of-range time fields, and invalid calendar
dates such as Feb 30 or Apr 31. Leap years are handled for 2000 .. 2099.
On failure it returns a safe default `Date_Time` with `Valid = False`.

`Init` converts a 12-hour hours register to 24-hour BCD, falling back to
`00` for malformed values. `Clear_OSF_Bit` clears `OSF` and writes `1` to
`A1F` and `A2F`, so a read-modify-write does not clear pending alarm flags.

## Usage

Implement `DS3231_Driver.I2C_Bus` for your platform, then call the driver:

```ada
with DS3231_Codec;
with DS3231_Driver; use DS3231_Driver;

procedure Example is
   type My_Bus is new I2C_Bus with null record;

   overriding procedure Mem_Write
     (Bus      : in out My_Bus;
      Reg_Addr : DS3231_Codec.U8;
      Data     : DS3231_Codec.Byte_Array;
      Status   : out IO_Status)
   is
   begin
      Status := Ok;
   end Mem_Write;

   overriding procedure Mem_Read
     (Bus      : in out My_Bus;
      Reg_Addr : DS3231_Codec.U8;
      Data     : out DS3231_Codec.Byte_Array;
      Status   : out IO_Status)
   is
   begin
      Data := (others => 0);
      Status := Ok;
   end Mem_Read;

   Bus     : My_Bus;
   Now     : DS3231_Codec.Date_Time;
   OSF     : Boolean;
   Stopped : Boolean;
   St      : IO_Status;
begin
   Init (Bus, OSF, St);
   if St = Ok and then not OSF then
      Read_Time (Bus, Now, St);
   end if;
   Check_Oscillator_Stopped (Bus, Stopped, St);
end Example;
```

## Build and proof

```sh
cd crates/ds3231
alr build
gnatprove -P ds3231.gpr -j1
```

The self-test uses a fake `I2C_Bus` and runs on the host:

```sh
gnatmake -P tests/ds3231_selftest.gpr
./tests/bin/ds3231_selftest
```

An RP2040 HAL implementation is available in the companion crate
`ds3231_rp2040`.

## Proof status

| Package | SPARK mode | Total checks | Unproved | Notes |
| --- | --- | --- | --- | --- |
| `DS3231_Codec` | On | 110 | 0 | Exact register encoding and exact `Valid` decode characterization. |
| `DS3231_Driver` | On | 16 | 0 | Error-path postconditions: default time, stopped/OSF flags, status domain. |
| Crate total | On | 126 | 0 | GNATprove level 2 (project default), 30 s timeout. |

## License

MIT. See `LICENSE`.
