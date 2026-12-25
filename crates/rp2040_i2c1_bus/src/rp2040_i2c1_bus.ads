with RP.I2C_Master;
with SH1107_Codec;
with SH1107_Driver;
with DS3231_Codec;
with DS3231_Driver;

--  Shared I2C1 adapter that connects the SH1107 OLED driver and the
--  DS3231 RTC driver to the RP2040 HAL.
--  Pins: GPIO2 = SDA, GPIO3 = SCL (I2C1 on the Feather RP2040).
--  The bus cap is 400 kHz because the DS3231 is fast-mode-only up to
--  400 kHz, even though the SH1107 supports faster clocks.
package RP2040_I2C1_Bus is
   subtype I2C1_Baudrate is Positive
     with Static_Predicate => I2C1_Baudrate in 100_000 | 400_000;

   type I2C1_Bus (Port : access RP.I2C_Master.I2C_Master_Port) is
     new SH1107_Driver.I2C_Writer
     and DS3231_Driver.I2C_Bus with null record;

   --  Configure GPIO2/3 as I2C1 and set the bus speed (default 400 kHz).
   --  This is the only place the shared bus pins and baudrate are set.
   procedure Configure_Bus (Bus : in out I2C1_Bus;
                            Baudrate : I2C1_Baudrate := 400_000);

   --  Change the I2C bus speed at runtime (100 kHz or 400 kHz).
   procedure Set_Baudrate  (Bus : in out I2C1_Bus;
                            Baudrate : I2C1_Baudrate := 400_000);

   --  Send one I2C write to the display address.
   overriding procedure Write (Port : in out I2C1_Bus;
     Data : SH1107_Codec.Byte_Array;
     Status : out SH1107_Driver.Write_Status);

   --  Write a register burst to the DS3231 address.
   overriding procedure Mem_Write (Bus : in out I2C1_Bus;
     Reg_Addr : DS3231_Codec.U8; Data : DS3231_Codec.Byte_Array;
     Status : out DS3231_Driver.IO_Status);

   --  Read a register burst from the DS3231 address.
   overriding procedure Mem_Read (Bus : in out I2C1_Bus;
     Reg_Addr : DS3231_Codec.U8; Data : out DS3231_Codec.Byte_Array;
     Status : out DS3231_Driver.IO_Status);
end RP2040_I2C1_Bus;
