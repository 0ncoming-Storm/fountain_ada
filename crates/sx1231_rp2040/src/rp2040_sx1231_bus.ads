with RP.GPIO;
with RP.SPI;
with SX1231_Codec;
with SX1231_Driver;

--  SPI1 adapter that connects the SX1231 driver to the RP2040 HAL.
--  Adafruit Feather RP2040 RFM69 pinout:
--    SCK = GPIO14, MOSI = GPIO15, MISO = GPIO8 (SPI1)
--    CS = GPIO16, RST = GPIO17, DIO0 = GPIO21
package RP2040_SX1231_Bus is

   type RP2040_Bus (Port : access RP.SPI.SPI_Port) is
     new SX1231_Driver.Radio_Bus with record
        CS   : RP.GPIO.GPIO_Point := (Pin => 16);
        RST  : RP.GPIO.GPIO_Point := (Pin => 17);
        DIO0 : RP.GPIO.GPIO_Point := (Pin => 21);
     end record;

   --  Configure SPI1, CS (initially high), RST (initially low), and DIO0.
   procedure Configure_Bus (Bus : in out RP2040_Bus);

   overriding
   procedure SPI_Transfer
     (Bus     : in out RP2040_Bus;
      Tx_Data : SX1231_Codec.Byte_Array;
      Rx_Data : out SX1231_Codec.Byte_Array;
      Status  : out SX1231_Driver.Bus_Status);

   overriding
   procedure Set_Reset
     (Bus    : in out RP2040_Bus;
      Active : Boolean);

   overriding
   function Read_DIO0 (Bus : RP2040_Bus) return Boolean;

   overriding
   procedure Delay_Us
     (Bus : in out RP2040_Bus;
      Us  : Positive);

   overriding
   function Now_Ms (Bus : RP2040_Bus) return SX1231_Codec.U64;

end RP2040_SX1231_Bus;
