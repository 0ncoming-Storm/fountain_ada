with HAL;
with HAL.I2C;
with RP.Device;
with RP.GPIO; use RP.GPIO;

package body RP2040_I2C_Writer is
   use type HAL.I2C.I2C_Status;

   --  HAL.I2C addresses include the R/W bit in bit 0. RP.I2C_Master shifts
   --  the address right by 1 before writing it to IC_TAR (7-bit register).
   OLED_Addr : constant HAL.I2C.I2C_Address :=
     HAL.I2C.I2C_Address (Natural (SH1107_Codec.I2C_Address) * 2);

   procedure Configure_Bus is
      SDA : constant GPIO_Point := (Pin => 2);
      SCL : constant GPIO_Point := (Pin => 3);
   begin
      SDA.Configure (Input, Pull_Up, RP.GPIO.I2C, Schmitt => True);
      SCL.Configure (Input, Pull_Up, RP.GPIO.I2C, Schmitt => True);
      --  GPIO2/GPIO3 map to I2C1 (SDA/SCL) on RP2040.
      RP.Device.I2CM_1.Configure (Baudrate => 100_000);
   end Configure_Bus;

   procedure Set_Baudrate (Baudrate : Natural) is
   begin
      RP.Device.I2CM_1.Configure (Baudrate => Baudrate);
   end Set_Baudrate;

   overriding procedure Write
     (Port   : in out RP2040_Writer; Data : SH1107_Codec.Byte_Array;
      Status :    out SH1107_Driver.Write_Status)
   is
      Buf : HAL.I2C.I2C_Data (1 .. Data'Length);
      St  : HAL.I2C.I2C_Status;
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
end RP2040_I2C_Writer;
