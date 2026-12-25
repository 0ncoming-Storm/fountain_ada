with Ada.Text_IO; use Ada.Text_IO;
with Interfaces;
with SX1231_Codec; use SX1231_Codec;
with SX1231_Driver; use SX1231_Driver;

procedure SX1231_Selftest is

   use type Interfaces.Unsigned_8;

   package Fake_Bus_Pkg is
      type Reg_Array is array (Natural range 0 .. 255) of U8;
      type Mode_Hist_Array is array (1 .. 16) of U8;

      type Fake_Bus is new Radio_Bus with record
         Regs               : Reg_Array := [others => 0];
         Fifo               : FIFO_Buffer := [others => 0];
         Fifo_Pos           : Positive range 1 .. 64 := 1;
         Fifo_Written       : FIFO_Buffer := [others => 0];
         Fifo_Written_Count : Natural := 0;
         Now_Us             : U64 := 0;
         DIO0               : Boolean := False;
         Auto_Packet_Sent   : Boolean := True;
         Fail_SPI           : Boolean := False;
         --  First Fail_Writes_After register writes succeed; every
         --  write after that fails with Err_IO.
         Fail_Writes_After  : Natural := Natural'Last;
         Write_Count        : Natural := 0;
         Mode_History       : Mode_Hist_Array := [others => 0];
         Mode_History_Len   : Natural := 0;
         Last_Reset         : Boolean := False;
         Reset_Count        : Natural := 0;
         Saw_Tx             : Boolean := False;
         At_Tx_Ocp          : U8 := 0;
         At_Tx_Test1        : U8 := 0;
         At_Tx_Test2        : U8 := 0;
         Returned_RX        : Boolean := False;
      end record;

      overriding
      procedure SPI_Transfer
        (Bus     : in out Fake_Bus;
         Tx_Data : Byte_Array;
         Rx_Data : out Byte_Array;
         Status  : out Bus_Status);

      overriding
      procedure Set_Reset
        (Bus    : in out Fake_Bus;
         Active : Boolean);

      overriding
      function Read_DIO0 (Bus : Fake_Bus) return Boolean;

      overriding
      procedure Delay_Us
        (Bus : in out Fake_Bus;
         Us  : Positive);

      overriding
      function Now_Ms (Bus : Fake_Bus) return U64;
   end Fake_Bus_Pkg;

   package body Fake_Bus_Pkg is

      use type Interfaces.Unsigned_64;

      overriding
      procedure SPI_Transfer
        (Bus     : in out Fake_Bus;
         Tx_Data : Byte_Array;
         Rx_Data : out Byte_Array;
         Status  : out Bus_Status)
      is
         First    : constant Natural := Tx_Data'First;
         Addr     : constant Natural :=
           Natural (Tx_Data (First) and 16#7F#);
         Is_Write : constant Boolean :=
           (Tx_Data (First) and 16#80#) /= 0;
      begin
         Rx_Data := [others => 0];
         if Bus.Fail_SPI then
            Status := Bus_Status'(Err_IO);
            return;
         end if;

         if Is_Write then
            Bus.Write_Count := Bus.Write_Count + 1;
            if Bus.Write_Count > Bus.Fail_Writes_After then
               Status := Bus_Status'(Err_IO);
               return;
            end if;
            if Addr = Natural (Reg_Fifo) then
               Bus.Fifo_Written_Count := Tx_Data'Length - 1;
               for K in 1 .. Bus.Fifo_Written_Count loop
                  Bus.Fifo_Written (K) := Tx_Data (First + K);
               end loop;
            else
               for I in Tx_Data'Range loop
                  if I /= First then
                     declare
                        Off : constant Natural := I - First - 1;
                     begin
                        Bus.Regs ((Addr + Off) mod 256) :=
                          Tx_Data (I);
                     end;
                  end if;
               end loop;

               if Addr = Natural (Reg_Op_Mode)
                 and then Tx_Data'Length = 2
               then
                  declare
                     Val : constant U8 := Tx_Data (First + 1);
                  begin
                     if Bus.Mode_History_Len < Bus.Mode_History'Last then
                        Bus.Mode_History_Len :=
                          Bus.Mode_History_Len + 1;
                        Bus.Mode_History (Bus.Mode_History_Len) := Val;
                     end if;
                     if Val = 16#0C# then
                        Bus.Saw_Tx := True;
                        Bus.At_Tx_Ocp :=
                          Bus.Regs (Natural (Reg_Ocp));
                        Bus.At_Tx_Test1 :=
                          Bus.Regs (Natural (Reg_Test_Pa1));
                        Bus.At_Tx_Test2 :=
                          Bus.Regs (Natural (Reg_Test_Pa2));
                        if Bus.Auto_Packet_Sent then
                           Bus.DIO0 := True;
                        end if;
                     elsif Val = 16#10# then
                        Bus.Returned_RX := True;
                     end if;
                  end;
               end if;
            end if;
            Status := Bus_Status'(Ok);
         else
            if Addr = Natural (Reg_Fifo) then
               for I in Rx_Data'Range loop
                  if I /= Rx_Data'First then
                     Rx_Data (I) := Bus.Fifo (Bus.Fifo_Pos);
                     if Bus.Fifo_Pos = 64 then
                        Bus.Fifo_Pos := 1;
                     else
                        Bus.Fifo_Pos := Bus.Fifo_Pos + 1;
                     end if;
                  end if;
               end loop;
            else
               for I in Rx_Data'Range loop
                  if I /= Rx_Data'First then
                     declare
                        Off : constant Natural :=
                          I - Rx_Data'First - 1;
                     begin
                        Rx_Data (I) :=
                          Bus.Regs ((Addr + Off) mod 256);
                     end;
                  end if;
               end loop;
            end if;
            Status := Bus_Status'(Ok);
         end if;
      end SPI_Transfer;

      overriding
      procedure Set_Reset
        (Bus    : in out Fake_Bus;
         Active : Boolean)
      is
      begin
         Bus.Last_Reset := Active;
         Bus.Reset_Count := Bus.Reset_Count + 1;
      end Set_Reset;

      overriding
      function Read_DIO0 (Bus : Fake_Bus) return Boolean is
      begin
         return Bus.DIO0;
      end Read_DIO0;

      overriding
      procedure Delay_Us
        (Bus : in out Fake_Bus;
         Us  : Positive)
      is
      begin
         Bus.Now_Us := Bus.Now_Us + U64 (Us);
      end Delay_Us;

      overriding
      function Now_Ms (Bus : Fake_Bus) return U64 is
      begin
         return Bus.Now_Us / 1_000;
      end Now_Ms;

   end Fake_Bus_Pkg;

   use Fake_Bus_Pkg;

   procedure Check (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         Put_Line ("FAIL: " & Message);
         raise Program_Error with Message;
      end if;
   end Check;

   procedure Prepare_Init (Bus : in out Fake_Bus) is
   begin
      Bus.Regs (Natural (Reg_Version)) := Chip_Version;
      Bus.Regs (Natural (Reg_Irq_Flags_1)) := 16#80#;
      Bus.Regs (Natural (Reg_Rssi_Value)) := 16#C0#;
   end Prepare_Init;

   procedure Test_Frequency is
      Frf : Frf_Bytes;
   begin
      Frf := Frequency_To_Frf (915_000_000);
      Check (Frf.Msb = 16#E4#, "Frf 915 MHz MSB");
      Check (Frf.Mid = 16#C0#, "Frf 915 MHz MID");
      Check (Frf.Lsb = 16#00#, "Frf 915 MHz LSB");

      Frf := Frequency_To_Frf (890_000_000);
      Check (Frf.Msb = 16#DE#, "Frf 890 MHz MSB");
      Frf := Frequency_To_Frf (940_000_000);
      Check (Frf.Msb = 16#EB#, "Frf 940 MHz MSB");
      Put_Line ("PASS frequency");
   end Test_Frequency;

   procedure Test_PA is
      C : PA_Config;
   begin
      C := Compute_PA_Config (-18, True);
      Check (C.Pa_Level = 16#50#, "PA -18 dBm");
      Check (not C.High_Power_20dBm, "PA -18 high false");
      Check (C.Ocp_Reg = 16#1A#, "PA -18 OCP");
      Check (C.Test_Pa1 = 16#55#, "PA -18 Test1");
      Check (C.Test_Pa2 = 16#70#, "PA -18 Test2");

      C := Compute_PA_Config (0, True);
      Check (C.Pa_Level = 16#52#, "PA 0 dBm");
      Check (not C.High_Power_20dBm, "PA 0 high false");

      C := Compute_PA_Config (13, True);
      Check (C.Pa_Level = 16#5F#, "PA 13 dBm");
      Check (not C.High_Power_20dBm, "PA 13 high false");
      Check (C.Ocp_Reg = 16#1A#, "PA 13 OCP");

      C := Compute_PA_Config (14, True);
      Check (C.Pa_Level = 16#7C#, "PA 14 dBm");
      Check (not C.High_Power_20dBm, "PA 14 high false");

      C := Compute_PA_Config (17, True);
      Check (C.Pa_Level = 16#7F#, "PA 17 dBm");
      Check (not C.High_Power_20dBm, "PA 17 high false");
      Check (C.Ocp_Reg = 16#1A#, "PA 17 OCP");
      Check (C.Test_Pa1 = 16#55#, "PA 17 Test1");
      Check (C.Test_Pa2 = 16#70#, "PA 17 Test2");

      C := Compute_PA_Config (18, True);
      Check (C.Pa_Level = 16#7D#, "PA 18 dBm");
      Check (C.High_Power_20dBm, "PA 18 high true");
      Check (C.Ocp_Reg = 16#0F#, "PA 18 OCP");
      Check (C.Test_Pa1 = 16#5D#, "PA 18 Test1");
      Check (C.Test_Pa2 = 16#7C#, "PA 18 Test2");

      C := Compute_PA_Config (20, True);
      Check (C.Pa_Level = 16#7F#, "PA 20 dBm");
      Check (C.High_Power_20dBm, "PA 20 high true");
      Check (C.Ocp_Reg = 16#0F#, "PA 20 OCP");
      Check (C.Test_Pa1 = 16#5D#, "PA 20 Test1");
      Check (C.Test_Pa2 = 16#7C#, "PA 20 Test2");

      C := Compute_PA_Config (-18, False);
      Check (C.Pa_Level = 16#80#, "PA0 -18 dBm");
      Check (not C.High_Power_20dBm, "PA0 high false");

      C := Compute_PA_Config (20, False);
      Check (C.Pa_Level = 16#9F#, "PA0 20 dBm clamp");
      Check (not C.High_Power_20dBm, "PA0 20 high false");

      Check (Raw_To_RSSI_dBm (0) = 0, "RSSI 0");
      Check (Raw_To_RSSI_dBm (1) = 0, "RSSI 1");
      Check (Raw_To_RSSI_dBm (2) = -1, "RSSI 2");
      Check (Raw_To_RSSI_dBm (16#C0#) = -96, "RSSI C0");
      Check (Raw_To_RSSI_dBm (16#FF#) = -127, "RSSI FF");
      Put_Line ("PASS PA and RSSI");
   end Test_PA;

   procedure Test_Framing is
      P62    : Byte_Array (1 .. 62);
      P63    : Byte_Array (1 .. 63) := [others => 16#A5#];
      P48    : Byte_Array (1 .. 48);
      P49    : Byte_Array (1 .. 49) := [others => 16#5A#];
      Empty  : constant Byte_Array (1 .. 0) := [others => 0];
      Buf    : FIFO_Buffer;
      Out_Buf : FIFO_Buffer;
      Len    : Natural := 999;
      Out_Len : Payload_Length := 62;
      Dest   : U8 := 99;
      Ok     : Boolean := False;
      D_Ok   : Boolean := False;
      Raw    : Byte_Array (1 .. 64) := [others => 0];
   begin
      for I in P62'Range loop
         P62 (I) := U8 (I);
      end loop;
      Encode_FIFO_Frame (16#02#, P62, False, Buf, Len, Ok);
      Check (Ok, "encode 62 ok");
      Check (Len = 64, "encode 62 len");
      Check (Buf (1) = 63, "encode 62 length byte");
      Check (Buf (2) = 16#02#, "encode dest");
      Check (Buf (3) = 16#01# and Buf (64) = 16#3E#,
             "encode payload edges");

      Decode_FIFO_Frame
        (Raw_Len     => Buf (1),
         Raw_Data    => Buf (2 .. Len),
         AES_Enabled => False,
         Dest_Addr   => Dest,
         Payload     => Out_Buf,
         Payload_Len => Out_Len,
         Ok          => D_Ok);
      Check (D_Ok, "decode 62 ok");
      Check (Dest = 16#02#, "decode dest");
      Check (Out_Len = 62, "decode len");
      for I in P62'Range loop
         Check (Out_Buf (I) = P62 (I), "decode roundtrip");
      end loop;

      Encode_FIFO_Frame (16#03#, P63, False, Buf, Len, Ok);
      Check (not Ok, "encode 63 rejected");
      Check (Len = 0, "encode 63 len zero");
      Check ((for all I in Buf'Range => Buf (I) = 0),
             "encode 63 buf zero");

      for I in P48'Range loop
         P48 (I) := U8 (I + 16);
      end loop;
      Encode_FIFO_Frame (16#04#, P48, True, Buf, Len, Ok);
      Check (Ok, "encode 48 AES ok");
      Check (Len = 50, "encode 48 AES len");
      Check (Buf (1) = 49, "encode 48 AES length byte");

      Encode_FIFO_Frame (16#04#, P49, True, Buf, Len, Ok);
      Check (not Ok, "encode 49 AES rejected");

      for I in Raw'Range loop
         Raw (I) := U8 (I);
      end loop;
      Dest := 77;
      Out_Len := 5;
      Decode_FIFO_Frame (0, Raw, False, Dest, Out_Buf,
                         Out_Len, D_Ok);
      Check (not D_Ok and Dest = 0 and Out_Len = 0,
             "decode zero length rejected");

      Dest := 77;
      Decode_FIFO_Frame (16#FF#, Raw, False, Dest, Out_Buf,
                         Out_Len, D_Ok);
      Check (not D_Ok, "decode huge length rejected");

      Dest := 77;
      Decode_FIFO_Frame (64, Raw (1 .. 63), False, Dest, Out_Buf,
                         Out_Len, D_Ok);
      Check (not D_Ok, "decode length past data rejected");

      Dest := 77;
      Decode_FIFO_Frame (64, Raw, False, Dest, Out_Buf,
                         Out_Len, D_Ok);
      Check (not D_Ok, "decode 63 payload rejected plain");

      Dest := 77;
      Decode_FIFO_Frame (50, Raw, True, Dest, Out_Buf,
                         Out_Len, D_Ok);
      Check (not D_Ok, "decode 49 payload rejected AES");

      Dest := 77;
      Decode_FIFO_Frame (1, Empty, False, Dest, Out_Buf,
                         Out_Len, D_Ok);
      Check (not D_Ok, "decode empty data rejected");
      Put_Line ("PASS framing");
   end Test_Framing;

   procedure Test_Init is
      Bus : Fake_Bus;
      R   : Radio;
      Cfg : Radio_Config := (others => <>);
      St  : Status_Code := Status_Code'(Ok);
   begin
      Prepare_Init (Bus);
      Cfg.Node_Addr := 16#02#;
      Initialize (R, Bus, Cfg, St);
      Check (St = Status_Code'(Ok), "init status");
      Check (Bus.Reset_Count = 2, "reset pulse count");
      Check (not Bus.Last_Reset, "reset released");
      Check (Bus.Regs (Natural (Reg_Frf_Msb)) = 16#E4#,
             "init FRF MSB");
      Check (Bus.Regs (Natural (Reg_Frf_Mid)) = 16#C0#,
             "init FRF MID");
      Check (Bus.Regs (Natural (Reg_Frf_Lsb)) = 16#00#,
             "init FRF LSB");
      Check (Bus.Regs (Natural (Reg_Data_Modul)) = 16#02#,
             "init data modul");
      Check (Bus.Regs (Natural (Reg_Bitrate_Msb)) = 16#02#
             and then Bus.Regs (Natural (Reg_Bitrate_Lsb)) = 16#80#,
             "init bitrate");
      Check (Bus.Regs (Natural (Reg_Fdev_Msb)) = 16#03#
             and then Bus.Regs (Natural (Reg_Fdev_Lsb)) = 16#33#,
             "init deviation");
      Check (Bus.Regs (Natural (Reg_Rx_Bw)) = 16#42#,
             "init RX bandwidth");
      Check (Bus.Regs (Natural (Reg_Sync_Config)) = 16#98#,
             "init sync config");
      Check (Bus.Regs (Natural (Reg_Sync_Value_1)) = 16#2D#
             and then Bus.Regs (Natural (Reg_Sync_Value_2)) = 16#D4#
             and then Bus.Regs (Natural (Reg_Sync_Value_3)) = 16#46#
             and then Bus.Regs (Natural (Reg_Sync_Value_4)) = 16#4E#,
             "init sync word");
      Check (Bus.Regs (Natural (Reg_Packet_Config_1)) = 16#D4#,
             "init packet config 1");
      Check (Bus.Regs (Natural (Reg_Payload_Length)) = 64,
             "init payload length");
      Check (Bus.Regs (Natural (Reg_Node_Adrs)) = 16#02#,
             "init node addr");
      Check (Bus.Regs (Natural (Reg_Broadcast_Adrs)) = 16#FF#,
             "init broadcast addr");
      Check (Bus.Regs (Natural (Reg_Fifo_Thresh)) = 16#8F#,
             "init FIFO thresh");
      Check (Bus.Regs (Natural (Reg_Packet_Config_2)) = 16#02#,
             "init packet config 2");
      Check (Bus.Regs (Natural (Reg_Test_Pa1)) = 16#55#
             and then Bus.Regs (Natural (Reg_Test_Pa2)) = 16#70#
             and then Bus.Regs (Natural (Reg_Ocp)) = 16#1A#,
             "init safe PA regs");
      Check (Bus.Regs (Natural (Reg_Pa_Level)) = 16#5F#,
             "init PA level 13 dBm");
      Check (Bus.Regs (Natural (Reg_Dio_Mapping_1)) = 16#40#,
             "init DIO map");
      Check (Bus.Regs (Natural (Reg_Op_Mode)) = 16#10#,
             "init RX mode");
      Check (Current_Mode (R) = RX, "init mode RX");

      declare
         Bus2 : Fake_Bus;
         R2   : Radio;
         St2  : Status_Code := Status_Code'(Ok);
      begin
         Bus2.Regs (Natural (Reg_Version)) := 16#11#;
         Initialize (R2, Bus2, Cfg, St2);
         Check (St2 = Err_Bad_Chip_ID, "bad chip ID");
         Check (Current_Mode (R2) = Unknown, "bad chip ID mode unknown");
      end;

      declare
         Bus3 : Fake_Bus;
         R3   : Radio;
         St3  : Status_Code := Status_Code'(Ok);
      begin
         Bus3.Regs (Natural (Reg_Version)) := Chip_Version;
         Bus3.Regs (Natural (Reg_Irq_Flags_1)) := 0;
         Initialize (R3, Bus3, Cfg, St3);
         Check (St3 = Err_Mode_Timeout, "mode timeout");
      end;

      declare
         Bus4 : Fake_Bus;
         R4   : Radio;
         St4  : Status_Code := Status_Code'(Ok);
      begin
         Prepare_Init (Bus4);
         Bus4.Fail_SPI := True;
         Initialize (R4, Bus4, Cfg, St4);
         Check (St4 = Err_SPI_Fault, "init SPI fault");
         Check (Current_Mode (R4) = Unknown, "init SPI fault mode unknown");
      end;
      Put_Line ("PASS init");
   end Test_Init;

   procedure Test_Transmit_20dBm is
      Bus     : Fake_Bus;
      R       : Radio;
      Cfg     : Radio_Config := (others => <>);
      St      : Status_Code := Status_Code'(Ok);
      Payload : constant Byte_Array (1 .. 3) :=
        [16#11#, 16#22#, 16#33#];
   begin
      Prepare_Init (Bus);
      Cfg.Power_dBm := 20;
      Cfg.LBT_Threshold_dBm := -85;
      Cfg.LBT_Timeout_Ms := 10;
      Initialize (R, Bus, Cfg, St);
      Check (St = Status_Code'(Ok), "tx init status");

      Bus.DIO0 := False;
      Bus.Saw_Tx := False;
      Bus.Returned_RX := False;
      Bus.Fifo_Written_Count := 0;

      Transmit (R, Bus, 16#05#, Payload, St);
      Check (St = Status_Code'(Ok), "tx status");
      Check (Bus.Saw_Tx, "tx entered TX mode");
      Check (Bus.At_Tx_Ocp = 16#0F#, "tx OCP before TX");
      Check (Bus.At_Tx_Test1 = 16#5D#, "tx Test1 before TX");
      Check (Bus.At_Tx_Test2 = 16#7C#, "tx Test2 before TX");
      Check (Bus.Regs (Natural (Reg_Ocp)) = 16#1A#,
             "tx OCP reverted");
      Check (Bus.Regs (Natural (Reg_Test_Pa1)) = 16#55#,
             "tx Test1 reverted");
      Check (Bus.Regs (Natural (Reg_Test_Pa2)) = 16#70#,
             "tx Test2 reverted");
      Check (Bus.Regs (Natural (Reg_Dio_Mapping_1)) = 16#40#,
             "tx DIO map restored");
      Check (Bus.Regs (Natural (Reg_Op_Mode)) = 16#10#,
             "tx RX restored");
      Check (Bus.Returned_RX, "tx returned RX");
      Check (Current_Mode (R) = RX, "tx mode RX");
      Check (Bus.Fifo_Written_Count = 5, "tx FIFO write length");
      Check (Bus.Fifo_Written (1) = 4, "tx FIFO length byte");
      Check (Bus.Fifo_Written (2) = 16#05#, "tx FIFO dest");
      Check (Bus.Fifo_Written (3) = 16#11#
             and then Bus.Fifo_Written (4) = 16#22#
             and then Bus.Fifo_Written (5) = 16#33#,
             "tx FIFO payload");
      Put_Line ("PASS transmit 20 dBm");
   end Test_Transmit_20dBm;

   procedure Test_Transmit_Timeout is
      Bus     : Fake_Bus;
      R       : Radio;
      Cfg     : Radio_Config := (others => <>);
      St      : Status_Code := Status_Code'(Ok);
      Payload : constant Byte_Array (1 .. 2) :=
        [16#44#, 16#55#];
   begin
      Prepare_Init (Bus);
      Cfg.Power_dBm := 20;
      Cfg.LBT_Threshold_dBm := -85;
      Cfg.LBT_Timeout_Ms := 10;
      Initialize (R, Bus, Cfg, St);
      Check (St = Status_Code'(Ok), "timeout init status");

      Bus.Auto_Packet_Sent := False;
      Bus.DIO0 := False;
      Bus.Regs (Natural (Reg_Irq_Flags_2)) := 0;
      Bus.Saw_Tx := False;
      Bus.Returned_RX := False;

      --  Timeout with successful cleanup leaves the radio in RX.
      Transmit (R, Bus, 16#05#, Payload, St);
      Check (St = Status_Code'(Err_Tx_Timeout), "tx timeout status");
      Check (Current_Mode (R) = RX, "tx timeout mode RX");

      Transmit (R, Bus, 16#05#, Payload, St);
      Check (St = Err_Tx_Timeout, "tx timeout status");
      Check (Bus.Saw_Tx, "timeout entered TX mode");
      Check (Bus.At_Tx_Ocp = 16#0F#, "timeout OCP before TX");
      Check (Bus.At_Tx_Test1 = 16#5D#, "timeout Test1 before TX");
      Check (Bus.At_Tx_Test2 = 16#7C#, "timeout Test2 before TX");
      Check (Bus.Regs (Natural (Reg_Ocp)) = 16#1A#,
             "timeout OCP reverted");
      Check (Bus.Regs (Natural (Reg_Test_Pa1)) = 16#55#,
             "timeout Test1 reverted");
      Check (Bus.Regs (Natural (Reg_Test_Pa2)) = 16#70#,
             "timeout Test2 reverted");
      Check (Bus.Regs (Natural (Reg_Dio_Mapping_1)) = 16#40#,
             "timeout DIO map restored");
      Check (Bus.Regs (Natural (Reg_Op_Mode)) = 16#10#,
             "timeout RX restored");
      Check (Bus.Returned_RX, "timeout returned RX");
      Check (Current_Mode (R) = RX, "timeout mode RX");
      Put_Line ("PASS transmit timeout");
   end Test_Transmit_Timeout;

   procedure Test_Transmit_Timeout_Cleanup_Fault is
      Bus     : Fake_Bus;
      R       : Radio;
      Cfg     : Radio_Config := (others => <>);
      St      : Status_Code := Status_Code'(Ok);
      Payload : constant Byte_Array (1 .. 2) :=
        [16#44#, 16#55#];
   begin
      Prepare_Init (Bus);
      Cfg.Power_dBm := 20;
      Cfg.LBT_Threshold_dBm := -85;
      Cfg.LBT_Timeout_Ms := 10;
      Initialize (R, Bus, Cfg, St);
      Check (St = Status_Code'(Ok), "cleanup fault init status");

      Bus.Auto_Packet_Sent := False;
      Bus.DIO0 := False;
      Bus.Regs (Natural (Reg_Irq_Flags_2)) := 0;
      Bus.Saw_Tx := False;
      Bus.Returned_RX := False;
      --  The TX attempt does seven writes (standby, OCP, Test_Pa1,
      --  Test_Pa2, FIFO burst, DIO map, TX mode). Fail every cleanup
      --  write after those.
      Bus.Write_Count := 0;
      Bus.Fail_Writes_After := 7;

      Transmit (R, Bus, 16#05#, Payload, St);
      Check (St = Status_Code'(Err_Tx_Timeout),
             "cleanup fault preserves root cause");
      Check (Current_Mode (R) = Unknown,
             "cleanup fault leaves mode unknown");
      Put_Line ("PASS transmit timeout cleanup fault");
   end Test_Transmit_Timeout_Cleanup_Fault;

   procedure Test_Transmit_Rejects is
      Bus     : Fake_Bus;
      R       : Radio;
      Cfg     : Radio_Config := (others => <>);
      St      : Status_Code := Status_Code'(Ok);
      Big     : Byte_Array (1 .. 63) := [others => 16#77#];
      Small   : constant Byte_Array (1 .. 2) :=
        [16#01#, 16#02#];
   begin
      Prepare_Init (Bus);
      Cfg.Power_dBm := 13;
      Cfg.LBT_Threshold_dBm := -85;
      Cfg.LBT_Timeout_Ms := 1;
      Initialize (R, Bus, Cfg, St);

      Bus.Saw_Tx := False;
      Transmit (R, Bus, 16#05#, Big, St);
      Check (St = Err_Payload_Too_Big, "tx payload too big");
      Check (not Bus.Saw_Tx, "tx too big did not transmit");

      --  RSSI raw 0 = 0 dBm, above the -85 dBm threshold.
      Bus.Regs (Natural (Reg_Rssi_Value)) := 0;
      Bus.Saw_Tx := False;
      Transmit (R, Bus, 16#05#, Small, St);
      Check (St = Err_Channel_Busy, "tx channel busy");
      Check (not Bus.Saw_Tx, "tx busy did not transmit");
      Check (Bus.Regs (Natural (Reg_Ocp)) = 16#1A#,
             "tx busy OCP unchanged");
      Check (Bus.Regs (Natural (Reg_Op_Mode)) = 16#10#,
             "tx busy stays RX");
      Put_Line ("PASS transmit rejects");
   end Test_Transmit_Rejects;

   procedure Test_Receive is
      Bus       : Fake_Bus;
      R         : Radio;
      Cfg       : Radio_Config := (others => <>);
      St        : Status_Code := Status_Code'(Ok);
      Dest      : U8 := 0;
      Payload   : FIFO_Buffer := [others => 0];
      Payload_L : Payload_Length := 0;
   begin
      Prepare_Init (Bus);
      Initialize (R, Bus, Cfg, St);
      Check (St = Status_Code'(Ok), "rx init status");

      Bus.DIO0 := True;
      Bus.Fifo := [others => 0];
      Bus.Fifo (1) := 4;
      Bus.Fifo (2) := 16#02#;
      Bus.Fifo (3) := 16#AA#;
      Bus.Fifo (4) := 16#BB#;
      Bus.Fifo (5) := 16#CC#;
      Bus.Fifo_Pos := 1;
      Bus.Returned_RX := False;

      Check (Is_Payload_Ready (R, Bus), "rx payload ready DIO0");
      Receive (R, Bus, Dest, Payload, Payload_L, St);
      Check (St = Status_Code'(Ok), "rx status");
      Check (Dest = 16#02#, "rx dest");
      Check (Payload_L = 3, "rx payload length");
      Check (Payload (1) = 16#AA#
             and then Payload (2) = 16#BB#
             and then Payload (3) = 16#CC#,
             "rx payload");
      Check (Last_RSSI_dBm (R) = -96, "rx RSSI dBm");
      Check (Bus.Regs (Natural (Reg_Op_Mode)) = 16#10#,
             "rx left in RX");
      Check (Current_Mode (R) = RX, "rx mode RX");

      --  FIFO length byte 0 is corrupt and must be rejected. Recovery
      --  must pass through Standby (0x04) before returning to RX (0x10).
      Bus.DIO0 := True;
      Bus.Fifo_Pos := 1;
      Bus.Fifo (1) := 0;
      Bus.Mode_History_Len := 0;
      Receive (R, Bus, Dest, Payload, Payload_L, St);
      Check (St = Err_Bad_Frame, "rx zero length rejected");
      Check (Dest = 0 and Payload_L = 0, "rx bad frame cleared");
      Check ((for all I in Payload'Range => Payload (I) = 0),
             "rx bad frame payload cleared");
      Check (Current_Mode (R) = RX, "rx bad frame recovers to RX");
      Check (Bus.Mode_History_Len = 2
             and then Bus.Mode_History (1) = 16#04#
             and then Bus.Mode_History (2) = 16#10#,
             "rx bad frame recovery goes Standby then RX");

      --  Successful decode but the final return-to-RX write fails.
      Bus.DIO0 := True;
      Bus.Fifo := [others => 0];
      Bus.Fifo (1) := 4;
      Bus.Fifo (2) := 16#02#;
      Bus.Fifo (3) := 16#AA#;
      Bus.Fifo (4) := 16#BB#;
      Bus.Fifo (5) := 16#CC#;
      Bus.Fifo_Pos := 1;
      Bus.Write_Count := 0;
      Bus.Fail_Writes_After := 0;
      Dest := 77;
      Payload_L := 5;
      Payload := [others => 16#33#];
      Receive (R, Bus, Dest, Payload, Payload_L, St);
      Check (St = Status_Code'(Err_SPI_Fault), "rx restore fault status");
      Check (Current_Mode (R) = Unknown, "rx restore fault mode unknown");
      Check (Dest = 0 and Payload_L = 0, "rx restore fault cleared");
      Check ((for all I in Payload'Range => Payload (I) = 0),
             "rx restore fault payload cleared");
      Bus.Fail_Writes_After := Natural'Last;

      --  The restore fault above left the radio in Unknown; initialize
      --  again so the dead-bus readiness check starts from RX.
      Prepare_Init (Bus);
      Initialize (R, Bus, Cfg, St);
      Check (St = Status_Code'(Ok), "rx reinit after dead bus setup");
      Check (Current_Mode (R) = RX, "rx reinit mode RX");

      --  Dead SPI bus while checking readiness must report Err_SPI_Fault,
      --  not Err_Bad_Frame, and must leave the radio in RX.
      Bus.Fail_SPI := True;
      Bus.DIO0 := False;
      Dest := 77;
      Payload_L := 5;
      Payload := [others => 16#33#];
      Receive (R, Bus, Dest, Payload, Payload_L, St);
      Check (St = Status_Code'(Err_SPI_Fault),
             "rx dead bus status SPI fault");
      Check (Current_Mode (R) = RX, "rx dead bus mode stays RX");
      Check (Dest = 0 and Payload_L = 0, "rx dead bus cleared");
      Check ((for all I in Payload'Range => Payload (I) = 0),
             "rx dead bus payload cleared");
      Bus.Fail_SPI := False;
      Put_Line ("PASS receive");
   end Test_Receive;

begin
   Test_Frequency;
   Test_PA;
   Test_Framing;
   Test_Init;
   Test_Transmit_20dBm;
   Test_Transmit_Timeout;
   Test_Transmit_Timeout_Cleanup_Fault;
   Test_Transmit_Rejects;
   Test_Receive;
   Put_Line ("SELFTEST OK");
end SX1231_Selftest;
