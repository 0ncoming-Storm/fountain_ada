# sh1107

Hardware-agnostic, SPARK-proved driver for the SH1107 128x64 1-bit OLED
controller (for example the Adafruit 128x64 OLED FeatherWing).

The crate has two layers:

- **`SH1107_Codec`**: geometry constants, command bytes, the 23-byte power-on
  init sequence, and pure page/column/bit mapping functions.
- **`SH1107_Driver`**: the 16x64 shadow buffer, dirty-page tracking, and the
  display operations. It talks to hardware only through the abstract
  `I2C_Writer` interface.

The crate has no external hardware, HAL, or Alire dependencies. It compiles on
host targets and on embedded targets such as `arm-eabi` and `riscv32-elf`.
Both packages use `SPARK_Mode (On)` and are proved with GNATprove with zero
errors and zero unproved checks (125 checks).

## Geometry

The FeatherWing panel is natively a 64x128 portrait controller, rotated to act
as a 128x64 landscape display. The driver stores data as **16 pages x 64
columns**:

- Logical pixels: `X in 0 .. 127`, `Y in 0 .. 63`.
- `Page = X / 8`
- `Column = 63 - Y`
- `Bit = X mod 8`

A page byte holds 8 pixels along the X axis. `Set_Flip` mirrors the shadow
buffer in software (`X -> 127 - X`, `Y` unchanged) and marks all pages dirty.
It sends no hardware remap commands. `Set_Blank (True)` sends display-off
commands; waking the display keeps the shadow buffer contents.

## Installation

Use the crate from another Alire project with a path pin while developing
locally:

```toml
[[depends-on]]
sh1107 = "~0.1.0"

[[pins]]
sh1107 = { path = "../crates/sh1107" }
```

Or add it from the Alire index once published:

```sh
alr with sh1107
```

## Usage example

Implement `SH1107_Driver.I2C_Writer` for your platform, then create a
`Display`, initialize it, draw into the shadow buffer, and flush dirty pages:

```ada
with SH1107_Codec;
with SH1107_Driver; use SH1107_Driver;

procedure Example is
   type My_Writer is new I2C_Writer with null record;

   overriding procedure Write
     (Port   : in out My_Writer;
      Data   : SH1107_Codec.Byte_Array;
      Status : out Write_Status)
   is
   begin
      --  Send Data verbatim in one I2C transaction.
      --  Data (0) is 0x00 (command prefix) or Data (1) is 0x40 (data prefix).
      Status := Ok;
   end Write;

   Display : SH1107_Driver.Display;
   Port    : My_Writer;
   St      : Write_Status;
begin
   Init (Display, Port, St);
   if St = Ok then
      Set_Pixel (Display, 10, 20, True);
      if not Pixel_On (Display, 10, 20) then
         return;
      end if;
      Flush (Display, Port, St);
      if St = Ok then
         Set_Flip (Display, Port, True, St);
         if St = Ok then
            Flush (Display, Port, St);
         end if;
      end if;
   end if;
end Example;
```

The main operations are:

- `Init (Display, Port, Status)`: sends the init sequence, clears the buffer,
  marks all pages dirty, and resets flip and blank state.
- `Set_Pixel (Display, X, Y, On)` / `Pixel_On (Display, X, Y)`: draw or read
  one logical pixel. Out-of-range coordinates are ignored.
- `Clear (Display)`: clears the shadow buffer and marks pages dirty.
- `Flush (Display, Port, Status)`: sends only dirty pages. Each page gets one
  command packet and one data packet. A page stays dirty until its data write
  succeeds, so a failed flush can be retried.
- `Set_Flip (Display, Port, Enabled, Status)`: mirrors the shadow buffer in
  place and marks all pages dirty. Call `Flush` afterwards.
- `Set_Blank (Display, Port, Blanked, Status)`: turns the display output off
  or on without changing the shadow buffer.

## Porting to new hardware

Implement the `SH1107_Driver.I2C_Writer` interface. The only required
operation is:

```ada
procedure Write
  (Port   : in out I2C_Writer;
   Data   : Byte_Array;
   Status : out Write_Status);
```

Porting checklist:

1. **Send the whole buffer verbatim.** `Write` must transmit every byte of
   `Data` in a single I2C transaction, in order. Do not strip byte 0. That byte
   is the SH1107 control prefix: `0x00` marks a command packet and `0x40`
   marks a data packet. For example, `Flush` sends a 4-byte command packet
   (`0x00`, page address, column low, column high) and a 65-byte data packet
   (`0x40` plus 64 column bytes) for each dirty page. `Init` sends 24 bytes
   (`0x00` plus the 23 init bytes).
2. **Map the status.** Return `SH1107_Driver.Ok` when the bus transfer
   succeeds and `SH1107_Driver.Err_IO` when it fails. If `Write` fails, the
   driver leaves the page dirty and the caller can retry later.
3. **Set the I2C address.** The SH1107 default 7-bit address is `0x3C`, and
   `0x3D` is the alternate address selected by the module address pin.
   `SH1107_Codec.I2C_Address` is the 7-bit value `16#3C#`. Some HALs expect the
   8-bit shifted form (`addr * 2`, so `0x78` for `0x3C` and `0x7A` for
   `0x3D`). Check which convention your HAL uses.
4. **Choose an I2C clock rate.** The driver works at standard mode (100 kHz),
   fast mode (400 kHz), and fast mode plus (1 MHz). The driver is independent
   of the bus speed; set the rate in your I2C writer configuration. The
   FeatherWing hardware was verified up to 1 MHz.
5. **Keep the geometry.** The driver assumes the native 64x128 portrait
   controller rotated into 128x64 landscape: 16 pages x 64 columns, with
   `Page = X / 8`, `Column = 63 - Y`, and `Bit = X mod 8`. The init sequence
   uses the `0xD3 0x60` display offset needed by this panel. Do not use
   hardware remap commands for flipping; use `Set_Flip` and `Flush`.

An RP2040 HAL implementation is available in the companion crate
`sh1107_rp2040`.

## Build and proof

```sh
cd crates/sh1107
alr build
gnatprove -P sh1107.gpr -j1
```

`sh1107.gpr` sets proof level 2 and a 30-second timeout in its `Prove`
package. The proof covers the codec postconditions, driver invariants, and the
in-place mirror specification in `Set_Flip`. If `gnatprove` is not on `PATH`,
install it with `alr install gnatprove` or add `$HOME/.alire/bin` to `PATH`.

## Proof status

| Package | SPARK mode | Total checks | Unproved | Notes |
| --- | --- | --- | --- | --- |
| `SH1107_Codec` | On | 24 | 0 | Geometry, command bytes, init sequence, bit reversal. |
| `SH1107_Driver` | On | 101 | 0 | `Global => null` contracts on `I2C_Writer`; dirty-page and mirror invariants. |
| Crate total | On | 125 | 0 | GNATprove level 2 (project default), 30 s timeout. |

The optional stronger `Flush` postcondition for a partial mid-flush failure was
not added; the current postcondition already covers failure visibility through
the page dirty flags.

## License

MIT. See `LICENSE`.
