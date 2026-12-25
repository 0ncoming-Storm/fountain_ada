pragma SPARK_Mode (Off);

with SX1231_Codec; use SX1231_Codec;

--  Hardware-agnostic SX1231H / RFM69HCW driver. All bus and timing
--  access goes through the abstract Radio_Bus interface so the driver
--  has no HAL coupling.
package SX1231_Driver is

   type Bus_Status is (Ok, Err_IO);

   type Radio_Bus is limited interface;

   --  Full-duplex SPI transfer: asserts CS low, transfers
   --  Tx_Data'Length bytes while populating Rx_Data with MISO bytes,
   --  and deasserts CS high.
   procedure SPI_Transfer
     (Bus     : in out Radio_Bus;
      Tx_Data : Byte_Array;
      Rx_Data : out Byte_Array;
      Status  : out Bus_Status) is abstract
   with Pre'Class => Tx_Data'Length >= 1
     and then Tx_Data'Length = Rx_Data'Length;

   procedure Set_Reset
     (Bus    : in out Radio_Bus;
      Active : Boolean) is abstract;

   function Read_DIO0 (Bus : Radio_Bus) return Boolean is abstract;

   procedure Delay_Us
     (Bus : in out Radio_Bus;
      Us  : Positive) is abstract;

   function Now_Ms (Bus : Radio_Bus) return U64 is abstract;

   type Status_Code is
     (Ok,
      Err_Bad_Chip_ID,
      Err_Mode_Timeout,
      Err_Tx_Timeout,
      Err_Channel_Busy,
      Err_Payload_Too_Big,
      Err_Bad_Frame,
      Err_SPI_Fault);

   type Operating_Mode is (Sleep, Standby, Freq_Synth, RX, TX);

   type Radio_Config is record
      Frequency_Hz      : SX1231_Codec.Frequency_Hz :=
        915_000_000;
      Node_Addr         : U8 := 16#01#;
      Broadcast_Addr    : U8 := 16#FF#;
      Power_dBm         : Tx_Power_dBm := 13;
      Is_HCW            : Boolean := True;
      LBT_Threshold_dBm : Integer := -85;
      LBT_Timeout_Ms    : Natural := 50;
      AES_Enabled       : Boolean := False;
   end record;

   type Radio is tagged limited private;

   --  Hardware reset, chip ID check, 915 MHz GFSK packet setup and RX.
   procedure Initialize
     (R      : in out Radio;
      Bus    : in out Radio_Bus'Class;
      Config : Radio_Config;
      Status : out Status_Code);

   --  Listen-before-talk check, FIFO burst write, TX, then unconditional
   --  PA and DIO cleanup back to RX.
   procedure Transmit
     (R         : in out Radio;
      Bus       : in out Radio_Bus'Class;
      Dest_Addr : U8;
      Payload   : Byte_Array;
      Status    : out Status_Code);

   function Is_Payload_Ready
     (R   : in out Radio;
      Bus : in out Radio_Bus'Class) return Boolean;

   --  Drain one packet from the FIFO while leaving the radio in RX.
   procedure Receive
     (R           : in out Radio;
      Bus         : in out Radio_Bus'Class;
      Dest_Addr   : out U8;
      Payload     : out FIFO_Buffer;
      Payload_Len : out Payload_Length;
      Status      : out Status_Code);

   function Last_RSSI_dBm (R : Radio) return Integer;

   function Current_Mode (R : Radio) return Operating_Mode;

private

   type Radio is tagged limited record
      Config    : Radio_Config := (others => <>);
      PA        : PA_Config := (others => <>);
      Last_RSSI : Integer := -127;
      Mode      : Operating_Mode := Sleep;
   end record;

end SX1231_Driver;
