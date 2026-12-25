pragma SPARK_Mode (On);

with SX1231_Codec; use SX1231_Codec;

package SX1231_Net is

   use type U8;

   --  Wire format: a 3-byte header inside the radio payload.
   --    [1] Ctrl: bit 7 = kind (0 = DATA, 1 = ACK), bits 6 .. 0 reserved
   --               and must be zero.
   --    [2] Src:  sender node address.
   --    [3] Seq:  sequence number, wraps modulo 256.
   --    [4 ..]    payload (DATA only).
   Header_Size : constant := 3;
   Max_Net_Payload : constant := SX1231_Codec.Max_Plain_Payload - 3;
   Max_Frame_Size : constant := Header_Size + Max_Net_Payload;

   Header_Ctrl_Index : constant := 1;
   Header_Src_Index  : constant := 2;
   Header_Seq_Index  : constant := 3;

   Ctrl_Kind_Mask     : constant U8 := 16#80#;
   Ctrl_Reserved_Mask : constant U8 := 16#7F#;

   subtype Net_Length is Natural range 0 .. Max_Net_Payload;
   subtype Net_Buffer is Byte_Array (1 .. Max_Net_Payload);
   subtype Frame_Buffer is Byte_Array (1 .. Max_Frame_Size);

   --  Receiver ring capacity: this many new DATA frames can wait unread
   --  before the receiver refuses new DATA.
   Max_Rx_Buffered : constant := 4;

   --  Per-peer dedupe table. Entries are used at most once per Src.
   --  Next_Evict is the deterministic round-robin slot for a new peer
   --  when the table is full.
   Max_Peers : constant := 8;

   type Peer_Entry is record
      Src      : U8 := 0;
      Last_Seq : U8 := 0;
      Used     : Boolean := False;
   end record;

   type Peer_Array is array (1 .. Max_Peers) of Peer_Entry;

   type Peer_Table is record
      Entries    : Peer_Array :=
        [others => (Src => 0, Last_Seq => 0, Used => False)];
      Next_Evict : Natural range 1 .. Max_Peers := 1;
   end record;

   function Peer_Table_Invariant (T : Peer_Table) return Boolean is
     ((for all I in Peer_Array'Range =>
         (if T.Entries (I).Used
          then True
          else T.Entries (I).Src = 0
            and then T.Entries (I).Last_Seq = 0))
      and then
      (for all I in Peer_Array'Range =>
         (for all J in Peer_Array'Range =>
            (if I /= J
               and then T.Entries (I).Used
               and then T.Entries (J).Used
             then T.Entries (I).Src /= T.Entries (J).Src
             else True))));

   --  Abstract radio interface. The link engine only uses these three
   --  operations; implementations map them to a packet radio driver.
   --  Dest is the radio frame destination address (separate from the
   --  net header, which carries Src for the return path).
   type Tx_Result is (Tx_Sent, Tx_Channel_Busy, Tx_Error, Tx_Fault);
   type Rx_Result is (Rx_Frame, Rx_Empty, Rx_Fault);

   type Link_Radio is limited interface;

   procedure Send_Frame
     (L     : in out Link_Radio;
      Dest  : U8;
      Frame : Byte_Array;
      St    : out Tx_Result) is abstract
   with Global => null;

   --  Rssi_dBm is the dBm estimate for the returned frame. The value
   --  -127 means none/unknown and matches the driver's Last_RSSI
   --  initial value. On Rx_Empty or Rx_Fault the implementation must
   --  set Rssi_dBm to -127.
   procedure Recv_Frame
     (L        : in out Link_Radio;
      Dest     : out U8;
      Frame    : out Frame_Buffer;
      Len      : out Natural;
      Rssi_dBm : out Integer;
      St       : out Rx_Result) is abstract
   with Global => null;

   function Now_Ms (L : Link_Radio) return U64 is abstract
   with Global => null;

   type Net_Config is record
      Node_Addr      : U8 := 16#01#;
      Broadcast_Addr : U8 := 16#FF#;
      Ack_Window_Ms  : Natural range 1 .. 1000 := 30;
      Max_Attempts   : Natural range 1 .. 10 := 3;
      Retry_Gap_Ms   : Natural range 0 .. 100 := 5;
   end record;

   type Link_Event is
     (Nothing, Data_Received, Duplicate_Dropped, Send_Completed);

   type Delivery_Status is
     (Pending, Delivered, No_Ack, Channel_Busy, Err_Radio);

   type Submit_Status is
     (Submitted, Err_Busy, Err_Too_Long, Err_Radio_Fault);

   type Fetch_Status is (Fetched, No_Data);

   type Link is tagged limited private;

   --  Proof model: at most one acknowledged send is in flight at a time.
   function Outstanding_Sends (L : Link) return Natural
   with Ghost;

   function Link_Invariant (L : Link) return Boolean
   with Ghost;

   procedure Configure (L : in out Link; Config : Net_Config)
   with Global => null,
        Pre'Class => Config.Node_Addr /= Config.Broadcast_Addr,
        Post => Link_Invariant (L);

   procedure Start_Send
     (L       : in out Link;
      Dest    : U8;
      Payload : Byte_Array;
      St      : out Submit_Status)
   with Pre'Class => Link_Invariant (L)
     and then (Payload'Last < Natural'Last
               or else Payload'First >= 1),
        Global => null,
        Post =>
          Link_Invariant (L)
          and then Outstanding_Sends (L) <= 1
          and then
            (if St = Submitted then Outstanding_Sends (L) = 1);

   --  Drive the link once: drain incoming frames and advance timers.
   --  Never blocks and never calls a delay.
   procedure Service
     (L     : in out Link;
      Radio : in out Link_Radio'Class;
      Event : out Link_Event)
   with Pre'Class => Link_Invariant (L),
        Global => null,
        Post =>
          Link_Invariant (L)
          and then Outstanding_Sends (L) <= 1;

   function Send_Result (L : Link) return Delivery_Status
   with Pre'Class => Link_Invariant (L),
        Global => null;

   --  Dequeue the oldest buffered DATA frame, or return No_Data with
   --  zeroed outputs when the receive ring is empty. Rssi_dBm is the
   --  slot's stored dBm estimate on Fetched and -127 on No_Data.
   procedure Get_Received
     (L        : in out Link;
      Src      : out U8;
      Payload  : out Net_Buffer;
      Len      : out Net_Length;
      Rssi_dBm : out Integer;
      St       : out Fetch_Status)
   with Pre'Class => Link_Invariant (L),
        Global => null,
        Post =>
          Link_Invariant (L)
          and then
            (if St = No_Data then
                Src = 0
                and then Len = 0
                and then Rssi_dBm = -127
                and then
                  (for all I in Net_Buffer'Range => Payload (I) = 0));

   --  Clear a radio fault so sends can be accepted again. Dedupe
   --  history and any unread received frames are preserved.
   procedure Reinitialize (L : in out Link)
   with Pre'Class => Link_Invariant (L),
        Global => null,
        Post => Link_Invariant (L);

private

   subtype Rx_Offset is Natural range 0 .. Max_Rx_Buffered - 1;
   subtype Rx_Count_Type is Natural range 0 .. Max_Rx_Buffered;
   type Rx_Slot_Index is range 1 .. Max_Rx_Buffered;

   function Next_Rx_Slot
     (I : Rx_Slot_Index) return Rx_Slot_Index
   is (if I = Max_Rx_Buffered then 1 else I + 1);

   function Rx_Slot_Of
     (Head : Rx_Slot_Index; Offset : Rx_Offset) return Rx_Slot_Index
   is
     (case Offset is
         when 0 => Head,
         when 1 => Next_Rx_Slot (Head),
         when 2 => Next_Rx_Slot (Next_Rx_Slot (Head)),
         when 3 => Next_Rx_Slot (Next_Rx_Slot (Next_Rx_Slot (Head))));

   function Rx_Count_Offset
     (Count : Rx_Count_Type) return Rx_Offset
   is
     (case Count is
         when 0 => 0,
         when 1 => 1,
         when 2 => 2,
         when 3 => 3,
         when 4 => 0);

   type Rx_Slot is record
      Valid    : Boolean := False;
      Src      : U8 := 0;
      Len      : Net_Length := 0;
      Rssi_dBm : Integer := -127;
      Payload  : Net_Buffer := [others => 0];
   end record;

   type Rx_Slot_Array is array (Rx_Slot_Index) of Rx_Slot;

   type Send_State is
     (Idle, Waiting_Ack, Retry_Gap, Delivered, Failed);

   type Link is tagged limited record
      Cfg              : Net_Config := (others => <>);
      State            : Send_State := Idle;
      Result           : Delivery_Status := Pending;
      Tx_Dest          : U8 := 0;
      Tx_Seq           : U8 := 0;
      Next_Seq         : U8 := 0;
      Tx_Payload       : Net_Buffer := [others => 0];
      Tx_Len           : Net_Length := 0;
      Attempts         : Natural range 0 .. 10 := 0;
      Busy_Count       : Natural range 0 .. 10 := 0;
      Attempt_Pending  : Boolean := False;
      Sent_At          : U64 := 0;
      Gap_Started      : U64 := 0;
      Faulted          : Boolean := False;
      Peers            : Peer_Table;
      Rx_Head          : Rx_Slot_Index := 1;
      Rx_Tail          : Rx_Slot_Index := 1;
      Rx_Count         : Natural range 0 .. Max_Rx_Buffered := 0;
      Rx_Slots         : Rx_Slot_Array :=
        [others => (Valid => False, Src => 0, Len => 0,
                    Rssi_dBm => -127, Payload => [others => 0])];
      Data_Pending     : Boolean := False;
      Dup_Pending      : Boolean := False;
      Complete_Pending : Boolean := False;
   end record;

end SX1231_Net;
