pragma SPARK_Mode (On);

with SX1231_Codec; use SX1231_Codec;

package SX1231_Net is
   pragma Elaborate_Body;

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

end SX1231_Net;
