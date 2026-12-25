with Ada.Real_Time;
with HAL;
with RP.Clock;
with RP.GPIO; use RP.GPIO;
with RP.Reset;
with System.Address_To_Access_Conversions;
with System.Storage_Elements;

package body RP2040_SX1231_Bus is

   use type HAL.UInt32;
   use type RP.SPI.SPI_Number;

   Epoch : constant Ada.Real_Time.Time := Ada.Real_Time.Clock;

   --  Poll limit for each SPI FIFO wait.
   Poll_Limit : constant := 50_000;

   --  Direct register map for SPI1 at 16#4004_0000#. This avoids
   --  RP.Clock.Frequency, which polls CLOCKS.FC0_STATUS.DONE forever.
   type SPI1_Registers is record
      CR0  : HAL.UInt32;
      CR1  : HAL.UInt32;
      DR   : HAL.UInt32;
      SR   : HAL.UInt32;
      CPSR : HAL.UInt32;
   end record
   with Volatile;
   for SPI1_Registers use record
      CR0  at 16#00# range 0 .. 31;
      CR1  at 16#04# range 0 .. 31;
      DR   at 16#08# range 0 .. 31;
      SR   at 16#0C# range 0 .. 31;
      CPSR at 16#10# range 0 .. 31;
   end record;

   package SPI1_Regs is new
     System.Address_To_Access_Conversions (SPI1_Registers);

   SPI1_Base : constant System.Address :=
     System.Storage_Elements.To_Address (16#4004_0000#);

   type Volatile_U32 is new HAL.UInt32 with Volatile;
   package U32_Regs is new
     System.Address_To_Access_Conversions (Volatile_U32);

   CLK_PERI_CTRL_Addr : constant System.Address :=
     System.Storage_Elements.To_Address (16#4000_8048#);
   RESETS_Addr : constant System.Address :=
     System.Storage_Elements.To_Address (16#4000_C000#);
   RESET_DONE_Addr : constant System.Address :=
     System.Storage_Elements.To_Address (16#4000_C008#);

   CLK_PERI_ENABLE : constant HAL.UInt32 := 2 ** 11;
   SPI1_RESET_BIT  : constant HAL.UInt32 := 2 ** 17;

   --  Master, 8-bit (DSS = 2#0111#), SPI Mode 0 (SPO = 0, SPH = 0),
   --  SCR = 0.
   SPI1_CR0_Mode0_8b : constant HAL.UInt32 := 16#0007#;
   --  SSE = 1, MS = 0 (master).
   SPI1_CR1_Enable : constant HAL.UInt32 := 16#0002#;
   --  clk_peri = 125 MHz, CPSR = 32 gives ~3.9 MHz.
   SPI1_CPSR_3M9 : constant HAL.UInt32 := 32;

   function Bit_Set
     (Reg  : System.Address;
      Mask : HAL.UInt32) return Boolean
   is
      P : constant U32_Regs.Object_Pointer :=
        U32_Regs.To_Pointer (Reg);
   begin
      return (HAL.UInt32 (P.all) and Mask) /= 0;
   end Bit_Set;

   procedure Configure_Bus (Bus : in out RP2040_Bus) is
      SCK  : constant GPIO_Point := (Pin => 14);
      MOSI : constant GPIO_Point := (Pin => 15);
      MISO : constant GPIO_Point := (Pin => 8);
      Regs : constant SPI1_Regs.Object_Pointer :=
        SPI1_Regs.To_Pointer (SPI1_Base);
   begin
      if Bus.Port = null or else Bus.Port.Num /= 1 then
         raise Program_Error with "GPIO8/14/15 require SPI1";
      end if;

      RP.Clock.Enable_PERI;

      --  Verify clk_peri is enabled before touching SPI1.
      for Attempt in 1 .. Poll_Limit loop
         exit when Bit_Set (CLK_PERI_CTRL_Addr, CLK_PERI_ENABLE);
      end loop;
      if not Bit_Set (CLK_PERI_CTRL_Addr, CLK_PERI_ENABLE) then
         raise Program_Error with "clk_peri enable failed";
      end if;

      RP.Reset.Reset_Peripheral (RP.Reset.Reset_SPI1);

      --  Verify SPI1 is out of reset and reset is done.
      for Attempt in 1 .. Poll_Limit loop
         exit when not Bit_Set (RESETS_Addr, SPI1_RESET_BIT)
           and then Bit_Set (RESET_DONE_Addr, SPI1_RESET_BIT);
      end loop;
      if Bit_Set (RESETS_Addr, SPI1_RESET_BIT)
        or else not Bit_Set (RESET_DONE_Addr, SPI1_RESET_BIT)
      then
         raise Program_Error with "SPI1 reset failed";
      end if;

      SCK.Configure (Output, Floating, RP.GPIO.SPI);
      MOSI.Configure (Output, Floating, RP.GPIO.SPI);
      MISO.Configure (Input, Floating, RP.GPIO.SPI);

      --  Set format, baudrate, then enable the SPI1 master.
      Regs.CR0 := SPI1_CR0_Mode0_8b;
      Regs.CPSR := SPI1_CPSR_3M9;
      Regs.CR1 := SPI1_CR1_Enable;

      Bus.CS.Configure (Output, Floating, RP.GPIO.SIO);
      Bus.CS.Set;
      Bus.RST.Configure (Output, Floating, RP.GPIO.SIO);
      Bus.RST.Clear;
      Bus.DIO0.Configure (Input, Pull_Down, RP.GPIO.SIO, Schmitt => True);
   end Configure_Bus;

   overriding
   procedure SPI_Transfer
     (Bus     : in out RP2040_Bus;
      Tx_Data : SX1231_Codec.Byte_Array;
      Rx_Data : out SX1231_Codec.Byte_Array;
      Status  : out SX1231_Driver.Bus_Status)
   is
      Regs   : constant SPI1_Regs.Object_Pointer :=
        SPI1_Regs.To_Pointer (SPI1_Base);
      J      : Natural := Rx_Data'First;
      Failed : Boolean := False;
   begin
      Rx_Data := [others => 0];
      Bus.CS.Clear;
      for I in Tx_Data'Range loop
         --  Wait until the transmit FIFO is empty (TFE, bit 0).
         for Attempt in 1 .. Poll_Limit loop
            exit when (Regs.SR and 16#01#) /= 0;
         end loop;
         if (Regs.SR and 16#01#) = 0 then
            Failed := True;
            exit;
         end if;

         Regs.DR := HAL.UInt32 (Tx_Data (I));

         --  Wait until a received byte is ready (RNE, bit 2).
         for Attempt in 1 .. Poll_Limit loop
            exit when (Regs.SR and 16#04#) /= 0;
         end loop;
         if (Regs.SR and 16#04#) = 0 then
            Failed := True;
            exit;
         end if;

         Rx_Data (J) := SX1231_Codec.U8
           (Regs.DR and 16#FF#);
         J := J + 1;
      end loop;
      Bus.CS.Set;
      if Failed then
         Status := SX1231_Driver.Err_IO;
      else
         Status := SX1231_Driver.Ok;
      end if;
   end SPI_Transfer;

   overriding
   procedure Set_Reset
     (Bus    : in out RP2040_Bus;
      Active : Boolean)
   is
   begin
      if Active then
         Bus.RST.Set;
      else
         Bus.RST.Clear;
      end if;
   end Set_Reset;

   overriding
   function Read_DIO0 (Bus : RP2040_Bus) return Boolean is
   begin
      return Bus.DIO0.Get;
   end Read_DIO0;

   overriding
   procedure Delay_Us
     (Bus : in out RP2040_Bus;
      Us  : Positive)
   is
      pragma Unreferenced (Bus);
      use Ada.Real_Time;
   begin
      delay until Clock + Microseconds (Integer (Us));
   end Delay_Us;

   overriding
   function Now_Ms (Bus : RP2040_Bus) return SX1231_Codec.U64 is
      pragma Unreferenced (Bus);
      use Ada.Real_Time;
   begin
      return SX1231_Codec.U64
        (To_Duration (Clock - Epoch) * 1_000.0);
   end Now_Ms;

end RP2040_SX1231_Bus;
