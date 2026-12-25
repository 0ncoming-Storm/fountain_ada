with Bootloader_Logic; use Bootloader_Logic;
with Bootloader_ROM;
with Interfaces;        use Interfaces;
with System;
with System.Machine_Code; use System.Machine_Code;

procedure Bootloader is
   --  Uninitialized SRAM outside the bootloader RAM and stack region.
   Magic_0 : Unsigned_32
     with Volatile, Import, Address => System'To_Address (16#2004_0000#);
   Magic_1 : Unsigned_32
     with Volatile, Import, Address => System'To_Address (16#2004_0004#);

   App_SP : Unsigned_32
     with Volatile, Import, Address => System'To_Address (16#1000_1000#);
   App_Reset : Unsigned_32
     with Volatile, Import, Address => System'To_Address (16#1000_1004#);

   VTOR : Unsigned_32
     with Volatile, Import, Address => System'To_Address (16#E000_ED08#);

   --  RP2040 resets: bit 5 = IO_BANK0, bit 8 = PADS_BANK0.
   Resets_Reset      : Unsigned_32
     with Volatile, Import, Address => System'To_Address (16#4000_C000#);
   Resets_Reset_Done : Unsigned_32
     with Volatile, Import, Address => System'To_Address (16#4000_C008#);

   --  GPIO24 (D24) boot-mode select: pads and SIO input.
   Pads_GPIO24 : Unsigned_32
     with Volatile, Import, Address => System'To_Address (16#4001_C064#);
   GPIO24_Ctrl : Unsigned_32
     with Volatile, Import, Address => System'To_Address (16#4001_40C4#);
   SIO_IN      : Unsigned_32
     with Volatile, Import, Address => System'To_Address (16#D000_0004#);

   --  IO_BANK0 GPIO13 control: function select = 5 (SIO).
   GPIO13_Ctrl : Unsigned_32
     with Volatile, Import, Address => System'To_Address (16#4001_406C#);

   --  SIO GPIO registers for the onboard LED on GPIO13.
   SIO_OUT_Set : Unsigned_32
     with Volatile, Import, Address => System'To_Address (16#D000_0014#);
   SIO_OUT_Clr : Unsigned_32
     with Volatile, Import, Address => System'To_Address (16#D000_0018#);
   SIO_OE_Set  : Unsigned_32
     with Volatile, Import, Address => System'To_Address (16#D000_0024#);

   LED_Mask  : constant Unsigned_32 := Shift_Left (1, 13);
   GPIO24_Bit : constant Unsigned_32 := Shift_Left (1, 24);
   Bank_Bits  : constant Unsigned_32 := Shift_Left (1, 5) or Shift_Left (1, 8);


   procedure DSB is
   begin
      Asm ("dsb sy", Volatile => True);
   end DSB;

   procedure ISB is
   begin
      Asm ("isb sy", Volatile => True);
   end ISB;

   procedure Delay_Milliseconds (Milliseconds : Natural) is
   begin
      for I in 1 .. Unsigned_32 (Milliseconds) * 31_250 loop
         Asm ("nop", Volatile => True);
      end loop;
   end Delay_Milliseconds;

   procedure Clear_Magic is
   begin
      Magic_0 := 0;
      Magic_1 := 0;
      DSB;
   end Clear_Magic;

   procedure Jump_To_Application is
      SP : constant Unsigned_32 := App_SP;
      PC : constant Unsigned_32 := App_Reset;
   begin
      Asm ("cpsid i", Volatile => True);
      VTOR := 16#1000_1000#;
      DSB;
      ISB;
      Asm ("mov r0, %0" & ASCII.LF &
           "mov r1, %1" & ASCII.LF &
           "mov r2, #0" & ASCII.LF &
           "msr control, r2" & ASCII.LF &
           "isb sy" & ASCII.LF &
           "msr msp, r0" & ASCII.LF &
           "bx r1",
           Inputs   => [Unsigned_32'Asm_Input ("r", SP),
                        Unsigned_32'Asm_Input ("r", PC)],
           Clobber  => "r0, r1, r2",
           Volatile => True);
      loop
         null;
      end loop;
   end Jump_To_Application;

begin
   --  Step 1A: immediate entry if GPIO24 (D24) is held low at reset.
   Resets_Reset := Resets_Reset and not Bank_Bits;
   DSB;
   loop
      exit when (Resets_Reset_Done and Bank_Bits) = Bank_Bits;
   end loop;

   --  Input enable and pull-up, with output driver disabled.
   Pads_GPIO24 := 16#0000_0048#;
   GPIO24_Ctrl := (GPIO24_Ctrl and not 16#1F#) or 5;
   DSB;
   for I in 1 .. 2_000 loop
      Asm ("nop", Volatile => True);
   end loop;

   if (SIO_IN and GPIO24_Bit) = 0 then
      Clear_Magic;
      Bootloader_ROM.Reset_To_USB_Boot (0, 0);
   end if;

   --  Step 1B: detect a completed double-tap before initializing anything.
   if Is_Double_Tap (Magic_0, Magic_1) then
      Clear_Magic;
      Bootloader_ROM.Reset_To_USB_Boot (0, 0);
   end if;

   --  Step 2: open the 500 ms window and show it on the GPIO13 LED.
   GPIO13_Ctrl := (GPIO13_Ctrl and not 16#1F#) or 5;
   SIO_OE_Set := LED_Mask;
   Magic_0 := Bootloader_Logic.Magic_0;
   Magic_1 := Bootloader_Logic.Magic_1;
   DSB;
   SIO_OUT_Set := LED_Mask;
   Delay_Milliseconds (500);
   SIO_OUT_Clr := LED_Mask;
   DSB;
   Clear_Magic;

   --  Step 3: validate the application vector table at 0x10001000.
   if not Is_Valid_App_Header (App_SP, App_Reset) then
      Bootloader_ROM.Reset_To_USB_Boot (0, 0);
   end if;

   --  Step 4: relocate VTOR, load the application stack pointer, and jump.
   Jump_To_Application;
end Bootloader;
