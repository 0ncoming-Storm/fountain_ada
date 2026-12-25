# RP2040 App Boot Linker Support

Shared linker script support for RP2040 applications that start after the
4 KB bootloader in sector 0 (`0x10000000 .. 0x10000FFF`).

Applications linked with `app_memmap.ld`:

- start at `0x10001000` with their vector table (no `.boot2` section),
- use RAM from `0x20000000` for `256K`, leaving the top 8 KB
  (`0x20040000 .. 0x20041FFF`) untouched.

## Usage

Add the crate dependency and path pin, then in the application GPR file:

```ada
with "rp2040_app_boot";

project My_App is
   ...
   package Linker is
      for Default_Switches ("Ada") use Rp2040_App_Boot.Linker_Switches;
   end Linker;
end My_App;
```

Use `Rp2040_App_Boot.Linker_Switches` instead of
`Runtime_Build.Linker_Switches`; the shared script replaces the runtime
`common-ROM.ld` and its `0x10000000` memory map.
