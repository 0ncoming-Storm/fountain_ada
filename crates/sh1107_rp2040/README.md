# sh1107_rp2040

> **Shared I2C1 bus:** for boards where the OLED and RTC FeatherWings share
> I2C1, prefer the `rp2040_i2c1_bus` crate. Calling both `Configure_Bus`
> routines reconfigures the same peripheral and fights over the baudrate.

RP2040 HAL I2C adapter for the `sh1107` driver crate. It implements
`SH1107_Driver.I2C_Writer` and connects the display driver to
`RP.I2C_Master` on I2C1.

This crate targets RP2040 firmware built with `arm-eabi` and `rp2040_hal`.
The codec and driver stay in the hardware-agnostic `sh1107` crate.

## Dependencies

- `sh1107 ~0.1.0`
- `rp2040_hal ^3.0.0-alpha2` (development uses the `3.x` branch pin)

`rp2040_hal` 3.x is currently consumed from the upstream `3.x` branch. Add this
pin in the application manifest until a matching release is available in the
Alire index:

```toml
[[pins]]
rp2040_hal = { url = "https://github.com/JeremyGrosser/rp2040_hal", branch = "3.x" }
```

## Feather RP2040 + SH1107 OLED FeatherWing pinout

- I2C bus: I2C1 on the Feather RP2040
  - SDA = GPIO2
  - SCL = GPIO3
- OLED address: 7-bit `0x3C` (alternate `0x3D`). The RP2040 HAL
  `HAL.I2C.I2C_Address` value includes the R/W bit, so this crate passes
  `0x3C * 2 = 0x78` to `Master_Transmit`; `RP.I2C_Master` shifts it right by one
  before writing the controller target register.
- FeatherWing buttons (active low, internal pull-ups):
  - A = GPIO9
  - B = GPIO6
  - C = GPIO5
- Onboard Feather LED: GPIO13

## API

- `RP2040_Writer (Port : access RP.I2C_Master.I2C_Master_Port)`: derived type
  that implements `SH1107_Driver.I2C_Writer`.
- `Configure_Bus`: configures GPIO2 and GPIO3 as I2C with pull-ups and starts
  I2C1 at 100 kHz.
- `Set_Baudrate (Baudrate : Natural)`: changes the I2C1 clock at runtime.
  Common values are `100_000`, `400_000`, and `1_000_000` (100 kHz, 400 kHz,
  and 1 MHz Fast Mode Plus).
- `Write (Port, Data, Status)`: copies `Data` into a HAL I2C buffer, keeps byte
  0 intact, and sends the whole buffer in one `Master_Transmit` call with a
  50 ms timeout. It returns `SH1107_Driver.Ok` when the transfer succeeds and
  `SH1107_Driver.Err_IO` otherwise.

## Usage

In an Alire project for the Feather RP2040:

```toml
[[depends-on]]
sh1107 = "~0.1.0"
sh1107_rp2040 = "~0.1.0"

[[pins]]
sh1107 = { path = "../crates/sh1107" }
sh1107_rp2040 = { path = "../crates/sh1107_rp2040" }
rp2040_hal = { url = "https://github.com/JeremyGrosser/rp2040_hal", branch = "3.x" }
```

```ada
with RP.Device;
with RP2040_I2C_Writer;
with SH1107_Driver; use SH1107_Driver;

procedure Connect is
   Display : SH1107_Driver.Display;
   Panel   : RP2040_I2C_Writer.RP2040_Writer
     (RP.Device.I2CM_1'Access);
   St      : Write_Status;
begin
   RP2040_I2C_Writer.Configure_Bus;
   Init (Display, Panel, St);
   if St = Ok then
      RP2040_I2C_Writer.Set_Baudrate (1_000_000);
      Set_Pixel (Display, 10, 20, True);
      Flush (Display, Panel, St);
   end if;
end Connect;
```

The adapter is a library crate used as a dependency of an ARM firmware
project. Cross-compilation and linking are handled by the application project
(for example `hello_usb`).

## SPARK status

This adapter stays at `SPARK_Mode (Off)`: it accesses RP2040 HAL I2C and GPIO
peripherals, which are outside SPARK's model. Its only loop iterates over
`Data'Range`, and the HAL transfer is bounded by a 50 ms timeout.

## License

MIT. See `LICENSE`.
