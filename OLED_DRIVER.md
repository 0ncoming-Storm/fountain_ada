# SH1107 OLED Driver Status

This file describes the current OLED display stack and the work still needed
once a real SH1107 128x64 display is available. All testing so far is on Linux
with a virtual panel. No real hardware has been tested.

## What Is Here

### `sh1107` crate

`SH1107_Codec` (`SPARK_Mode => On`):
- Fixed geometry: 128x64 pixels, 8 pages, 128 columns.
- I2C address constant `0x3C`.
- Command constants and a 15-byte power-on init sequence.
- Pure functions for page address, column low/high address, X flip, page
  number, and bit number.
- Postconditions give the exact result of every function.
- Proved with GNATprove: 24 checks, all passed.

`SH1107_Driver` (`SPARK_Mode => Off`):
- Holds a 1024-byte shadow buffer (8 pages x 128 columns).
- Tracks dirty pages so `Flush` sends only changed pages.
- Uses an `I2C_Writer` interface. It does not depend on a specific HAL.
- Public operations:
  - `Init`: sends the init sequence, clears the shadow buffer, marks all
    pages dirty.
  - `Set_Pixel` / `Pixel_On`: set, clear, or read a pixel in the shadow
    buffer. Out-of-range calls are ignored.
  - `Clear`: clears the shadow buffer.
  - `Flush`: writes dirty pages to the panel. A page stays dirty if its
    write fails. `Flush` does nothing while the display is blank.
  - `Set_Flip`: sends segment and COM remap commands for a 180 degree flip.
    This changes the panel view only. Software coordinates do not change.
  - `Set_Blank`: turns the display and charge pump off or back on. The shadow
    buffer is kept, so wake restores the same image.
  - Accessors: `Flipped`, `Blank`, `Initialized`, `Dirty_Count`, `Dirty`,
    `Shadow_Byte`.
- Written I2C packet format: one control byte (`0x00` for commands, `0x40`
  for data), followed by command or pixel bytes.

### `gfx_1bit`

- Generic 1-bit drawing library: clearing, pixels, lines, rectangles, 5x7
  characters, and strings with clipping.
- Includes a full printable ASCII font (`' '` to `'~'`).
- Proved with GNATprove for the 128x64 instantiation: 51 checks, all passed.
  The proof checks bounds and overflow behavior, not pixel artwork.

### `ui_sim` and viewing tools

- `Virtual_Panel` is a fake I2C sink and SH1107 model. It checks commands for
  display on/off, charge pump, remap, and writes to panel RAM. It can inject
  I2C failures after a set number of bytes.
- `ui_sim` drives the real `Gfx_1bit` and `SH1107_Driver` code through the
  virtual panel. It has `--selftest` and a stdin/stdout frame protocol.
- `tools/viewer.py` is a GTK 4 window with square pixels and buttons A, B, C.
- Current self test passes: codec, init bytes, full and partial flush, dirty
  pages, flip, blank/wake, failure and retry, and graphics clipping.
- The viewer has not been checked against real hardware. The assistant has
  not visually reviewed it either.

### What Is Not Here Yet

- No real HAL I2C adapter for the RP2040 or Feather board.
- No button input driver, debounce, or idle timer.
- No node application, menus, dashboard, or `node_hub` integration.
- No contrast control API or runtime brightness setting.
- No automatic retry, backoff, or bus recovery in the driver.
- No proof of `SH1107_Driver`. Only the pure codec is proved.
- No test of init timing, power-on delays, or real I2C clock speed.

## What To Do With Real Hardware

### 1. Wire and identify the panel

- [ ] Confirm the panel is an SH1107 128x64 module.
- [ ] Connect 3.3 V, ground, SDA, and SCL. Check the I2C pull-up resistors.
- [ ] Confirm the I2C address is `0x3C`. Check any address solder jumper.
- [ ] Set the bus to 100 kHz standard mode for the first test.
- [ ] Keep all I2C calls out of interrupt handlers.

### 2. Add a real I2C adapter

- [ ] Implement a package that provides `I2C_Writer.Write` using `HAL.I2C`.
- [ ] Use a bounded timeout on every transfer. Return `Err_IO` on NACK,
      timeout, or bus error. Never spin forever.
- [ ] Add bus recovery if SDA is stuck low, such as nine clock pulses and a
      stop condition, if the HAL supports it.
- [ ] Make sure one transaction can send a command packet or a 129-byte data
      packet.
- [ ] Check the board pin map and that only one task uses this display.

### 3. Bring up the display

- [ ] Wait for the panel power supply to settle before `Init`, using the
      panel datasheet value.
- [ ] Call `Init` and check `Status = Ok`.
- [ ] Call `Flush` and confirm the screen is on and showing the initial blank
      frame.
- [ ] If the screen stays dark, check the init sequence, charge pump, contrast
      (`0x50`), multiplex value (`0x3F`), display offset (`0x00`), and the
      delay after display-on. Adjust only if the panel datasheet requires it.
- [ ] Confirm the panel accepts the current command stream: one control byte
      `0x00`, then all init command bytes in one write. If not, send each
      command separately in a test adapter.

### 4. Check geometry and orientation

- [ ] Draw single pixels at `(0,0)`, `(127,0)`, `(0,63)`, and `(127,63)` and
      confirm they land at the correct corners.
- [ ] Check for a column shift. Some SH1107 panels show the image 1 or 2
      columns off. If so, change the column start address and verify the
      codec postconditions and tests again.
- [ ] Draw a rectangle and text to confirm the bit order: bit 0 is the top
      row of each page.
- [ ] Toggle `Set_Flip` and confirm the image turns 180 degrees and back.
- [ ] Decide whether button A and C labels must swap when the screen is
      flipped (SPEC says they should; the driver does not do this).

### 5. Check flush, timing, and dirty pages

- [ ] Draw a full pattern, call `Flush`, and confirm the panel matches the
      shadow buffer byte for byte.
- [ ] Change one pixel and confirm only its page is sent. Watch the bus or
      use the driver log.
- [ ] Measure full and single-page flush times. A full 8-page flush is about
      96 ms of bus time at 100 kHz, plus I2C overhead. Measure on the board.
- [ ] Confirm a flush failure returns `Err_IO`, leaves dirty pages set, and
      does not freeze the UI task.
- [ ] Add application-level retry with a delay and a limit. On repeated
      failure, re-run `Init` and send all pages again. The driver has no
      retry loop of its own.

### 6. Check blank, wake, and power use

- [ ] Turn blank on and confirm the display and charge pump turn off.
- [ ] Measure current and listen for capacitor buzz in blank and active
      states.
- [ ] Turn blank off and confirm the previous frame returns without a full
      redraw.
- [ ] Add the idle timer in the UI task. The first button press must wake the
      display without activating a menu action.
- [ ] Check that a blanked display does not keep flushing on a timer.

### 7. Connect the buttons

- [ ] Read buttons A, B, C as active-low inputs with pull-ups.
- [ ] Add debounce and emit one event per press.
- [ ] Confirm the button actions used in the simulator: A = next pattern,
      B = flip, C = blank/wake. Replace these with real UI actions later.
- [ ] Connect the UI task on Core 1 under `node_hub` and keep the OLED on one
      task only.

### 8. Final bench checks

- [ ] Run a long soak test with page updates and button presses.
- [ ] Test with I2C disconnected and reconnected.
- [ ] Test with the hardware watchdog enabled.
- [ ] Test after a power cycle and after a reset, including when the panel
      was in an unknown state.
- [ ] Record the tested panel model, init settings, bus speed, contrast,
      measured frame time, and current draw.
- [ ] Update this file with hardware results and any changes to the init
      sequence or column offsets.

## Current Check Commands

Simulator build and self test:
```sh
cd ui_sim
alr build
./bin/ui_sim --selftest
```

Proofs:
```sh
export PATH="$HOME/.alire/bin:$PATH"
cd sh1107 && gnatprove -P sh1107.gpr -j1
cd ../gfx_1bit/proofs && gnatprove -P proof.gpr -j1 --timeout=30
```

Known proof limits:
- `sh1107` proof covers `SH1107_Codec` only, not the driver state machine.
- `gfx_1bit` proof covers only the 128x64 instantiation.
- The callback in the `gfx_1bit` proof is a stub with a precondition. Pixel
  output and I2C traffic are checked by self tests only.
