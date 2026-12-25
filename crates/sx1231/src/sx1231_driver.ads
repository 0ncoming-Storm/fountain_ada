pragma SPARK_Mode (On);
--  'Old on an accessor function call appears inside conditional
--  postconditions; this legality pragma does not affect the proof.
pragma Unevaluated_Use_Of_Old (Allow);

with SX1231_Codec; use SX1231_Codec;

--  Hardware-agnostic SX1231H / RFM69HCW driver. All bus and timing
--  access goes through the abstract Radio_Bus interface so the driver
--  has no HAL coupling.
package SX1231_Driver is

   use type U8;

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
     and then Tx_Data'Length = Rx_Data'Length,
        Global => null;

   procedure Set_Reset
     (Bus    : in out Radio_Bus;
      Active : Boolean) is abstract
   with Global => null;

   function Read_DIO0 (Bus : Radio_Bus) return Boolean is abstract
   with Global => null;

   procedure Delay_Us
     (Bus : in out Radio_Bus;
      Us  : Positive) is abstract
   with Global => null;

   function Now_Ms (Bus : Radio_Bus) return U64 is abstract
   with Global => null;

   type Status_Code is
     (Ok,
      Err_Bad_Chip_ID,
      Err_Mode_Timeout,
      Err_Tx_Timeout,
      Err_Channel_Busy,
      Err_Payload_Too_Big,
      Err_Bad_Frame,
      Err_SPI_Fault);

   --  Unknown means a bus failure made the true chip mode unknowable.
   --  When Current_Mode returns Unknown the radio must be initialized
   --  again before further use.
   type Operating_Mode is (Sleep, Standby, Freq_Synth, RX, TX, Unknown);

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
      AES_Key           : AES_128_Key := [others => 0];
   end record;

   type Radio is tagged limited private;

   --  Hardware reset, chip ID check, 915 MHz GFSK packet setup and RX.
   procedure Initialize
     (R      : in out Radio;
      Bus    : in out Radio_Bus'Class;
      Config : Radio_Config;
      Status : out Status_Code)
   with Global => null,
        Post =>
          (if Status = Status_Code'(Ok) then
              Current_Mode (R) = RX
              and then Last_RSSI_dBm (R) = -127
           else
              Current_Mode (R) = Unknown);

   --  Write the 128-bit AES key into the key registers. On success the
   --  mode is unchanged; on a bus failure the true chip mode cannot be
   --  known, so Current_Mode becomes Unknown and Initialize must be
   --  called again.
   procedure Set_AES_Key
     (R      : in out Radio;
      Bus    : in out Radio_Bus'Class;
      Key    : AES_128_Key;
      Status : out Status_Code)
   with Global => null,
        Pre'Class => Current_Mode (R) /= TX,
        Post =>
          Status in Status_Code'(Ok) | Status_Code'(Err_SPI_Fault)
          and then
            (if Status = Status_Code'(Ok) then
                Current_Mode (R) = Current_Mode (R)'Old)
          and then
            (if Status = Status_Code'(Err_SPI_Fault) then
                Current_Mode (R) = Unknown);

   --  Listen-before-talk check, FIFO burst write, TX, then unconditional
   --  PA and DIO cleanup back to RX. Status reports the root cause of a
   --  failed TX attempt (for example Err_Tx_Timeout) even when the
   --  cleanup also fails. A cleanup fault is reported through
   --  Current_Mode = Unknown instead of masking the root cause, and only
   --  becomes Status = Err_SPI_Fault when the attempt itself succeeded.
   --  Call Initialize again whenever Current_Mode returns Unknown.
   procedure Transmit
     (R         : in out Radio;
      Bus       : in out Radio_Bus'Class;
      Dest_Addr : U8;
      Payload   : Byte_Array;
      Status    : out Status_Code)
   with Global => null,
        Pre'Class => Payload'Last < Natural'Last
          or else Payload'First >= 1,
        Post =>
          Status in Status_Code'(Ok) |
                      Status_Code'(Err_Tx_Timeout) |
                      Status_Code'(Err_Channel_Busy) |
                      Status_Code'(Err_Payload_Too_Big) |
                      Status_Code'(Err_SPI_Fault)
          and then
            (if Status = Status_Code'(Ok) then
                Current_Mode (R) = RX)
          and then
            (if Status = Status_Code'(Err_Payload_Too_Big) then
                Current_Mode (R) = Current_Mode (R)'Old
                and then
                  Last_RSSI_dBm (R) = Last_RSSI_dBm (R)'Old)
          and then
            (if Status = Status_Code'(Err_Channel_Busy) then
                Current_Mode (R) = Current_Mode (R)'Old)
          and then
            (if Status = Status_Code'(Err_Tx_Timeout) then
                Current_Mode (R) in RX | Unknown)
          and then
            (if Current_Mode (R) = Unknown
               and then Current_Mode (R)'Old /= Unknown
             then
                Status in Status_Code'(Err_Tx_Timeout) |
                          Status_Code'(Err_SPI_Fault));

   --  The public API keeps its in-out function signature. SPARK forbids
   --  in-out function parameters, so this thin wrapper is SPARK_Mode Off;
   --  the proved helper Poll_Payload_Ready does the actual bus access.
   --  The wrapper never touches R, so mode and RSSI are unchanged.
   function Is_Payload_Ready
     (R   : in out Radio;
      Bus : in out Radio_Bus'Class) return Boolean
   with SPARK_Mode => Off,
        Post =>
          Current_Mode (R) = Current_Mode (R)'Old
          and then Last_RSSI_dBm (R) = Last_RSSI_dBm (R)'Old;

   --  Drain one packet from the FIFO while leaving the radio in RX.
   --  No packet ready returns Err_Bad_Frame; a bus failure while checking
   --  readiness returns Err_SPI_Fault. When decode succeeded but the final
   --  return-to-RX write fails (Status = Err_SPI_Fault), the received frame
   --  is discarded — the outputs are zeroed by contract.
   --  Status reports the first (root-cause) error and is never masked by
   --  a later recovery failure. A corrupt length byte or corrupt frame is
   --  recovered by passing through Standby, which clears the FIFO and the
   --  latched PayloadReady flag. If the radio cannot be returned to RX,
   --  Status keeps the root cause and Current_Mode becomes Unknown; if
   --  the only failure is the return to RX itself, Status is Err_SPI_Fault.
   --  Call Initialize again whenever Current_Mode returns Unknown.
   procedure Receive
     (R           : in out Radio;
      Bus         : in out Radio_Bus'Class;
      Dest_Addr   : out U8;
      Payload     : out FIFO_Buffer;
      Payload_Len : out Payload_Length;
      Status      : out Status_Code)
   with Global => null,
        Pre'Class => Current_Mode (R) /= TX,
        Post =>
          Status in Status_Code'(Ok) |
                      Status_Code'(Err_Bad_Frame) |
                      Status_Code'(Err_SPI_Fault)
          and then
            (if Status = Status_Code'(Ok) then
                Current_Mode (R) = RX
                and then Payload_Len <= Max_Plain_Payload)
          and then
            (if Status /= Status_Code'(Ok) then
                Dest_Addr = 0
                and then Payload_Len = 0
                and then
                  (for all I in FIFO_Buffer'Range =>
                     Payload (I) = 0))
          and then
            (Current_Mode (R) = Current_Mode (R)'Old
             or else Current_Mode (R) in RX | Unknown);

   function Last_RSSI_dBm (R : Radio) return Integer
   with Global => null;

   --  Last known operating mode of the radio. Returns Unknown after a
   --  bus failure that leaves the true mode unknowable; Initialize must
   --  then be called again before further use.
   function Current_Mode (R : Radio) return Operating_Mode
   with Global => null;

private

   type Radio is tagged limited record
      Config    : Radio_Config := (others => <>);
      PA        : PA_Config := (others => <>);
      Last_RSSI : Integer := -127;
      Mode      : Operating_Mode := Sleep;
   end record;

end SX1231_Driver;
