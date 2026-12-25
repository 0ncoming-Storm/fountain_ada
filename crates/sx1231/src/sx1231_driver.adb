pragma SPARK_Mode (On);

with Interfaces;

package body SX1231_Driver is

   use type Interfaces.Unsigned_64;

   --  Provable iteration backstops for the wall-clock polling loops.
   --  Each poll delays 100 us, so 500 polls cover the 50 ms mode-ready
   --  budget and 1_000 polls cover the 100 ms TX completion budget. The
   --  Now_Ms deadline remains the real-world guard; the cap can only
   --  fire earlier if the clock is broken.
   Mode_Ready_Poll_Limit : constant := 500;
   Tx_Done_Poll_Limit    : constant := 1_000;

   procedure Write_Reg
     (Bus : in out Radio_Bus'Class;
      Reg : U8;
      Val : U8;
      St  : out Bus_Status)
   is
      Tx : constant Byte_Array (1 .. 2) :=
        [1 => Reg or 16#80#, 2 => Val];
      Rx : Byte_Array (1 .. 2) := [others => 0];
   begin
      Bus.SPI_Transfer (Tx, Rx, St);
   end Write_Reg;

   procedure Read_Reg
     (Bus : in out Radio_Bus'Class;
      Reg : U8;
      Val : out U8;
      St  : out Bus_Status)
   is
      Tx : constant Byte_Array (1 .. 2) :=
        [1 => Reg and 16#7F#, 2 => 0];
      Rx : Byte_Array (1 .. 2) := [others => 0];
   begin
      Val := 0;
      Bus.SPI_Transfer (Tx, Rx, St);
      if St = Bus_Status'(Ok) then
         Val := Rx (2);
      end if;
   end Read_Reg;

   procedure Burst_Read
     (Bus  : in out Radio_Bus'Class;
      Reg  : U8;
      Data : out Byte_Array;
      St   : out Bus_Status)
   with Pre => Data'First >= 1 and then Data'Last < Natural'Last
   is
      Tx : Byte_Array (1 .. 1 + Data'Length) := [others => 0];
      Rx : Byte_Array (1 .. 1 + Data'Length) := [others => 0];
   begin
      Data := [others => 0];
      Tx (1) := Reg and 16#7F#;
      Bus.SPI_Transfer (Tx, Rx, St);
      if St = Bus_Status'(Ok) then
         for I in Data'Range loop
            pragma Loop_Invariant
              (for all K in Data'First .. I - 1 =>
                 Data (K) = Rx (2 + (K - Data'First)));
            Data (I) := Rx (2 + (I - Data'First));
         end loop;
      end if;
   end Burst_Read;

   procedure Burst_Write
     (Bus  : in out Radio_Bus'Class;
      Reg  : U8;
      Data : Byte_Array;
      St   : out Bus_Status)
   with Pre => Data'First >= 1 and then Data'Last < Natural'Last
   is
      Tx : Byte_Array (1 .. 1 + Data'Length) := [others => 0];
      Rx : Byte_Array (1 .. 1 + Data'Length) := [others => 0];
   begin
      Tx (1) := Reg or 16#80#;
      for I in Data'Range loop
         pragma Loop_Invariant
           (for all K in Data'First .. I - 1 =>
              Tx (2 + (K - Data'First)) = Data (K));
         Tx (2 + (I - Data'First)) := Data (I);
      end loop;
      Bus.SPI_Transfer (Tx, Rx, St);
   end Burst_Write;

   --  Proved helper that polls DIO0 and the PayloadReady IRQ bit. It only
   --  uses Bus, so the Radio state is never modified.
   procedure Poll_Payload_Ready
     (Bus   : in out Radio_Bus'Class;
      Ready : out Boolean)
   with Global => null
   is
      V  : U8 := 0;
      St : Bus_Status := Bus_Status'(Ok);
   begin
      if Bus.Read_DIO0 then
         Ready := True;
         return;
      end if;
      Read_Reg (Bus, Reg_Irq_Flags_2, V, St);
      if St /= Bus_Status'(Ok) then
         Ready := False;
         return;
      end if;
      Ready := (V and 16#04#) /= 0;
   end Poll_Payload_Ready;

   --  Rewrite Op_Mode to continuous RX and track the result. On a bus
   --  failure the true chip mode cannot be known, so R.Mode becomes
   --  Unknown rather than claiming RX.
   procedure Restore_To_RX
     (Bus     : in out Radio_Bus'Class;
      R       : in out Radio;
      Success : out Boolean)
   with Global => null,
        Post =>
          (if Success then
              Current_Mode (R) = RX
           else
              Current_Mode (R) = Unknown)
   is
      St : Bus_Status;
   begin
      Write_Reg (Bus, Reg_Op_Mode, 16#10#, St);
      Success := St = Bus_Status'(Ok);
      if Success then
         R.Mode := RX;
      else
         R.Mode := Unknown;
      end if;
   end Restore_To_RX;

   --  Clear a corrupt or partially drained FIFO and return to RX. The
   --  SX1231 only drops the FIFO contents and the latched PayloadReady
   --  flag on a real mode change out of RX, so pass through Standby
   --  instead of merely rewriting the RX mode byte; rewriting RX over RX
   --  is a no-op and would leave a stale PayloadReady set, livelocking
   --  a polled receive loop on the same garbage frame.
   procedure Recover_And_Restart_RX
     (Bus     : in out Radio_Bus'Class;
      R       : in out Radio;
      Success : out Boolean)
   with Global => null,
        Post =>
          (if Success then
              Current_Mode (R) = RX
           else
              Current_Mode (R) = Unknown)
   is
      St : Bus_Status;
   begin
      Write_Reg (Bus, Reg_Op_Mode, 16#04#, St);
      if St /= Bus_Status'(Ok) then
         R.Mode := Unknown;
         Success := False;
         return;
      end if;
      R.Mode := Standby;
      Restore_To_RX (Bus, R, Success);
   end Recover_And_Restart_RX;

   procedure Initialize
     (R      : in out Radio;
      Bus    : in out Radio_Bus'Class;
      Config : Radio_Config;
      Status : out Status_Code)
   is
      Frf      : Frf_Bytes;
      V        : U8;
      Deadline : U64;
      Attempt  : Natural := 0;
      Fault    : Boolean := False;

      procedure Step_Write (Reg : U8; Val : U8) is
         St : Bus_Status;
      begin
         if Fault then
            return;
         end if;
         Write_Reg (Bus, Reg, Val, St);
         if St /= Bus_Status'(Ok) then
            Fault := True;
         end if;
      end Step_Write;

      procedure Step_Read (Reg : U8; Val : out U8) is
         St : Bus_Status;
      begin
         Val := 0;
         if Fault then
            return;
         end if;
         Read_Reg (Bus, Reg, Val, St);
         if St /= Bus_Status'(Ok) then
            Fault := True;
            Val := 0;
         end if;
      end Step_Read;
   begin
      Status := Status_Code'(Ok);
      R.Config := Config;
      R.PA := Compute_PA_Config (Config.Power_dBm, Config.Is_HCW);
      R.Last_RSSI := -127;
      --  The reset pulse leaves the chip in Standby and the bus may be
      --  failing, so the mode is not yet known. It becomes RX only on
      --  full success below.
      R.Mode := Unknown;

      Bus.Set_Reset (True);
      Bus.Delay_Us (200);
      Bus.Set_Reset (False);
      Bus.Delay_Us (6_000);

      Step_Read (Reg_Version, V);
      if Fault then
         Status := Err_SPI_Fault;
         return;
      end if;
      if V /= Chip_Version then
         Status := Err_Bad_Chip_ID;
         return;
      end if;

      Step_Write (Reg_Op_Mode, 16#04#);
      if Fault then
         Status := Err_SPI_Fault;
         return;
      end if;
      Deadline := Bus.Now_Ms + 50;
      Attempt := 0;
      loop
         pragma Loop_Invariant (Attempt <= Mode_Ready_Poll_Limit);
         pragma Loop_Variant
           (Decreases => Mode_Ready_Poll_Limit - Attempt);
         Step_Read (Reg_Irq_Flags_1, V);
         if Fault then
            Status := Err_SPI_Fault;
            return;
         end if;
         exit when (V and 16#80#) /= 0;
         if Bus.Now_Ms >= Deadline
           or else Attempt >= Mode_Ready_Poll_Limit
         then
            Status := Err_Mode_Timeout;
            return;
         end if;
         Bus.Delay_Us (100);
         Attempt := Attempt + 1;
      end loop;

      Step_Write (Reg_Data_Modul, 16#02#);
      Step_Write (Reg_Bitrate_Msb, 16#02#);
      Step_Write (Reg_Bitrate_Lsb, 16#80#);
      Step_Write (Reg_Fdev_Msb, 16#03#);
      Step_Write (Reg_Fdev_Lsb, 16#33#);
      Frf := Frequency_To_Frf (Config.Frequency_Hz);
      Step_Write (Reg_Frf_Msb, Frf.Msb);
      Step_Write (Reg_Frf_Mid, Frf.Mid);
      Step_Write (Reg_Frf_Lsb, Frf.Lsb);
      Step_Write (Reg_Rx_Bw, 16#42#);
      Step_Write (Reg_Afc_Bw, 16#42#);
      Step_Write (Reg_Test_Dagc, 16#30#);
      Step_Write (Reg_Test_Lna, 16#2D#);
      Step_Write (Reg_Preamble_Msb, 16#00#);
      --  The 8-byte preamble (0x0008) is a deliberate manual setting kept
      --  from commit ca90d54; do not revert it.
      Step_Write (Reg_Preamble_Lsb, 16#08#);
      Step_Write (Reg_Sync_Config, 16#98#);
      Step_Write (Reg_Sync_Value_1, 16#2D#);
      Step_Write (Reg_Sync_Value_2, 16#D4#);
      Step_Write (Reg_Sync_Value_3, 16#46#);
      Step_Write (Reg_Sync_Value_4, 16#4E#);
      Step_Write (Reg_Packet_Config_1, 16#D4#);
      Step_Write (Reg_Payload_Length, 64);
      Step_Write (Reg_Node_Adrs, Config.Node_Addr);
      Step_Write (Reg_Broadcast_Adrs, Config.Broadcast_Addr);
      Step_Write (Reg_Fifo_Thresh, 16#8F#);
      Step_Write
        (Reg_Packet_Config_2,
         (if Config.AES_Enabled then 16#03# else 16#02#));
      --  Reload the AES key whenever encryption is enabled; the chip
      --  loses the key registers on reset.
      if Config.AES_Enabled and then not Fault then
         declare
            St : Bus_Status;
         begin
            Burst_Write (Bus, Reg_Aes_Key_1, Config.AES_Key, St);
            if St /= Bus_Status'(Ok) then
               Fault := True;
            end if;
         end;
      end if;
      Step_Write (Reg_Test_Pa1, 16#55#);
      Step_Write (Reg_Test_Pa2, 16#70#);
      Step_Write (Reg_Ocp, 16#1A#);
      Step_Write (Reg_Pa_Level, R.PA.Pa_Level);
      Step_Write (Reg_Dio_Mapping_1, 16#40#);
      Step_Write (Reg_Op_Mode, 16#10#);
      if Fault then
         Status := Err_SPI_Fault;
      else
         R.Mode := RX;
      end if;
   end Initialize;

   procedure Set_AES_Key
     (R      : in out Radio;
      Bus    : in out Radio_Bus'Class;
      Key    : AES_128_Key;
      Status : out Status_Code)
   is
      St : Bus_Status;
   begin
      Burst_Write (Bus, Reg_Aes_Key_1, Key, St);
      if St = Bus_Status'(Ok) then
         Status := Status_Code'(Ok);
      else
         R.Mode := Unknown;
         Status := Err_SPI_Fault;
      end if;
   end Set_AES_Key;

   function Is_Payload_Ready
     (R   : in out Radio;
      Bus : in out Radio_Bus'Class) return Boolean
   with SPARK_Mode => Off
   is
      pragma Unreferenced (R);
      Ready : Boolean := False;
   begin
      Poll_Payload_Ready (Bus, Ready);
      return Ready;
   end Is_Payload_Ready;

   procedure Receive
     (R           : in out Radio;
      Bus         : in out Radio_Bus'Class;
      Dest_Addr   : out U8;
      Payload     : out FIFO_Buffer;
      Payload_Len : out Payload_Length;
      Status      : out Status_Code)
   is
      Raw        : U8 := 0;
      Raw_Data   : Byte_Array (1 .. 64) := [others => 0];
      Raw_Len    : Natural;
      St         : Bus_Status := Bus_Status'(Ok);
      Decode_Ok  : Boolean := False;
      Restore_Ok : Boolean := False;
   begin
      Dest_Addr := 0;
      Payload := [others => 0];
      Payload_Len := 0;
      Status := Status_Code'(Ok);

      --  Readiness check inlined (instead of Poll_Payload_Ready) so a bus
      --  failure while reading the IRQ flags is reported as Err_SPI_Fault
      --  rather than collapsed into "no packet ready".
      if not Bus.Read_DIO0 then
         Read_Reg (Bus, Reg_Irq_Flags_2, Raw, St);
         if St /= Bus_Status'(Ok) then
            Status := Err_SPI_Fault;
            return;
         end if;
         if (Raw and 16#04#) = 0 then
            Status := Err_Bad_Frame;
            return;
         end if;
      end if;

      Read_Reg (Bus, Reg_Rssi_Value, Raw, St);
      if St /= Bus_Status'(Ok) then
         Status := Err_SPI_Fault;
         return;
      end if;
      R.Last_RSSI := Raw_To_RSSI_dBm (Raw);

      Read_Reg (Bus, Reg_Fifo, Raw, St);
      if St /= Bus_Status'(Ok) then
         Status := Err_SPI_Fault;
         return;
      end if;
      Raw_Len := Natural (Raw);
      if Raw_Len = 0 or else Raw_Len > 64 then
         --  Corrupt length byte: the frame was not drained and
         --  PayloadReady is still latched, so recover the FIFO via
         --  Standby before restarting RX. Status keeps the root cause
         --  (Err_Bad_Frame); a recovery fault shows up as
         --  Current_Mode = Unknown instead of masking it.
         Recover_And_Restart_RX (Bus, R, Restore_Ok);
         Status := Err_Bad_Frame;
         return;
      end if;

      Burst_Read (Bus, Reg_Fifo, Raw_Data (1 .. Raw_Len), St);
      if St /= Bus_Status'(Ok) then
         --  Root cause is the SPI fault; still try to recover the FIFO
         --  so a transient fault does not leave PayloadReady latched.
         --  If recovery also fails, Current_Mode becomes Unknown.
         Recover_And_Restart_RX (Bus, R, Restore_Ok);
         Status := Err_SPI_Fault;
         return;
      end if;

      Decode_FIFO_Frame
        (Raw_Len     => Raw,
         Raw_Data    => Raw_Data (1 .. Raw_Len),
         AES_Enabled => R.Config.AES_Enabled,
         Dest_Addr   => Dest_Addr,
         Payload     => Payload,
         Payload_Len => Payload_Len,
         Ok          => Decode_Ok);
      if not Decode_Ok then
         Dest_Addr := 0;
         Payload := [others => 0];
         Payload_Len := 0;
         --  The advertised length was drained but the frame was corrupt
         --  (or the length byte lied, leaving FIFO residue), so recover
         --  via Standby for the same reason as above and keep the root
         --  cause in Status.
         Recover_And_Restart_RX (Bus, R, Restore_Ok);
         Status := Err_Bad_Frame;
         return;
      end if;

      --  Success path: the FIFO was fully drained, so PayloadReady has
      --  self-cleared and a plain rewrite of RX is enough. Here a failed
      --  restore is the only error, so it is reported directly.
      Restore_To_RX (Bus, R, Restore_Ok);
      if not Restore_Ok then
         Dest_Addr := 0;
         Payload := [others => 0];
         Payload_Len := 0;
         Status := Err_SPI_Fault;
      end if;
   end Receive;

   procedure Transmit
     (R         : in out Radio;
      Bus       : in out Radio_Bus'Class;
      Dest_Addr : U8;
      Payload   : Byte_Array;
      Status    : out Status_Code)
   is
      Buf            : FIFO_Buffer;
      Len            : Natural;
      Enc_Ok         : Boolean;
      Attempt_Status : Status_Code := Status_Code'(Ok);
      Cleanup_Ok     : Boolean := False;
      Deadline       : U64;
      Raw            : U8;
      RSSI           : Integer;
      St             : Bus_Status;
      LBT_Attempt    : Natural := 0;
      --  LBT polls are capped at LBT_Timeout_Ms * 10 + 1 (each iteration
      --  delays 100 us). Clamp at Natural'Last so the arithmetic cannot
      --  overflow for an extreme configured timeout.
      LBT_Limit      : constant Natural :=
        (if R.Config.LBT_Timeout_Ms > (Natural'Last - 1) / 10
         then Natural'Last
         else R.Config.LBT_Timeout_Ms * 10 + 1);

      procedure Attempt_Tx
      with Pre => Len in 1 .. 64,
           Post =>
             Attempt_Status in Status_Code'(Ok) |
                                  Status_Code'(Err_SPI_Fault) |
                                  Status_Code'(Err_Tx_Timeout)
      is
         Tx_Attempt : Natural := 0;
      begin
         Write_Reg (Bus, Reg_Op_Mode, 16#04#, St);
         if St /= Bus_Status'(Ok) then
            Attempt_Status := Err_SPI_Fault;
            return;
         end if;
         R.Mode := Standby;
         if R.PA.High_Power_20dBm then
            Write_Reg (Bus, Reg_Ocp, R.PA.Ocp_Reg, St);
            if St /= Bus_Status'(Ok) then
               Attempt_Status := Err_SPI_Fault;
               return;
            end if;
            Write_Reg (Bus, Reg_Test_Pa1, R.PA.Test_Pa1, St);
            if St /= Bus_Status'(Ok) then
               Attempt_Status := Err_SPI_Fault;
               return;
            end if;
            Write_Reg (Bus, Reg_Test_Pa2, R.PA.Test_Pa2, St);
            if St /= Bus_Status'(Ok) then
               Attempt_Status := Err_SPI_Fault;
               return;
            end if;
         end if;
         Burst_Write (Bus, Reg_Fifo, Buf (1 .. Len), St);
         if St /= Bus_Status'(Ok) then
            Attempt_Status := Err_SPI_Fault;
            return;
         end if;
         Write_Reg (Bus, Reg_Dio_Mapping_1, 16#00#, St);
         if St /= Bus_Status'(Ok) then
            Attempt_Status := Err_SPI_Fault;
            return;
         end if;
         Write_Reg (Bus, Reg_Op_Mode, 16#0C#, St);
         if St /= Bus_Status'(Ok) then
            Attempt_Status := Err_SPI_Fault;
            return;
         end if;
         R.Mode := TX;
         Deadline := Bus.Now_Ms + 100;
         Tx_Attempt := 0;
         loop
            pragma Loop_Invariant (Tx_Attempt <= Tx_Done_Poll_Limit);
            pragma Loop_Variant
              (Decreases => Tx_Done_Poll_Limit - Tx_Attempt);
            if Bus.Read_DIO0 then
               Attempt_Status := Status_Code'(Ok);
               return;
            end if;
            Read_Reg (Bus, Reg_Irq_Flags_2, Raw, St);
            if St /= Bus_Status'(Ok) then
               Attempt_Status := Err_SPI_Fault;
               return;
            end if;
            if (Raw and 16#08#) /= 0 then
               Attempt_Status := Status_Code'(Ok);
               return;
            end if;
            if Bus.Now_Ms >= Deadline
              or else Tx_Attempt >= Tx_Done_Poll_Limit
            then
               Attempt_Status := Err_Tx_Timeout;
               return;
            end if;
            Bus.Delay_Us (100);
            Tx_Attempt := Tx_Attempt + 1;
         end loop;
      end Attempt_Tx;
   begin
      Status := Status_Code'(Ok);
      Encode_FIFO_Frame
        (Dest_Addr   => Dest_Addr,
         Payload     => Payload,
         AES_Enabled => R.Config.AES_Enabled,
         Buf         => Buf,
         Len         => Len,
         Ok          => Enc_Ok);
      if not Enc_Ok then
         Status := Err_Payload_Too_Big;
         return;
      end if;
      pragma Assert (Len in 1 .. 64);

      --  Listen-before-talk RSSI check while still in RX.
      Deadline := Bus.Now_Ms + U64 (R.Config.LBT_Timeout_Ms);
      LBT_Attempt := 0;
      loop
         pragma Loop_Invariant (LBT_Attempt <= LBT_Limit);
         pragma Loop_Variant (Decreases => LBT_Limit - LBT_Attempt);
         Read_Reg (Bus, Reg_Rssi_Value, Raw, St);
         if St /= Bus_Status'(Ok) then
            Status := Err_SPI_Fault;
            return;
         end if;
         RSSI := Raw_To_RSSI_dBm (Raw);
         R.Last_RSSI := RSSI;
         exit when RSSI <= R.Config.LBT_Threshold_dBm;
         if Bus.Now_Ms >= Deadline
           or else LBT_Attempt >= LBT_Limit
         then
            Status := Err_Channel_Busy;
            return;
         end if;
         Bus.Delay_Us (100);
         LBT_Attempt := LBT_Attempt + 1;
      end loop;

      Attempt_Tx;

      --  Unconditional cleanup: revert high-power PA registers, remap
      --  DIO0 to PayloadReady, and return the radio to RX.
      declare
         Failed : Boolean := False;
      begin
         Write_Reg (Bus, Reg_Test_Pa1, 16#55#, St);
         if St /= Bus_Status'(Ok) then
            Failed := True;
         end if;
         Write_Reg (Bus, Reg_Test_Pa2, 16#70#, St);
         if St /= Bus_Status'(Ok) then
            Failed := True;
         end if;
         Write_Reg (Bus, Reg_Ocp, 16#1A#, St);
         if St /= Bus_Status'(Ok) then
            Failed := True;
         end if;
         Write_Reg (Bus, Reg_Dio_Mapping_1, 16#40#, St);
         if St /= Bus_Status'(Ok) then
            Failed := True;
         end if;
         Write_Reg (Bus, Reg_Op_Mode, 16#10#, St);
         if St /= Bus_Status'(Ok) then
            Failed := True;
         end if;
         Cleanup_Ok := not Failed;
         if Cleanup_Ok then
            R.Mode := RX;
         else
            --  The true chip mode is unknowable over a failing bus.
            R.Mode := Unknown;
         end if;
      end;

      --  Status reports the root cause of the TX attempt whenever there
      --  was one (for example Err_Tx_Timeout); a cleanup fault never
      --  masks it. A cleanup fault is instead always visible as
      --  Current_Mode = Unknown, and only becomes Status = Err_SPI_Fault
      --  when the attempt itself succeeded.
      if Attempt_Status /= Status_Code'(Ok) then
         Status := Attempt_Status;
      elsif not Cleanup_Ok then
         Status := Err_SPI_Fault;
      else
         Status := Attempt_Status;
      end if;
   end Transmit;

   function Last_RSSI_dBm (R : Radio) return Integer is
     (R.Last_RSSI);

   function Current_Mode (R : Radio) return Operating_Mode is
     (R.Mode);

end SX1231_Driver;
