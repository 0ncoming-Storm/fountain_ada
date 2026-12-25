pragma SPARK_Mode (On);

package body SX1231_Codec is

   function Frequency_To_Frf (Freq : Frequency_Hz) return Frf_Bytes is
      Scaled : constant U64 :=
        U64 (Freq) * 524_288 + 16_000_000;
      Words  : constant U64 := Scaled / 32_000_000;
      Msb    : constant U8 := U8 (Words / 65_536);
      Mid    : constant U8 := U8 ((Words / 256) mod 256);
      Lsb    : constant U8 := U8 (Words mod 256);
   begin
      pragma Assert (Words < 2 ** 24);
      return (Msb => Msb, Mid => Mid, Lsb => Lsb);
   end Frequency_To_Frf;

   function Compute_PA_Config
     (Power  : Tx_Power_dBm;
      Is_HCW : Boolean) return PA_Config
   is
      Out_Power : Integer;
      Level     : U8;
      High      : Boolean := False;
      Ocp       : U8 := 16#1A#;
      Pa1       : U8 := 16#55#;
      Pa2       : U8 := 16#70#;
   begin
      if Is_HCW then
         if Power <= 13 then
            Out_Power := Integer'Max (Power, -2) + 18;
            Level := 16#40# or U8 (Out_Power);
         elsif Power <= 17 then
            Out_Power := Power + 14;
            Level := 16#60# or U8 (Out_Power);
         else
            Out_Power := Power + 11;
            Level := 16#60# or U8 (Out_Power);
            High := True;
            Ocp := 16#0F#;
            Pa1 := 16#5D#;
            Pa2 := 16#7C#;
         end if;
      else
         Out_Power := Integer'Min (Power, 13) + 18;
         Level := 16#80# or U8 (Out_Power);
      end if;
      return
        (Pa_Level         => Level,
         High_Power_20dBm => High,
         Ocp_Reg          => Ocp,
         Test_Pa1         => Pa1,
         Test_Pa2         => Pa2);
   end Compute_PA_Config;

   function Raw_To_RSSI_dBm (Raw : U8) return Integer is
   begin
      return -Integer (Raw) / 2;
   end Raw_To_RSSI_dBm;

   procedure Encode_FIFO_Frame
     (Dest_Addr   : U8;
      Payload     : Byte_Array;
      AES_Enabled : Boolean;
      Buf         : out FIFO_Buffer;
      Len         : out Natural;
      Ok          : out Boolean)
   is
      Max_Len : constant Natural :=
        (if AES_Enabled then Max_AES_Payload else Max_Plain_Payload);
   begin
      Buf := [others => 0];
      Len := 0;
      Ok := False;
      if Payload'Length > Max_Len then
         return;
      end if;
      Buf (1) := U8 (1 + Payload'Length);
      Buf (2) := Dest_Addr;
      for K in 1 .. Payload'Length loop
         pragma Loop_Invariant
           (Buf (1) = U8 (1 + Payload'Length)
            and then Buf (2) = Dest_Addr
            and then
              (for all J in 1 .. K - 1 =>
                 Buf (2 + J) = Payload (Payload'First + (J - 1))));
         Buf (2 + K) := Payload (Payload'First + (K - 1));
      end loop;
      Len := 2 + Payload'Length;
      Ok := True;
   end Encode_FIFO_Frame;

   procedure Decode_FIFO_Frame
     (Raw_Len     : U8;
      Raw_Data    : Byte_Array;
      AES_Enabled : Boolean;
      Dest_Addr   : out U8;
      Payload     : out FIFO_Buffer;
      Payload_Len : out Payload_Length;
      Ok          : out Boolean)
   is
      Max_Len : constant Natural :=
        (if AES_Enabled then Max_AES_Payload else Max_Plain_Payload);
      N : Natural;
   begin
      Dest_Addr := 0;
      Payload := [others => 0];
      Payload_Len := 0;
      Ok := False;
      if Raw_Len = 0 then
         return;
      end if;
      if Natural (Raw_Len) > Raw_Data'Length then
         return;
      end if;
      N := Natural (Raw_Len) - 1;
      if N > Max_Len then
         return;
      end if;
      Dest_Addr := Raw_Data (Raw_Data'First);
      for K in 1 .. N loop
         pragma Loop_Invariant
           (Dest_Addr = Raw_Data (Raw_Data'First)
            and then
              (for all J in 1 .. K - 1 =>
                 Payload (J) = Raw_Data (Raw_Data'First + J)));
         Payload (K) := Raw_Data (Raw_Data'First + K);
      end loop;
      Payload_Len := N;
      Ok := True;
   end Decode_FIFO_Frame;

end SX1231_Codec;
