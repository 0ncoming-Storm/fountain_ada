# RP2040 Double-Tap BOOTSEL Bootloader

A permanent 4 KB bare-metal Ada bootloader for the Adafruit Feather RP2040.
It occupies sector 0 (`0x10000000 .. 0x10000FFF`) and starts applications at
`0x10001000`.

## Flash layout

| Address range | Contents |
| --- | --- |
| `0x10000000 .. 0x100000FF` | `.boot2` QSPI flash second-stage loader (256 bytes) |
| `0x10000100 .. 0x10000FFF` | Bootloader vectors, clock/timer use, validation, jump |
| `0x10001000 .. 0x107FFFFF` | Application firmware (no `.boot2`) |
| `0x20041E00 .. 0x20041FEF` | Bootloader `.data`, `.bss`, and stack |
| `0x20041FF0 .. 0x20041FFF` | Uninitialized double-tap magic words (`.noinit`) |

Applications must link with the shared `crates/rp2040_app_boot` linker script
and start with their vector table at `0x10001000`.

## Boot behavior

1. On reset, the bootloader reads the two magic words at `0x20041FF0` and
   `0x20041FF4`.
2. If they match the double-tap token, the bootloader clears them and enters
   the RP2040 ROM USB bootloader (`2e8a:0003`).
3. Otherwise it opens a 400 ms window by writing the token, waits with the
   1 us RP2040 timer, and clears the token. A reset press inside that window
   causes the next boot to enter USB boot mode.
4. It checks the application vector table at `0x10001000`. A blank or invalid
   application falls back to USB boot mode automatically.
5. For a valid application it disables interrupts, sets `VTOR` to
   `0x10001000`, loads the application stack pointer, and branches to its reset
   handler.

## Build and prove

```sh
cd bootloader
alr update
alr build
```

Check the proof of the validation package with the Alire environment:

```sh
alr exec -- gnatprove -P bootloader.gpr -j1 -u bootloader_logic.adb
```

## Flash

Flash the bootloader once with `picotool` in BOOTSEL mode:

```sh
picotool load -v -x bin/bootloader.elf
```

Verify that the bootloader image fits in the first 4 KB sector:

```sh
arm-eabi-size bin/bootloader.elf
arm-eabi-objdump -h bin/bootloader.elf
```

The sum of `.boot2`, `.vectors`, `.text`, `.rodata`, and the `.data` load image
must be at most `4096` bytes (`0x10000000 .. 0x10000FFF`).

Applications are then flashed normally, for example:

```sh
picotool load -v -x ../hello_usb/bin/hello_usb.elf
```

Because application ELF files only cover flash starting at `0x10001000`,
`picotool` leaves the bootloader in sector 0 intact.

## Enter USB boot mode

- Double-tap the physical **Reset** button (press twice within 400 ms).
- Or power up with **BOOTSEL** held.
- Or let the bootloader fall back automatically when no valid application is
  present at `0x10001000`.
