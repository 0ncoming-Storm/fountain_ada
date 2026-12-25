# rp2040_i2c1_bus

Shared RP2040 HAL I2C1 adapter for the `sh1107` OLED driver and the `ds3231`
RTC driver. It implements both `SH1107_Driver.I2C_Writer` and
`DS3231_Driver.I2C_Bus` with one bus object and one `Configure_Bus` call.

## Pins and addresses

- I2C1 on the Feather RP2040: SDA = GPIO2, SCL = GPIO3.
- SH1107 OLED FeatherWing: 7-bit address `0x3C`. The HAL address includes
  the R/W bit, so this crate uses `0x3C * 2 = 0x78`.
- DS3231 RTC FeatherWing: 7-bit address `0x68`. The HAL address includes
  the R/W bit, so this crate uses `0x68 * 2 = 0xD0`.
- The shared bus runs at 100 kHz or 400 kHz (`I2C1_Baudrate`). 400 kHz is
  the cap because the DS3231 is fast-mode-only up to 400 kHz, even though
  the SH1107 supports faster clocks.

## Usage

Create one adapter object, call `Configure_Bus` once, then pass it to both
drivers:

```ada
with RP.Device;
with RP2040_I2C1_Bus;
with SH1107_Driver;
with DS3231_Driver;

procedure Example is
   Display : SH1107_Driver.Display;
   I2C_Bus : aliased RP2040_I2C1_Bus.I2C1_Bus
     (RP.Device.I2CM_1'Access);
   St      : SH1107_Driver.Write_Status;
   OSF     : Boolean;
   RSt     : DS3231_Driver.IO_Status;
begin
   RP2040_I2C1_Bus.Configure_Bus (I2C_Bus, 400_000);
   SH1107_Driver.Init (Display, I2C_Bus, St);
   DS3231_Driver.Init (I2C_Bus, OSF, RSt);
end Example;
```

`Set_Baudrate` changes the shared bus speed at runtime (100 kHz or
400 kHz). `Configure_Bus` checks that the port is I2C1 and configures
GPIO2/3 once, so OLED and RTC code never reconfigure each other's bus.

This single adapter object is the intended future synchronization point
for an I2C1 mutex under the planned RTOS. The mutex is not implemented in
this round.

## SPARK status

This adapter stays at `SPARK_Mode (Off)` like the other `*_rp2040`
adapters: it accesses RP2040 HAL peripherals, which are outside SPARK's
model. Its loops iterate over `Data'Range`, and each HAL transfer is bounded
by a 50 ms timeout.

## License

MIT. See `LICENSE`.
