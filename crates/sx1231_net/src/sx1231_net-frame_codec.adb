pragma SPARK_Mode (On);

with Interfaces; use Interfaces;

package body SX1231_Net.Frame_Codec is

   procedure Encode_Frame
     (Kind    : Frame_Kind;
      Src     : U8;
      Seq     : U8;
      Payload : Byte_Array;
      Frame   : out SX1231_Net.Frame_Buffer;
      Len     : out Natural;
      Enc_Ok  : out Boolean)
   is
   begin
      Frame := [others => 0];
      Len := 0;
      Enc_Ok := False;

      if Payload'Length > SX1231_Net.Max_Net_Payload
        or else (Kind = Ack_Frame and then Payload'Length /= 0)
      then
         return;
      end if;

      Enc_Ok := True;
      Len := SX1231_Net.Header_Size + Payload'Length;
      Frame (SX1231_Net.Header_Ctrl_Index) :=
        (if Kind = Ack_Frame then 16#80# else 16#00#);
      Frame (SX1231_Net.Header_Src_Index) := Src;
      Frame (SX1231_Net.Header_Seq_Index) := Seq;
      for K in 1 .. Payload'Length loop
         pragma Loop_Invariant
           (Frame (SX1231_Net.Header_Ctrl_Index) =
              (if Kind = Ack_Frame then 16#80# else 16#00#)
            and then Frame (SX1231_Net.Header_Src_Index) = Src
            and then Frame (SX1231_Net.Header_Seq_Index) = Seq);
         pragma Loop_Invariant
           (for all J in 1 .. K - 1 =>
              Frame (SX1231_Net.Header_Size + J) =
                Payload (Payload'First + (J - 1)));
         pragma Loop_Invariant
           (for all J in SX1231_Net.Header_Size + K
                            .. SX1231_Net.Max_Frame_Size =>
              Frame (J) = 0);
         pragma Loop_Variant (Increases => K);
         Frame (SX1231_Net.Header_Size + K) :=
           Payload (Payload'First + (K - 1));
      end loop;
   end Encode_Frame;

   procedure Decode_Frame
     (Raw         : Byte_Array;
      Raw_Len     : Natural;
      Kind        : out Frame_Kind;
      Src         : out U8;
      Seq         : out U8;
      Payload     : out SX1231_Net.Net_Buffer;
      Payload_Len : out SX1231_Net.Net_Length;
      Decode_Ok   : out Boolean)
   is
      Ctrl : U8;
   begin
      Kind := Data_Frame;
      Src := 0;
      Seq := 0;
      Payload := [others => 0];
      Payload_Len := 0;
      Decode_Ok := False;

      if Raw_Len not in SX1231_Net.Header_Size
                       .. SX1231_Net.Max_Frame_Size
        or else Raw_Len > Raw'Length
      then
         return;
      end if;

      Ctrl := Raw (Raw'First);
      if (Ctrl and SX1231_Net.Ctrl_Reserved_Mask) /= 0 then
         return;
      end if;
      if (Ctrl and SX1231_Net.Ctrl_Kind_Mask) /= 0
        and then Raw_Len > SX1231_Net.Header_Size
      then
         return;
      end if;

      Decode_Ok := True;
      Kind := (if (Ctrl and SX1231_Net.Ctrl_Kind_Mask) /= 0
               then Ack_Frame else Data_Frame);
      Src := Raw (Raw'First + 1);
      Seq := Raw (Raw'First + 2);
      Payload_Len := Raw_Len - SX1231_Net.Header_Size;
      for K in 1 .. Payload_Len loop
         pragma Loop_Invariant
           (for all J in 1 .. K - 1 =>
              Payload (J) =
                Raw (Raw'First + SX1231_Net.Header_Size + (J - 1)));
         pragma Loop_Variant (Increases => K);
         Payload (K) :=
           Raw (Raw'First + SX1231_Net.Header_Size + (K - 1));
      end loop;
   end Decode_Frame;

end SX1231_Net.Frame_Codec;
