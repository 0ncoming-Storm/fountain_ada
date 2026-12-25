with RP.I2C_Master;
with SH1107_Codec;
with SH1107_Driver;

--  I2C1 adapter that connects the SH1107 driver to the RP2040 HAL.
--  Pins: GPIO2 = SDA, GPIO3 = SCL (I2C1 on the Feather RP2040).
--  Address: the HAL address includes the R/W bit, so 7-bit 0x3C is 0x78.
package RP2040_I2C_Writer is
   type RP2040_Writer (Port : access RP.I2C_Master.I2C_Master_Port) is
     new SH1107_Driver.I2C_Writer with null record;

   --  Configure GPIO2/3 as I2C1 and start the bus at 100 kHz.
   procedure Configure_Bus;

   --  Change the I2C bus speed at runtime (100_000, 400_000, or 1_000_000).
   procedure Set_Baudrate (Baudrate : Natural);

   --  Send one I2C write to the display address.
   overriding
   procedure Write
     (Port   : in out RP2040_Writer;
      Data   : SH1107_Codec.Byte_Array;
      Status : out SH1107_Driver.Write_Status);
end RP2040_I2C_Writer;
