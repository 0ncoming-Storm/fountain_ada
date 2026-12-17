# Fountain Ada
Ada 2012/2022 implementation of a distributed yard and fountain control network.
The project includes `gfx_1bit`, a reusable 1-bit OLED graphics library, `sh1107`,
the SH1107 OLED display driver, and `ui_sim`, a native display simulator with a
desktop viewer.

## Project layout
- `gfx_1bit/`: generic 1-bit graphics library, font, and proof harness in `proofs/`.
- `sh1107/`: SH1107 codec and display driver.
- `sx1231/`: draft SX1231/RFM69HCW radio interface.
- `ui_sim/`: Linux simulator, virtual panel, self test, and GTK viewer in `tools/`.
- `SPEC.md`: system design.
- `OLED_DRIVER.md`: OLED status and hardware checklist.

## Run the simulator
```sh
cd ui_sim
alr build
python3 tools/viewer.py
```
The viewer shows the Ada framebuffer at 4x scale with square pixels.
Buttons `A`, `B`, `C` (or the `A`, `B`, `C` keys) send button presses to Ada.
`Q` or `Esc` quits. It needs Python 3 with PyGObject (GTK 4).

The simulator path is:
`Gfx_1bit` -> `sh1107` shadow page buffer -> driver flush -> fake I2C sink ->
virtual SH1107 panel -> viewer.

Button effects:
- `A`: next test pattern (checkerboard, nested squares, corner squares, diagonal frame)
- `B`: toggle 180 degree display flip (sends segment and COM remap commands)
- `C`: blank or wake the display (sends display off/on and charge pump commands)

## Driver self test
```sh
cd ui_sim
./bin/ui_sim --selftest
```
Tests codec math, init command bytes, full and partial page flush, dirty-page
tracking, flip, blank/wake, I2C failure and retry, and `gfx_1bit` clipping.

## Proofs
`sh1107_codec` (`SPARK_Mode => On`) and `gfx_1bit` are checked with GNATprove:
```sh
cd sh1107 && gnatprove -P sh1107.gpr -j1
cd ../gfx_1bit/proofs && gnatprove -P proof.gpr -j1 --timeout=30
```
The `gfx_1bit` proof covers the 128x64 instantiation and checks that every
`Set_Pixel` call stays inside the display bounds. If `gnatprove` is not on
`PATH`, use `alr install gnatprove` or add `$HOME/.alire/bin` to `PATH`.

### Framebuffer protocol
`./bin/ui_sim` reads command bytes on stdin: `a` (pattern), `b` (flip),
`c` (blank/wake), and `r` (refresh). For each accepted byte it writes 1024 raw
bytes on stdout: 8 pages x 128 columns, bit 0 is the top row of each page
(SH1107 page layout). EOF on stdin makes it exit.

See `SPEC.md` for the system design and implementation roadmap.
