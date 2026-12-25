with HAL;
with HAL.I2C;
with RP.GPIO; use RP.GPIO;

package body RP2040_I2C1_Bus is

   use type HAL.I2C.I2C_Status;

   --  HAL.I2C addresses include the R/W bit in bit 0. RP.I2C_Master shifts
   --  the address right by 1 before writing it to IC_TAR (7-bit register).
   OLED_Addr : constant HAL.I2C.I2C_Address :=
     HAL.I2C.I2C_Address (Natural (SH1107_Codec.I2C_Address) * 2);
   RTC_Addr : constant HAL.I2C.I2C_Address :=
     HAL.I2C.I2C_Address (Natural (DS3231_Codec.I2C_Address) * 2);

   procedure Configure_Bus
     (Bus : in out I2C1_Bus;
      Baudrate : I2C1_Baudrate := 400_000)
   is
      SDA : constant GPIO_Point := (Pin => 2);
      SCL : constant GPIO_Point := (Pin => 3);
   begin
      if Bus.Port = null or else Bus.Port.all.Num /= 1 then
         raise Program_Error with "GPIO2/3 require I2C1";
      end if;

      SDA.Configure (Input, Pull_Up, RP.GPIO.I2C, Schmitt => True);
      SCL.Configure (Input, Pull_Up, RP.GPIO.I2C, Schmitt => True);
      --  GPIO2/GPIO3 map to I2C1 (SDA/SCL) on RP2040.
      Bus.Port.Configure (Baudrate => Baudrate);
   end Configure_Bus;

   procedure Set_Baudrate
     (Bus : in out I2C1_Bus;
      Baudrate : I2C1_Baudrate := 400_000)
   is
   begin
      Bus.Port.Configure (Baudrate => Baudrate);
   end Set_Baudrate;

   overriding procedure Write
     (Port : in out I2C1_Bus;
      Data : SH1107_Codec.Byte_Array;
      Status : out SH1107_Driver.Write_Status)
   is
      Buf : HAL.I2C.I2C_Data (1 .. Data'Length);
      St  : HAL.I2C.I2C_Status := HAL.I2C.Ok;
   begin
      if Data'Length = 0 then
         Status := SH1107_Driver.Ok;
         return;
      end if;

      for I in Data'Range loop
         Buf (I - Data'First + 1) := HAL.UInt8 (Data (I));
      end loop;

      Port.Port.Master_Transmit
        (Addr => OLED_Addr, Data => Buf, Status => St, Timeout => 50);

      if St = HAL.I2C.Ok then
         Status := SH1107_Driver.Ok;
      else
         Status := SH1107_Driver.Err_IO;
      end if;
   end Write;

   overriding procedure Mem_Write
     (Bus : in out I2C1_Bus;
      Reg_Addr : DS3231_Codec.U8;
      Data : DS3231_Codec.Byte_Array;
      Status : out DS3231_Driver.IO_Status)
   is
      Buf : HAL.I2C.I2C_Data (1 .. Data'Length);
      St  : HAL.I2C.I2C_Status := HAL.I2C.Ok;
   begin
      if Data'Length = 0 then
         Status := DS3231_Driver.Ok;
         return;
      end if;

      for I in Data'Range loop
         Buf (I - Data'First + 1) := HAL.UInt8 (Data (I));
      end loop;

      Bus.Port.Mem_Write
        (Addr          => RTC_Addr,
         Mem_Addr      => HAL.UInt16 (Reg_Addr),
         Mem_Addr_Size => HAL.I2C.Memory_Size_8b,
         Data          => Buf,
         Status        => St,
         Timeout       => 50);

      if St = HAL.I2C.Ok then
         Status := DS3231_Driver.Ok;
      else
         Status := DS3231_Driver.Err_IO;
      end if;
   end Mem_Write;

   overriding procedure Mem_Read
     (Bus : in out I2C1_Bus;
      Reg_Addr : DS3231_Codec.U8;
      Data : out DS3231_Codec.Byte_Array;
      Status : out DS3231_Driver.IO_Status)
   is
      Buf : HAL.I2C.I2C_Data (1 .. Data'Length);
      St  : HAL.I2C.I2C_Status := HAL.I2C.Ok;
   begin
      Data := [others => 0];
      if Data'Length = 0 then
         Status := DS3231_Driver.Ok;
         return;
      end if;

      Bus.Port.Mem_Read
        (Addr          => RTC_Addr,
         Mem_Addr      => HAL.UInt16 (Reg_Addr),
         Mem_Addr_Size => HAL.I2C.Memory_Size_8b,
         Data          => Buf,
         Status        => St,
         Timeout       => 50);

      if St = HAL.I2C.Ok then
         for I in Data'Range loop
            Data (I) := DS3231_Codec.U8 (Buf (I - Data'First + 1));
         end loop;
         Status := DS3231_Driver.Ok;
      else
         Status := DS3231_Driver.Err_IO;
      end if;
   end Mem_Read;

end RP2040_I2C1_Bus;
