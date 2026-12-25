# gfx_1bit

Hardware-agnostic, SPARK-proved 1-bit graphics primitives for small displays:
monochrome OLEDs, e-ink panels, LED matrices, and similar targets.

The crate has no external hardware or Alire dependencies and compiles on host
and embedded targets. `Gfx_1bit` uses `SPARK_Mode (On)`; the 128x64 proof in
`proofs/` proves 51 checks for bounds and overflow safety.

## Packages

- **`Gfx_1bit`**: generic drawing package parameterized by `Width`, `Height`,
  and a `Set_Pixel (X, Y, On)` callback.

## Installation

Use a path pin while developing locally:

```toml
[[depends-on]]
gfx_1bit = "~0.1.0"

[[pins]]
gfx_1bit = { path = "../crates/gfx_1bit" }
```

Or add it from the Alire index once published:

```sh
alr with gfx_1bit
```

## Instantiating `Gfx_1bit`

Provide a `Set_Pixel` procedure that writes one logical pixel to your display
buffer. The callback precondition requires `X < Width` and `Y < Height`; the
graphics package clips coordinates before calling it.

```ada
with Gfx_1bit;

procedure Draw_Demo is
   procedure Set_Pixel (X : Natural; Y : Natural; On : Boolean) is
   begin
      --  Write pixel (X, Y) to your display buffer.
      null;
   end Set_Pixel;

   package Gfx is new Gfx_1bit
     (Width     => 128,
      Height    => 64,
      Set_Pixel => Set_Pixel);
begin
   Gfx.Clear (False);
   Gfx.Draw_HLine (0, 0, 128, On => True);
   Gfx.Draw_VLine (0, 0, 64, On => True);
   Gfx.Fill_Rect (10, 10, 20, 10, On => True);
   Gfx.Draw_Char (0, 0, 'A');
   Gfx.Draw_String (0, 10, "Hello");
end Draw_Demo;
```

### Drawing primitives

| Operation | Description |
| --- | --- |
| `Clear (On := False)` | Fill the whole screen with `On` (default off). |
| `Put_Pixel (X, Y, On := True)` | Set one pixel with integer coordinates and clipping. |
| `Draw_HLine (X, Y, Length, On := True)` | Draw a horizontal run of pixels. |
| `Draw_VLine (X, Y, Length, On := True)` | Draw a vertical run of pixels. |
| `Fill_Rect (X, Y, W, H, On := True)` | Fill a rectangle. |
| `Draw_Char (X, Y, C, Invert := False)` | Draw one printable ASCII glyph from the 5x7 font. |
| `Draw_String (X, Y, Text, Invert := False)` | Draw a text string. |

All operations clip to the configured `Width` x `Height` bounds. The 128x64
instantiation is proved free of out-of-bounds access and integer overflow.

## Reusable UI screens

Keep screen code generic over `Width`, `Height`, and `Set_Pixel`, instantiate
`Gfx_1bit` inside it, and draw only through the primitives. The application
supplies one hardware-specific `Set_Pixel` and flushes the display once after
a screen is fully drawn.

```ada
with Gfx_1bit;
with SH1107_Codec;
with SH1107_Driver; use SH1107_Driver;

procedure Show_Screen is
   Display : SH1107_Driver.Display;

   procedure Set_Pixel (X : Natural; Y : Natural; On : Boolean) is
   begin
      SH1107_Driver.Set_Pixel (Display, X, Y, On);
   end Set_Pixel;

   package Gfx is new Gfx_1bit
     (Width     => SH1107_Codec.Width,
      Height    => SH1107_Codec.Height,
      Set_Pixel => Set_Pixel);
begin
   Gfx.Clear (False);
   Gfx.Draw_String (0, 0, "I2C 400 kHz");
end Show_Screen;
```

To add your own screen, write a procedure that uses the instantiated primitives
in draw order. Keep hardware I2C and flush logic outside the screen code. This
lets the same screen code run on real hardware and in the `ui_sim` simulator.

## Build and proof

```sh
cd crates/gfx_1bit
alr build
cd proofs
gnatprove -P proof.gpr -j1 --timeout=30
```

If `gnatprove` is not on `PATH`, install it with `alr install gnatprove` or add
`$HOME/.alire/bin` to `PATH`.

## Proof status

| Package | SPARK mode | Total checks | Unproved | Notes |
| --- | --- | --- | --- | --- |
| `Gfx_1bit` (128x64 instantiation) | On | 51 | 0 | Proof harness in `proofs/`; bounds and overflow safety. |
| Crate total | On | 51 | 0 | GNATprove level 2 (command line), 30 s timeout. |

## License

MIT. See `LICENSE`.
