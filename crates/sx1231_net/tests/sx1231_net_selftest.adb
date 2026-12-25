with Ada.Text_IO; use Ada.Text_IO;
with Interfaces;
with SX1231_Codec; use SX1231_Codec;
with SX1231_Net; use SX1231_Net;
with SX1231_Net.Frame_Codec; use SX1231_Net.Frame_Codec;

procedure SX1231_Net_Selftest is

   use type Interfaces.Unsigned_8;

   procedure Check (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         Put_Line ("FAIL: " & Message);
         raise Program_Error with Message;
      end if;
   end Check;

   procedure Test_Frame_Codec is
      Empty   : constant Byte_Array (1 .. 0) := [others => 0];
      P59     : Byte_Array (1 .. Max_Net_Payload);
      Frame   : Frame_Buffer := [others => 0];
      Len     : Natural := 999;
      Enc_Ok  : Boolean := False;
      Kind    : Frame_Kind := Ack_Frame;
      Src     : U8 := 99;
      Seq     : U8 := 99;
      Out_Buf : Net_Buffer := [others => 0];
      Out_Len : Net_Length := 59;
      Dec_Ok  : Boolean := False;
      Raw     : Byte_Array (1 .. Max_Frame_Size) := [others => 0];
   begin
      --  0-byte DATA payload round-trip.
      Encode_Frame (Data_Frame, 16#02#, 16#07#, Empty, Frame, Len, Enc_Ok);
      Check (Enc_Ok, "encode empty ok");
      Check (Len = Header_Size, "encode empty len");
      Check (Frame (1) = 16#00#, "encode empty ctrl");
      Check (Frame (2) = 16#02#, "encode empty src");
      Check (Frame (3) = 16#07#, "encode empty seq");
      Check ((for all I in 4 .. Max_Frame_Size => Frame (I) = 0),
             "encode empty tail zero");

      Decode_Frame
        (Raw         => Frame (1 .. Len),
         Raw_Len     => Len,
         Kind        => Kind,
         Src         => Src,
         Seq         => Seq,
         Payload     => Out_Buf,
         Payload_Len => Out_Len,
         Decode_Ok   => Dec_Ok);
      Check (Dec_Ok, "decode empty ok");
      Check (Kind = Data_Frame and then Src = 16#02# and then Seq = 16#07#,
             "decode empty fields");
      Check (Out_Len = 0, "decode empty len");
      Check ((for all I in Out_Buf'Range => Out_Buf (I) = 0),
             "decode empty payload zero");

      --  0-byte ACK round-trip.
      Encode_Frame (Ack_Frame, 16#05#, 16#FE#, Empty, Frame, Len, Enc_Ok);
      Check (Enc_Ok, "encode ack ok");
      Check (Len = Header_Size, "encode ack len");
      Check (Frame (1) = 16#80#, "encode ack ctrl");
      Decode_Frame
        (Raw         => Frame (1 .. Len),
         Raw_Len     => Len,
         Kind        => Kind,
         Src         => Src,
         Seq         => Seq,
         Payload     => Out_Buf,
         Payload_Len => Out_Len,
         Decode_Ok   => Dec_Ok);
      Check (Dec_Ok and then Kind = Ack_Frame, "decode ack kind");
      Check (Src = 16#05# and then Seq = 16#FE#, "decode ack fields");

      --  59-byte maximum payload round-trip.
      for I in P59'Range loop
         P59 (I) := U8 (I + 16);
      end loop;
      Encode_Frame (Data_Frame, 16#11#, 16#22#, P59, Frame, Len, Enc_Ok);
      Check (Enc_Ok, "encode 59 ok");
      Check (Len = Max_Frame_Size, "encode 59 len");
      Check ((for all I in 1 .. Max_Net_Payload =>
                Frame (Header_Size + I) = P59 (I)),
             "encode 59 payload");
      Decode_Frame
        (Raw         => Frame (1 .. Len),
         Raw_Len     => Len,
         Kind        => Kind,
         Src         => Src,
         Seq         => Seq,
         Payload     => Out_Buf,
         Payload_Len => Out_Len,
         Decode_Ok   => Dec_Ok);
      Check (Dec_Ok, "decode 59 ok");
      Check (Out_Len = Max_Net_Payload, "decode 59 len");
      Check ((for all I in P59'Range => Out_Buf (I) = P59 (I)),
             "decode 59 payload");
      Check (Src = 16#11# and then Seq = 16#22#, "decode 59 fields");

      --  Rejections: too long, ACK with payload, truncated, length
      --  mismatch, and every reserved-bit class.
      declare
         P60 : Byte_Array (1 .. 60) := [others => 16#33#];
      begin
         Encode_Frame
           (Data_Frame, 1, 1, P60, Frame, Len, Enc_Ok);
         Check (not Enc_Ok and Len = 0, "encode 60 rejected");
         Check ((for all I in Frame'Range => Frame (I) = 0),
                "encode 60 frame zero");
      end;

      declare
         P1 : constant Byte_Array (1 .. 1) := [16#44#];
      begin
         Encode_Frame (Ack_Frame, 1, 1, P1, Frame, Len, Enc_Ok);
         Check (not Enc_Ok and Len = 0, "encode ACK with payload");
         Check ((for all I in Frame'Range => Frame (I) = 0),
                "encode ACK failure frame zero");
      end;

      --  Truncated lengths: 0, 1, 2 and past the arriving data.
      for Bad_Len in 0 .. Header_Size - 1 loop
         Kind := Ack_Frame;
         Src := 77;
         Seq := 77;
         Out_Buf := [others => 16#55#];
         Out_Len := 5;
         Decode_Frame
           (Raw => Raw, Raw_Len => Bad_Len,
            Kind => Kind, Src => Src, Seq => Seq,
            Payload => Out_Buf, Payload_Len => Out_Len,
            Decode_Ok => Dec_Ok);
         Check (not Dec_Ok, "decode truncated rejected");
         Check (Kind = Data_Frame and then Src = 0 and then Seq = 0
                and then Out_Len = 0, "decode truncated zero fields");
         Check ((for all I in Out_Buf'Range => Out_Buf (I) = 0),
                "decode truncated zero payload");
      end loop;

      Raw := [others => 0];
      Decode_Frame
        (Raw => Raw (1 .. 10), Raw_Len => 11,
         Kind => Kind, Src => Src, Seq => Seq,
         Payload => Out_Buf, Payload_Len => Out_Len,
         Decode_Ok => Dec_Ok);
      Check (not Dec_Ok, "decode length mismatch rejected");

      Raw := [others => 0];
      Decode_Frame
        (Raw => Raw, Raw_Len => Max_Frame_Size + 1,
         Kind => Kind, Src => Src, Seq => Seq,
         Payload => Out_Buf, Payload_Len => Out_Len,
         Decode_Ok => Dec_Ok);
      Check (not Dec_Ok, "decode over max length rejected");

      --  Reserved bit classes: every ctrl byte with bits 0 .. 6 set.
      for Ctrl in 1 .. 127 loop
         Raw := [others => 0];
         Raw (1) := U8 (Ctrl);
         Raw (2) := 16#05#;
         Raw (3) := 16#07#;
         Decode_Frame
           (Raw => Raw, Raw_Len => Header_Size,
            Kind => Kind, Src => Src, Seq => Seq,
            Payload => Out_Buf, Payload_Len => Out_Len,
            Decode_Ok => Dec_Ok);
         Check (not Dec_Ok, "decode reserved bits rejected");
         Check (Src = 0 and then Seq = 0 and then Out_Len = 0,
                "decode reserved bits zero fields");
      end loop;

      --  Kind bit plus a reserved bit must also be rejected.
      Raw := [others => 0];
      Raw (1) := 16#81#;
      Decode_Frame
        (Raw => Raw, Raw_Len => Header_Size,
         Kind => Kind, Src => Src, Seq => Seq,
         Payload => Out_Buf, Payload_Len => Out_Len,
         Decode_Ok => Dec_Ok);
      Check (not Dec_Ok, "decode kind plus reserved rejected");

      Put_Line ("PASS frame codec");
   end Test_Frame_Codec;

begin
   Test_Frame_Codec;
   Put_Line ("SELFTEST OK");
end SX1231_Net_Selftest;
