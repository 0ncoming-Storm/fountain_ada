pragma SPARK_Mode (On);

with Interfaces;

package SX1231_Codec is

   --  Register map, RF math, PA truth tables, and FIFO framing for the
   --  Semtech SX1231H / HopeRF RFM69HCW transceiver (datasheet Table 23).
   --  All operations are pure and proved with GNATprove.

   subtype U8 is Interfaces.Unsigned_8;
   subtype U32 is Interfaces.Unsigned_32;
   subtype U64 is Interfaces.Unsigned_64;
   use type U8;
   use type U64;

   type Byte_Array is array (Natural range <>) of U8;
   subtype AES_128_Key is Byte_Array (1 .. 16);

   --  64-byte variable-length FIFO ceiling minus the Length and
   --  Dest_Addr bytes.
   Max_Plain_Payload : constant := 62;

   --  Datasheet Section 5.5.5.2: maximum encrypted payload in
   --  variable-length mode with address filtering enabled.
   Max_AES_Payload : constant := 48;

   subtype Payload_Length is Natural range 0 .. Max_Plain_Payload;
   subtype FIFO_Buffer is Byte_Array (1 .. 64);
   subtype Tx_Power_dBm is Integer range -18 .. 20;
   subtype Frequency_Hz is U32 range 890_000_000 .. 940_000_000;

   --  Expected value of Reg_Version on SX1231H silicon.
   Chip_Version : constant U8 := 16#24#;

   --  Register addresses (datasheet Table 23).
   Reg_Fifo          : constant U8 := 16#00#;
   Reg_Op_Mode       : constant U8 := 16#01#;
   Reg_Data_Modul    : constant U8 := 16#02#;
   Reg_Bitrate_Msb   : constant U8 := 16#03#;
   Reg_Bitrate_Lsb   : constant U8 := 16#04#;
   Reg_Fdev_Msb      : constant U8 := 16#05#;
   Reg_Fdev_Lsb      : constant U8 := 16#06#;
   Reg_Frf_Msb       : constant U8 := 16#07#;
   Reg_Frf_Mid       : constant U8 := 16#08#;
   Reg_Frf_Lsb       : constant U8 := 16#09#;
   Reg_Version       : constant U8 := 16#10#;
   Reg_Pa_Level      : constant U8 := 16#11#;
   Reg_Pa_Ramp       : constant U8 := 16#12#;
   Reg_Ocp           : constant U8 := 16#13#;
   Reg_Lna           : constant U8 := 16#18#;
   Reg_Rx_Bw         : constant U8 := 16#19#;
   Reg_Afc_Bw        : constant U8 := 16#1A#;
   Reg_Rssi_Config   : constant U8 := 16#23#;
   Reg_Rssi_Value    : constant U8 := 16#24#;
   Reg_Dio_Mapping_1 : constant U8 := 16#25#;
   Reg_Dio_Mapping_2 : constant U8 := 16#26#;
   Reg_Irq_Flags_1   : constant U8 := 16#27#;
   Reg_Irq_Flags_2   : constant U8 := 16#28#;
   Reg_Rssi_Thresh   : constant U8 := 16#29#;
   Reg_Preamble_Msb  : constant U8 := 16#2C#;
   Reg_Preamble_Lsb  : constant U8 := 16#2D#;
   Reg_Sync_Config   : constant U8 := 16#2E#;
   Reg_Sync_Value_1  : constant U8 := 16#2F#;
   Reg_Sync_Value_2  : constant U8 := 16#30#;
   Reg_Sync_Value_3  : constant U8 := 16#31#;
   Reg_Sync_Value_4  : constant U8 := 16#32#;
   Reg_Sync_Value_5  : constant U8 := 16#33#;
   Reg_Sync_Value_6  : constant U8 := 16#34#;
   Reg_Sync_Value_7  : constant U8 := 16#35#;
   Reg_Sync_Value_8  : constant U8 := 16#36#;
   Reg_Packet_Config_1 : constant U8 := 16#37#;
   Reg_Payload_Length  : constant U8 := 16#38#;
   Reg_Node_Adrs       : constant U8 := 16#39#;
   Reg_Broadcast_Adrs  : constant U8 := 16#3A#;
   Reg_Fifo_Thresh     : constant U8 := 16#3C#;
   Reg_Packet_Config_2 : constant U8 := 16#3D#;
   Reg_Aes_Key_1     : constant U8 := 16#3E#;
   Reg_Aes_Key_2     : constant U8 := 16#3F#;
   Reg_Aes_Key_3     : constant U8 := 16#40#;
   Reg_Aes_Key_4     : constant U8 := 16#41#;
   Reg_Aes_Key_5     : constant U8 := 16#42#;
   Reg_Aes_Key_6     : constant U8 := 16#43#;
   Reg_Aes_Key_7     : constant U8 := 16#44#;
   Reg_Aes_Key_8     : constant U8 := 16#45#;
   Reg_Aes_Key_9     : constant U8 := 16#46#;
   Reg_Aes_Key_10    : constant U8 := 16#47#;
   Reg_Aes_Key_11    : constant U8 := 16#48#;
   Reg_Aes_Key_12    : constant U8 := 16#49#;
   Reg_Aes_Key_13    : constant U8 := 16#4A#;
   Reg_Aes_Key_14    : constant U8 := 16#4B#;
   Reg_Aes_Key_15    : constant U8 := 16#4C#;
   Reg_Aes_Key_16    : constant U8 := 16#4D#;
   Reg_Test_Lna      : constant U8 := 16#58#;
   Reg_Test_Pa1      : constant U8 := 16#5A#;
   Reg_Test_Pa2      : constant U8 := 16#5C#;
   Reg_Test_Dagc     : constant U8 := 16#6F#;

   type Frf_Bytes is record
      Msb : U8 := 0;
      Mid : U8 := 0;
      Lsb : U8 := 0;
   end record;

   type PA_Config is record
      Pa_Level          : U8 := 16#50#;
      High_Power_20dBm  : Boolean := False;
      Ocp_Reg           : U8 := 16#1A#;
      Test_Pa1          : U8 := 16#55#;
      Test_Pa2          : U8 := 16#70#;
   end record;

   --  24-bit frequency word: Frf = (Freq * 2^19 + FXOSC / 2) / FXOSC,
   --  with FXOSC = 32 MHz. 915 MHz gives (16#E4#, 16#C0#, 16#00#).
   function Frequency_To_Frf (Freq : Frequency_Hz) return Frf_Bytes
   with Post =>
     Frequency_To_Frf'Result.Msb = U8
       (((U64 (Freq) * 524_288 + 16_000_000) / 32_000_000)
        / 65_536)
     and then
     Frequency_To_Frf'Result.Mid = U8
       ((((U64 (Freq) * 524_288 + 16_000_000) / 32_000_000)
         / 256) mod 256)
     and then
     Frequency_To_Frf'Result.Lsb = U8
       (((U64 (Freq) * 524_288 + 16_000_000) / 32_000_000)
        mod 256);

   --  PA truth tables from datasheet Tables 10 and 11. When Is_HCW is
   --  True only PA_BOOST is used; PA0 is never used on the RFM69HCW.
   function Compute_PA_Config
     (Power  : Tx_Power_dBm;
      Is_HCW : Boolean) return PA_Config
   with Post =>
     (if Is_HCW then
        (if Power <= 13 then
           Compute_PA_Config'Result.Pa_Level =
             (16#40# or U8 (Integer'Max (Power, -2) + 18))
           and then not Compute_PA_Config'Result.High_Power_20dBm
           and then Compute_PA_Config'Result.Ocp_Reg = 16#1A#
           and then Compute_PA_Config'Result.Test_Pa1 = 16#55#
           and then Compute_PA_Config'Result.Test_Pa2 = 16#70#
         elsif Power <= 17 then
           Compute_PA_Config'Result.Pa_Level =
             (16#60# or U8 (Power + 14))
           and then not Compute_PA_Config'Result.High_Power_20dBm
           and then Compute_PA_Config'Result.Ocp_Reg = 16#1A#
           and then Compute_PA_Config'Result.Test_Pa1 = 16#55#
           and then Compute_PA_Config'Result.Test_Pa2 = 16#70#
         else
           Compute_PA_Config'Result.Pa_Level =
             (16#60# or U8 (Power + 11))
           and then Compute_PA_Config'Result.High_Power_20dBm
           and then Compute_PA_Config'Result.Ocp_Reg = 16#0F#
           and then Compute_PA_Config'Result.Test_Pa1 = 16#5D#
           and then Compute_PA_Config'Result.Test_Pa2 = 16#7C#)
      else
        Compute_PA_Config'Result.Pa_Level =
          (16#80# or U8 (Integer'Min (Power, 13) + 18))
        and then not Compute_PA_Config'Result.High_Power_20dBm
        and then Compute_PA_Config'Result.Ocp_Reg = 16#1A#
        and then Compute_PA_Config'Result.Test_Pa1 = 16#55#
        and then Compute_PA_Config'Result.Test_Pa2 = 16#70#);

   function Raw_To_RSSI_dBm (Raw : U8) return Integer
   with Post => Raw_To_RSSI_dBm'Result in -127 .. 0;

   --  Build the variable-length packet FIFO frame:
   --    Buf (1) = 1 + Payload'Length (includes Dest_Addr, not itself),
   --    Buf (2) = Dest_Addr,
   --    Buf (3 .. 2 + Payload'Length) = Payload.
   procedure Encode_FIFO_Frame
     (Dest_Addr   : U8;
      Payload     : Byte_Array;
      AES_Enabled : Boolean;
      Buf         : out FIFO_Buffer;
      Len         : out Natural;
      Ok          : out Boolean)
   with Pre => Payload'Last < Natural'Last
     or else Payload'First >= 1,
        Post =>
     (Ok = (Payload'Length <=
              (if AES_Enabled
               then Max_AES_Payload
               else Max_Plain_Payload)))
     and then
     (if Ok then
        Payload'Length <=
          (if AES_Enabled then Max_AES_Payload else Max_Plain_Payload)
        and then Len = 2 + Payload'Length
        and then Buf (1) = U8 (1 + Payload'Length)
        and then Buf (2) = Dest_Addr
        and then
          (for all K in 1 .. Payload'Length =>
             Buf (2 + K) = Payload (Payload'First + (K - 1)))
      else
        Len = 0
        and then (for all I in FIFO_Buffer'Range => Buf (I) = 0)
        and then Payload'Length >
          (if AES_Enabled then Max_AES_Payload else Max_Plain_Payload));

   --  Validate and split a raw FIFO frame. Dest_Addr is Raw_Data'First;
   --  the payload follows and is returned in Payload (1 .. Payload_Len).
   --  Corrupt lengths are rejected without raising Constraint_Error.
   procedure Decode_FIFO_Frame
     (Raw_Len     : U8;
      Raw_Data    : Byte_Array;
      AES_Enabled : Boolean;
      Dest_Addr   : out U8;
      Payload     : out FIFO_Buffer;
      Payload_Len : out Payload_Length;
      Ok          : out Boolean)
   with Pre => Raw_Data'Last < Natural'Last
     or else Raw_Data'First >= 1,
        Post =>
     (Ok = (Raw_Len >= 1
            and then Natural (Raw_Len) <= Raw_Data'Length
            and then Natural (Raw_Len) - 1 <=
              (if AES_Enabled then Max_AES_Payload else Max_Plain_Payload)))
     and then
     (if Ok then
        Raw_Len >= 1
        and then Natural (Raw_Len) <= Raw_Data'Length
        and then Payload_Len = Natural (Raw_Len) - 1
        and then Payload_Len <=
          (if AES_Enabled then Max_AES_Payload else Max_Plain_Payload)
        and then Dest_Addr = Raw_Data (Raw_Data'First)
        and then
          (for all K in 1 .. Payload_Len =>
             Payload (K) = Raw_Data (Raw_Data'First + K))
      else
        Dest_Addr = 0
        and then (for all I in FIFO_Buffer'Range => Payload (I) = 0)
        and then Payload_Len = 0);

end SX1231_Codec;
