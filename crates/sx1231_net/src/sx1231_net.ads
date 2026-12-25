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

end SX1231_Net;
