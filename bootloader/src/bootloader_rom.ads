with Interfaces; use Interfaces;
pragma Warnings (Off);
with System.Bootrom;
pragma Warnings (On);

package Bootloader_ROM is
   procedure Reset_To_USB_Boot
     (GPIO_Activity_Pin_Mask : Unsigned_32;
      Disable_Interface_Mask : Unsigned_32)
     with Import,
          Convention => C,
          Address    => System.Bootrom.ROM_Func_Lookup
            (System.Bootrom.ROM_Table_Code ('U', 'B'));
end Bootloader_ROM;
