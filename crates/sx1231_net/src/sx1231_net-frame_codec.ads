pragma SPARK_Mode (On);

package SX1231_Net.Frame_Codec is

   type Frame_Kind is (Data_Frame, Ack_Frame);

   --  Encode a net frame. Ctrl bit 7 carries the kind, bits 6 .. 0 are
   --  reserved and always zero. ACK frames carry no payload. On failure
   --  the frame is fully zeroed and Len = 0.
   procedure Encode_Frame
     (Kind    : Frame_Kind;
      Src     : U8;
      Seq     : U8;
      Payload : Byte_Array;
      Frame   : out SX1231_Net.Frame_Buffer;
      Len     : out Natural;
      Enc_Ok  : out Boolean)
   with Pre => Payload'Last < Natural'Last
     or else Payload'First >= 1,
        Post =>
          (Enc_Ok =
             (Payload'Length <= SX1231_Net.Max_Net_Payload
              and then
                (Kind /= Ack_Frame or else Payload'Length = 0)))
          and then
            (if Enc_Ok then
               Len = SX1231_Net.Header_Size + Payload'Length
               and then
                 Frame (SX1231_Net.Header_Ctrl_Index) =
                   (if Kind = Ack_Frame then 16#80# else 16#00#)
               and then Frame (SX1231_Net.Header_Src_Index) = Src
               and then Frame (SX1231_Net.Header_Seq_Index) = Seq
               and then
                 (for all K in 1 .. Payload'Length =>
                    Frame (SX1231_Net.Header_Size + K) =
                      Payload (Payload'First + (K - 1)))
               and then
                 (for all I in Len + 1 .. SX1231_Net.Max_Frame_Size =>
                    Frame (I) = 0)
             else
               Len = 0
               and then
                 (for all I in SX1231_Net.Frame_Buffer'Range =>
                    Frame (I) = 0));

   --  Validate and split a raw net frame. Decode_Ok holds exactly when
   --  the length is in range, the reserved Ctrl bits are zero, and an
   --  ACK frame carries no payload (Raw_Len = Header_Size). On failure
   --  every output is zeroed and Kind = Data_Frame.
   procedure Decode_Frame
     (Raw         : Byte_Array;
      Raw_Len     : Natural;
      Kind        : out Frame_Kind;
      Src         : out U8;
      Seq         : out U8;
      Payload     : out SX1231_Net.Net_Buffer;
      Payload_Len : out SX1231_Net.Net_Length;
      Decode_Ok   : out Boolean)
   with Pre => Raw'Last < Natural'Last
     or else Raw'First >= 1,
        Post =>
          (Decode_Ok =
             (Raw_Len in SX1231_Net.Header_Size .. SX1231_Net.Max_Frame_Size
              and then Raw_Len <= Raw'Length
              and then
                (Raw (Raw'First) and SX1231_Net.Ctrl_Reserved_Mask) = 0
              and then
                ((Raw (Raw'First) and SX1231_Net.Ctrl_Kind_Mask) = 0
                 or else Raw_Len = SX1231_Net.Header_Size)))
          and then
            (if Decode_Ok then
               Kind =
                 (if (Raw (Raw'First) and SX1231_Net.Ctrl_Kind_Mask) /= 0
                  then Ack_Frame else Data_Frame)
               and then Src = Raw (Raw'First + 1)
               and then Seq = Raw (Raw'First + 2)
               and then Payload_Len = Raw_Len - SX1231_Net.Header_Size
               and then
                 (for all K in 1 .. Payload_Len =>
                    Payload (K) =
                      Raw (Raw'First + SX1231_Net.Header_Size + (K - 1)))
             else
               Kind = Data_Frame
               and then Src = 0
               and then Seq = 0
               and then Payload_Len = 0
               and then
                 (for all I in SX1231_Net.Net_Buffer'Range =>
                    Payload (I) = 0));

end SX1231_Net.Frame_Codec;
