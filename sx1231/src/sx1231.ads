with HAL;      use HAL;
with HAL.SPI;
with HAL.GPIO;

package SX1231 is

   --  Compile-time enforced constraints (impossible to pass wrong sizes)
   subtype AES_128_Key      is UInt8_Array (1 .. 16);
   subtype Node_Address     is UInt8;
   subtype Tx_Power_dBm     is Integer range -18 .. 20;
   --  64-byte AES FIFO limit minus length and destination bytes.
   subtype Payload_Length   is Natural range 0 .. 62;
   subtype Payload_Buffer   is UInt8_Array (1 .. 62);

   Broadcast_Default : constant Node_Address := 16#FF#;

   type Operating_Mode is (Sleep, Standby, Freq_Synth, RX, TX);

   type Status_Code is
     (Ok,
      Err_Bad_Chip_ID,     -- RegVersion /= 16#24#
      Err_Mode_Timeout,    -- ModeReady did not assert in time
      Err_Tx_Timeout,      -- PacketSent did not assert in time
      Err_Channel_Busy,    -- LBT RSSI stayed above threshold
      Err_Payload_Too_Big, -- > 62 bytes when AES enabled
      Err_SPI_Fault);

   type Radio_Config is record
      Frequency_Hz   : UInt32       := 915_000_000;
      Node_Addr      : Node_Address := 16#01#;
      Broadcast_Addr : Node_Address := Broadcast_Default;
      Power_dBm      : Tx_Power_dBm := 13;
      Is_HCW_Module  : Boolean      := True;
      LBT_Threshold  : Integer      := -85; -- dBm
      LBT_Timeout_Ms : Natural      := 50;
   end record;

   type Rx_Frame is record
      Dest_Addr : Node_Address   := 0;
      Length    : Payload_Length := 0;
      Data      : Payload_Buffer := (others => 0);
      RSSI_dBm  : Integer        := -127;
   end record;

   --  OOP tagged limited type: prevents accidental copying of hardware state
   type SX1231_Radio
     (SPI  : not null HAL.SPI.Any_SPI_Port;
      CS   : not null HAL.GPIO.Any_GPIO_Point;
      RST  : not null HAL.GPIO.Any_GPIO_Point;
      DIO0 : not null HAL.GPIO.Any_GPIO_Point) is tagged limited private;

   procedure Initialize
     (This   : in out SX1231_Radio;
      Config : Radio_Config;
      Status : out Status_Code);

   procedure Hard_Reset
     (This   : in out SX1231_Radio;
      Config : Radio_Config;
      Status : out Status_Code);

   procedure Set_AES_Key
     (This   : in out SX1231_Radio;
      Key    : AES_128_Key;
      Status : out Status_Code);

   procedure Disable_AES
     (This   : in out SX1231_Radio;
      Status : out Status_Code);

   procedure Transmit
     (This      : in out SX1231_Radio;
      Dest_Addr : Node_Address;
      Payload   : UInt8_Array;
      Status    : out Status_Code)
   with Pre => Payload'Length <= Payload_Length'Last;

   function Is_Payload_Ready (This : SX1231_Radio) return Boolean;

   procedure Receive
     (This   : in out SX1231_Radio;
      Frame  : out Rx_Frame;
      Status : out Status_Code);

   function Last_Packet_RSSI (This : SX1231_Radio) return Integer;

private

   type SX1231_Radio
     (SPI  : not null HAL.SPI.Any_SPI_Port;
      CS   : not null HAL.GPIO.Any_GPIO_Point;
      RST  : not null HAL.GPIO.Any_GPIO_Point;
      DIO0 : not null HAL.GPIO.Any_GPIO_Point) is tagged limited record
         Current_Mode  : Operating_Mode := Sleep;
         Cached_Config : Radio_Config;
         Last_RSSI     : Integer        := -127;
         AES_Enabled   : Boolean        := False;
   end record;

end SX1231;
