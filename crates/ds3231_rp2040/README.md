# ds3231_rp2040

> **Shared I2C1 bus:** for boards where the OLED and RTC FeatherWings share
> I2C1, prefer the `rp2040_i2c1_bus` crate. Calling both `Configure_Bus`
> routines reconfigures the same peripheral and fights over the baudrate.

RP2040 HAL I2C adapter for the `ds3231` driver crate. It implements
`DS3231_Driver.I2C_Bus` over `RP.I2C_Master` on I2C1.

This crate targets RP2040 firmware built with `arm-eabi` and `rp2040_hal`.
The codec and driver stay in the hardware-agnostic `ds3231` crate.

## Dependencies

- `ds3231 ~0.1.0` (pinned to `../ds3231`)
- `rp2040_hal ^3.0.0-alpha2` (pinned to the upstream `3.x` branch)
- `light_tasking_rp2040 ^16.1.0`

## Feather RP2040 + DS3231 RTC FeatherWing pinout

- I2C bus: I2C1 on the Feather RP2040
  - SDA = GPIO2
  - SCL = GPIO3
- RTC address: 7-bit `0x68`. The RP2040 HAL `HAL.I2C.I2C_Address` value
  includes the R/W bit, so this crate passes `0x68 * 2 = 0xD0` to
  `Mem_Read` and `Mem_Write`.

## API

- `DS3231_Baudrate`: constrained subtype for `100_000` or `400_000`.
  Other bus speeds fail at compile time.
- `RP2040_Bus (Port : access RP.I2C_Master.I2C_Master_Port)`: derived type
  that implements `DS3231_Driver.I2C_Bus`.
- `Configure_Bus (Bus, Baudrate := 400_000)`: checks that the bus uses
  I2C1, configures GPIO2 and GPIO3 as I2C with pull-ups, and sets the bus
  speed through `Set_Baudrate`.
- `Set_Baudrate (Bus, Baudrate := 400_000)`: changes the clock on the
  `Bus.Port` I2C master (100 kHz or 400 kHz).
- `Mem_Write` / `Mem_Read`: transfer a register burst with a 50 ms timeout
  so a disconnected FeatherWing never blocks the caller.

## SPARK status

This adapter stays at `SPARK_Mode (Off)`: it accesses the RP2040 HAL I2C and
GPIO peripherals, which are outside SPARK's model. It has no unbounded loops;
every loop iterates over `Data'Range`, and each HAL transfer is bounded by a
50 ms timeout.

## License

MIT. See `LICENSE`.
