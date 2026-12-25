with RP.I2C_Master;
with DS3231_Codec;
with DS3231_Driver;

--  I2C1 adapter that connects the DS3231 driver to the RP2040 HAL.
--  Pins: GPIO2 = SDA, GPIO3 = SCL (I2C1 on the Feather RP2040).
--  Address: the HAL address includes the R/W bit, so 7-bit 0x68 is 0xD0.
package RP2040_DS3231_Bus is

   --  The DS3231 supports 100 kHz and 400 kHz fast mode only.
   subtype DS3231_Baudrate is Positive
     with Static_Predicate => DS3231_Baudrate in 100_000 | 400_000;

   type RP2040_Bus (Port : access RP.I2C_Master.I2C_Master_Port) is
     new DS3231_Driver.I2C_Bus with null record;

   --  Configure GPIO2/3 as I2C1 and set the bus speed (default 400 kHz).
   procedure Configure_Bus
     (Bus      : in out RP2040_Bus;
      Baudrate : DS3231_Baudrate := 400_000);

   --  Change the I2C bus speed at runtime (100 kHz or 400 kHz).
   procedure Set_Baudrate
     (Bus      : in out RP2040_Bus;
      Baudrate : DS3231_Baudrate := 400_000);

   --  Write a register burst to the DS3231 address.
   overriding
   procedure Mem_Write
     (Bus      : in out RP2040_Bus;
      Reg_Addr : DS3231_Codec.U8;
      Data     : DS3231_Codec.Byte_Array;
      Status   : out DS3231_Driver.IO_Status);

   --  Read a register burst from the DS3231 address.
   overriding
   procedure Mem_Read
     (Bus      : in out RP2040_Bus;
      Reg_Addr : DS3231_Codec.U8;
      Data     : out DS3231_Codec.Byte_Array;
      Status   : out DS3231_Driver.IO_Status);

end RP2040_DS3231_Bus;
