with Ada.Real_Time;         use Ada.Real_Time;
with Gfx_1bit;
with HAL;
with RP.Device;
with RP.GPIO;               use RP.GPIO;
with RP2040_I2C1_Bus;
with RP2040_SX1231_Bus;
with SH1107_Codec;
with SH1107_Driver;
with SX1231_Codec;
with SX1231_Driver;
with SX1231_Net;            use SX1231_Net;
with SX1231_Net.SX1231_Link; use SX1231_Net.SX1231_Link;
with USB;
with USB.Device;
with USB.Device.Serial;

--  Logging hub for the sx1231_net acknowledged link layer.
--
--  Serial contract (frozen, byte-for-byte):
--    STAT,<uptime_ms>,<rx>,<lost>,<dup>,<last_seq>,
--         <rssi_min>,<rssi_avg10>,<rssi_max>
--  Semantics under sx1231_net:
--    rx   = payloads delivered exactly-once by the net
--    lost = app-seq gaps among delivered payloads (= sends that exhausted
--           retries)
--    dup  = duplicate S= among delivered payloads (expected 0; the net
--           dedupes before delivery)
--  LOSS/RESYNC lines keep their existing format. Net Duplicate_Dropped
--  events (ACK losses healed by retransmit) are shown on the OLED as
--  NETDUP and are not part of STAT.
procedure Radio_Rx is
   use type SH1107_Driver.Write_Status;
   use type SX1231_Driver.Status_Code;
   use type USB.Device.Init_Result;

   type Seq_Number is mod 65536;
   subtype Accum is Long_Long_Integer;

   LED   : GPIO_Point := (Pin => 13);
   Btn_A : constant GPIO_Point := (Pin => 9);
   Btn_B : constant GPIO_Point := (Pin => 6);
   Btn_C : constant GPIO_Point := (Pin => 5);

   USB_Stack   : USB.Device.USB_Device_Stack (Max_Classes => 1);
   Serial_Port : aliased USB.Device.Serial.Default_Serial_Class
     (TX_Buffer_Size => 256,
      RX_Buffer_Size => 256);

   I2C_Bus : aliased RP2040_I2C1_Bus.I2C1_Bus
     (RP.Device.I2CM_1'Access);
   Radio_Bus : RP2040_SX1231_Bus.RP2040_Bus
     (RP.Device.SPI_1'Access);
   Adp : Adapter;
   Net : Link;

   Display : SH1107_Driver.Display;
   Config  : constant SX1231_Driver.Radio_Config :=
     (Frequency_Hz      => 915_000_000,
      Node_Addr         => 16#01#,
      Broadcast_Addr    => 16#FF#,
      Power_dBm         => 13,
      Is_HCW            => True,
      LBT_Threshold_dBm => -85,
      LBT_Timeout_Ms    => 50,
      AES_Enabled       => False,
      AES_Key           => [others => 0]);
   Net_Cfg : constant Net_Config :=
     (Node_Addr => 16#01#, others => <>);

   Radio_Ok       : Boolean := False;
   USB_Ready      : Boolean := False;
   Has_Message    : Boolean := False;
   Last_Message   : String (1 .. 19) := [others => ' '];
   Last_Len       : Natural := 0;
   Last_Rssi_dBm  : Integer := -127;
   Last_Tx_Uptime : Accum := 0;
   Src            : SX1231_Codec.U8 := 0;
   Net_Payload    : Net_Buffer := [others => 0];
   Net_Len        : Net_Length := 0;
   Rssi           : Integer := -127;
   F_St           : Fetch_Status := No_Data;
   Ev             : Link_Event := Nothing;
   Radio_Init_St  : SX1231_Driver.Status_Code := SX1231_Driver.Ok;
   OLED_St        : SH1107_Driver.Write_Status := SH1107_Driver.Ok;
   Flush_St       : SH1107_Driver.Write_Status := SH1107_Driver.Ok;
   OLED_Ready     : Boolean := False;
   Step_Text      : String (1 .. 13) := [others => ' '];
   Prev_A, Prev_B, Prev_C : Boolean := False;
   Serial_Enabled : Boolean := False;

   Start_Time      : constant Time := Clock;
   Last_Fetch_Time : Time := Start_Time;
   Next_Stat       : Time := Clock + Seconds (5);
   Next_Sample     : Time := Clock + Milliseconds (20);
   Next_Display    : Time := Clock + Milliseconds (250);
   Next_OLED_Retry : Time := Clock + Milliseconds (500);
   Next_Radio_Retry : Time := Clock + Seconds (1);
   Next_Heartbeat  : Time := Clock + Seconds (1);
   Display_Dirty   : Boolean := False;

   --  Delivery statistics. 64-bit accumulators for 24 h runs and
   --  products such as rssi_sum * 10.
   Rx_Total       : Accum := 0;
   Lost_Total     : Accum := 0;
   Dup_Total      : Accum := 0;
   Net_Dup_Total  : Accum := 0;
   Unparsed_Total : Accum := 0;
   Last_Seq       : Seq_Number := 0;
   Seq_Valid      : Boolean := False;
   Rssi_Min       : Accum := 0;
   Rssi_Max       : Accum := 0;
   Rssi_Sum       : Accum := 0;
   Rssi_Count     : Accum := 0;

   --  Per-frame RSSI history ring for the bottom bar graph. The -127
   --  sentinel draws no bar. Cleared by button A.
   History_Size : constant := 32;
   type Rssi_History_Array is array (0 .. History_Size - 1) of Integer;
   Rssi_History  : Rssi_History_Array := [others => -127];
   History_Index : Natural range 0 .. History_Size - 1 := 0;
   History_Count : Natural range 0 .. History_Size := 0;

   CRLF : constant String := ASCII.CR & ASCII.LF;

   function Trim_LL (V : Accum) return String is
      Img : constant String := Accum'Image (V);
   begin
      if Img (Img'First) = ' ' then
         return Img (Img'First + 1 .. Img'Last);
      else
         return Img;
      end if;
   end Trim_LL;

   function Uptime_Ms return Accum is
   begin
      return Accum (To_Duration (Clock - Start_Time) * 1000.0);
   end Uptime_Ms;

   procedure Set_Step (S : String) is
   begin
      Step_Text := [others => ' '];
      Step_Text (1 .. S'Length) := S;
   end Set_Step;

   procedure Send (S : String) is
      Len : HAL.UInt32;
   begin
      Serial_Port.Write (RP.Device.UDC, S, Len);
   end Send;

   --  Do not use List_Ctrl_State.DTE_Is_Present here: the USB serial class
   --  leaves that state uninitialized until the host sends its first control
   --  request.  Sending early can arm a packet that a later port reset drops,
   --  which leaves the class TX_In_Progress flag stuck.  Serial_Enabled is
   --  set only after a settle period that covers host reset and enumeration.
   procedure Log (S : String) is
   begin
      if Serial_Enabled then
         Send (S & CRLF);
      end if;
   end Log;

   --  Parse the "S=<n>" field. Accepts the field at the start of the
   --  payload or after a comma. Legacy or malformed payloads return
   --  Found = False.
   function Parse_Seq (P : String; Found : out Boolean) return Seq_Number is
      Acc         : Natural := 0;
      Digit_Count : Natural := 0;
      Ok          : Boolean := True;
      Digit  : Natural;
      J      : Integer;
   begin
      Found := False;
      for Index in P'Range loop
         if P (Index) = 'S'
           and then Index < P'Last
           and then P (Index + 1) = '='
           and then (Index = P'First or else P (Index - 1) = ',')
         then
            J := Index + 2;
            Acc := 0;
            Digit_Count := 0;
            Ok := True;
            while J <= P'Last and then P (J) in '0' .. '9' loop
               Digit := Character'Pos (P (J)) - Character'Pos ('0');
               if Acc > 6553 or else (Acc = 6553 and then Digit > 5) then
                  Ok := False;
                  exit;
               end if;
               Acc := Acc * 10 + Digit;
               Digit_Count := Digit_Count + 1;
               J := J + 1;
            end loop;
            if Ok and then Digit_Count > 0
              and then (J > P'Last or else P (J) = ',')
            then
               Found := True;
               return Seq_Number (Acc);
            end if;
            return 0;
         end if;
      end loop;
      return 0;
   end Parse_Seq;

   --  Parse the "T=<uptime_s>" field. Accepts the field at the start of
   --  the payload or after a comma. Malformed or overflow values return
   --  Found = False.
   function Parse_T (P : String; Found : out Boolean) return Accum is
      Acc         : Accum := 0;
      Digit_Count : Natural := 0;
      Valid       : Boolean := True;
      Digit       : Natural;
      J           : Integer;
   begin
      Found := False;
      for Index in P'Range loop
         if P (Index) = 'T'
           and then Index < P'Last
           and then P (Index + 1) = '='
           and then (Index = P'First or else P (Index - 1) = ',')
         then
            J := Index + 2;
            Acc := 0;
            Digit_Count := 0;
            Valid := True;
            while J <= P'Last and then P (J) in '0' .. '9' loop
               Digit := Character'Pos (P (J)) - Character'Pos ('0');
               if Acc > (Accum'Last - Accum (Digit)) / 10 then
                  Valid := False;
                  exit;
               end if;
               Acc := Acc * 10 + Accum (Digit);
               Digit_Count := Digit_Count + 1;
               J := J + 1;
            end loop;
            if Valid and then Digit_Count > 0
              and then (J > P'Last or else P (J) = ',')
            then
               Found := True;
               return Acc;
            end if;
            return 0;
         end if;
      end loop;
      return 0;
   end Parse_T;

   procedure Emit_Stat is
      Avg10 : Accum := 0;
   begin
      if Rssi_Count > 0 then
         Avg10 := (Rssi_Sum * 10) / Rssi_Count;
      end if;
      Log ("STAT," & Trim_LL (Uptime_Ms) & ","
           & Trim_LL (Rx_Total) & ","
           & Trim_LL (Lost_Total) & ","
           & Trim_LL (Dup_Total) & ","
           & Trim_LL (Accum (Last_Seq)) & ","
           & Trim_LL (Rssi_Min) & ","
           & Trim_LL (Avg10) & ","
           & Trim_LL (Rssi_Max));
   end Emit_Stat;

   procedure Set_Pixel
     (X  : Natural;
      Y  : Natural;
      On : Boolean)
   is
   begin
      SH1107_Driver.Set_Pixel (Display, X, Y, On);
   end Set_Pixel;

   package Gfx is new Gfx_1bit
     (Width     => SH1107_Codec.Width,
      Height    => SH1107_Codec.Height,
      Set_Pixel => Set_Pixel);

   --  App-local 3x5 digit font scaled x3 with Fill_Rect blocks. Glyph
   --  rows are 3-bit masks for columns 0, 1, 2. Covers 0 .. 9, '.',
   --  '%', and '-' for the delivery readout.
   type Row_Mask is range 0 .. 7;
   type Glyph is array (0 .. 4) of Row_Mask;

   function Digit_Glyph (C : Character) return Glyph is
   begin
      case C is
         when '0' => return [7, 5, 5, 5, 7];
         when '1' => return [2, 6, 2, 2, 7];
         when '2' => return [7, 1, 7, 4, 7];
         when '3' => return [7, 1, 7, 1, 7];
         when '4' => return [5, 5, 7, 1, 1];
         when '5' => return [7, 4, 7, 1, 7];
         when '6' => return [7, 4, 7, 5, 7];
         when '7' => return [7, 1, 2, 2, 2];
         when '8' => return [7, 5, 7, 5, 7];
         when '9' => return [7, 5, 7, 1, 7];
         when '.' => return [0, 0, 0, 0, 2];
         when '%' => return [5, 1, 2, 4, 5];
         when '-' => return [0, 0, 7, 0, 0];
         when others => return [0, 0, 0, 0, 0];
      end case;
   end Digit_Glyph;

   function Cell_On (Mask : Row_Mask; Col : Natural) return Boolean is
   begin
      case Col is
         when 0 => return (Mask mod 2) = 1;
         when 1 => return ((Mask / 2) mod 2) = 1;
         when others => return ((Mask / 4) mod 2) = 1;
      end case;
   end Cell_On;

   procedure Draw_Big_Glyph
     (X : Integer;
      Y : Integer;
      G : Glyph)
   is
   begin
      for Row in 0 .. 4 loop
         for Col in 0 .. 2 loop
            if Cell_On (G (Row), Col) then
               Gfx.Fill_Rect
                 (X + Col * 3, Y + Row * 3, 3, 3, True);
            end if;
         end loop;
      end loop;
   end Draw_Big_Glyph;

   procedure Draw_Big_Text
     (X : Integer;
      Y : Integer;
      T : String)
   is
   begin
      for I in T'Range loop
         Draw_Big_Glyph
           (X + (I - T'First) * 10, Y, Digit_Glyph (T (I)));
      end loop;
   end Draw_Big_Text;

   --  Integer per-myriad delivery percentage: rx / (rx + lost) * 10000.
   --  Shows --.-% until 10 frames have been received.
   function Delivery_Text return String is
   begin
      if Rx_Total < 10 then
         return "--.-%";
      else
         declare
            Total     : constant Accum := Rx_Total + Lost_Total;
            Permyriad : Accum := 0;
            Whole     : Accum;
            Tenth     : Accum;
         begin
            if Total > 0 then
               Permyriad := (Rx_Total * 10000) / Total;
            end if;
            Whole := Permyriad / 100;
            Tenth := (Permyriad / 10) mod 10;
            return Trim_LL (Whole) & "." & Trim_LL (Tenth) & "%";
         end;
      end if;
   end Delivery_Text;

   function Rssi_Text return String is
      Avg : Accum := 0;
   begin
      if Rssi_Count = 0 then
         return "RSSI --/--/--/--";
      end if;
      Avg := Rssi_Sum / Rssi_Count;
      return "RSSI " & Trim_LL (Accum (Last_Rssi_dBm))
        & "/" & Trim_LL (Rssi_Min)
        & "/" & Trim_LL (Avg)
        & "/" & Trim_LL (Rssi_Max);
   end Rssi_Text;

   --  32-column RSSI history strip in rows 51 .. 56. Each sample is a
   --  3-pixel column at 4-pixel pitch. -100 .. -30 dBm is clipped to
   --  1 .. 6 rows; the -127 sentinel draws no bar.
   procedure Draw_Rssi_Graph is
      Sample : Integer;
      Level  : Integer;
      H      : Natural;
      Idx    : Natural;
      X      : Integer;
   begin
      if History_Count = 0 then
         return;
      end if;
      for K in 0 .. History_Count - 1 loop
         Idx := (History_Index + History_Size - History_Count + K)
           mod History_Size;
         Sample := Rssi_History (Idx);
         if Sample /= -127 then
            if Sample < -100 then
               Level := -100;
            elsif Sample > -30 then
               Level := -30;
            else
               Level := Sample;
            end if;
            H := 1 + ((Level + 100) * 5) / 70;
            if H > 6 then
               H := 6;
            end if;
            X := (History_Size - History_Count + K) * 4;
            Gfx.Fill_Rect (X, 57 - H, 3, H, True);
         end if;
      end loop;
   end Draw_Rssi_Graph;

   procedure Render_Receiver is
      St : SH1107_Driver.Write_Status := SH1107_Driver.Ok;
      Was_Flipped : constant Boolean :=
        SH1107_Driver.Flipped (Display);
      Delivery : constant String := Delivery_Text;
      Status_Text : constant String :=
        (if not Radio_Ok then "ERR"
         elsif Clock - Last_Fetch_Time > Milliseconds (3000) then "NO LINK"
         else "OK");
      Right_X : constant Integer := Delivery'Length * 10;
      Rx_Line : constant String :=
        "RX " & Trim_LL (Rx_Total);
      Lost_Line : constant String :=
        "LOST " & Trim_LL (Lost_Total);
      Seq_Line : constant String :=
        "SEQ " & Trim_LL (Accum (Last_Seq))
        & " TX T+" & Trim_LL (Last_Tx_Uptime) & "s";
      Count_Line : constant String :=
        "DUP " & Trim_LL (Dup_Total)
        & " NETDUP " & Trim_LL (Net_Dup_Total);
      Rssi_Line : constant String := Rssi_Text;
   begin
      if Was_Flipped then
         SH1107_Driver.Set_Flip (Display, I2C_Bus, False, St);
      end if;
      Gfx.Clear (On => False);

      --  Inverted header strip with title left and status tag right.
      Gfx.Fill_Rect
        (0, 0, SH1107_Codec.Width, 8, On => True);
      Gfx.Draw_String (1, 0, "RX HUB 01", Invert => True);
      Gfx.Draw_String
        (SH1107_Codec.Width - 6 * Status_Text'Length, 0,
         Status_Text, Invert => True);

      --  Big delivery percentage and the RX/LOST counters beside it.
      Draw_Big_Text (0, 8, Delivery);
      Gfx.Draw_String (Right_X, 8, Rx_Line, Invert => False);
      Gfx.Draw_String (Right_X, 15, Lost_Line, Invert => False);

      Gfx.Draw_String (0, 23, Seq_Line, Invert => False);
      Gfx.Draw_String (0, 30, Count_Line, Invert => False);

      if Has_Message and then Last_Len > 0 then
         Gfx.Draw_String (0, 37, Last_Message (1 .. Last_Len),
                          Invert => False);
      else
         Gfx.Draw_String (0, 37, Step_Text, Invert => False);
      end if;

      Gfx.Draw_String (0, 44, Rssi_Line, Invert => False);
      Draw_Rssi_Graph;
      Gfx.Draw_String (0, 57, "A:RST B:FLIP C:BLK", Invert => False);

      if Was_Flipped then
         SH1107_Driver.Set_Flip (Display, I2C_Bus, True, St);
      end if;
   end Render_Receiver;

   procedure Refresh_Display is
   begin
      Render_Receiver;
      SH1107_Driver.Flush (Display, I2C_Bus, Flush_St);
   end Refresh_Display;

begin
   LED.Configure (Output);
   Btn_A.Configure (Input, Pull_Up);
   Btn_B.Configure (Input, Pull_Up);
   Btn_C.Configure (Input, Pull_Up);

   if not USB.Device.Register_Class
     (This  => USB_Stack,
      Class => Serial_Port'Unchecked_Access)
   then
      loop
         LED.Toggle;
         delay until Clock + Milliseconds (100);
      end loop;
   end if;

   USB_Ready := USB_Stack.Initialize
     (Controller      => RP.Device.UDC'Access,
      Manufacturer    => USB.To_USB_String ("Fountain"),
      Product         => USB.To_USB_String ("Feather RP2040 Radio RX"),
      Serial_Number   => USB.To_USB_String ("0001"),
      Max_Packet_Size => 64) = USB.Device.Ok;

   --  Allow the SH1107 power rail to settle before init.
   delay until Clock + Milliseconds (100);
   RP2040_I2C1_Bus.Configure_Bus (I2C_Bus, 400_000);
   SH1107_Driver.Init (Display, I2C_Bus, OLED_St);
   Set_Step ("STEP 0: OLED");
   Refresh_Display;
   OLED_Ready := (OLED_St = SH1107_Driver.Ok);

   --  Start USB early so /dev/ttyACM0 enumerates cleanly.  Keep polling for
   --  one second before any serial write: the host debounces connect for
   --  about 100 ms and then resets the port, which clears endpoint buffers.
   if USB_Ready then
      USB_Stack.Start;
      for Settle in 1 .. 500 loop
         USB_Stack.Poll;
         delay until Clock + Milliseconds (2);
      end loop;
      Serial_Enabled := True;
   end if;

   --  Step 1: SPI1 bus setup.
   Set_Step ("STEP 1: SPI");
   Refresh_Display;
   Log ("STEP 1: SPI");
   USB_Stack.Poll;
   RP2040_SX1231_Bus.Configure_Bus (Radio_Bus);
   Log ("STEP 1: SPI DONE");
   USB_Stack.Poll;

   --  Step 2: RFM69HCW initialization through the sx1231_net adapter.
   Set_Step ("STEP 2: RADIO");
   Refresh_Display;
   Log ("STEP 2: RADIO");
   USB_Stack.Poll;
   Attach (Adp, Radio_Bus);
   Initialize (Adp, Config, Radio_Init_St);
   Configure (Net, Net_Cfg);
   Radio_Ok := Radio_Init_St = SX1231_Driver.Ok;
   Set_Step ("INIT DONE");
   Refresh_Display;
   Log ("Status=" & (if Radio_Ok then "OK" else "ERR"));
   USB_Stack.Poll;
   OLED_Ready := (OLED_St = SH1107_Driver.Ok
                  and then Flush_St = SH1107_Driver.Ok);

   if Serial_Enabled then
      Send ("BOOT | Role=RX | OLED=" & OLED_St'Image
            & " | Status=" & (if Radio_Ok then "OK" else "ERR") & CRLF);
   end if;

   Next_Stat := Clock + Seconds (5);
   Next_Sample := Clock + Milliseconds (20);
   Next_Display := Clock + Milliseconds (250);
   Next_OLED_Retry := Clock + Milliseconds (500);
   Next_Radio_Retry := Clock + Seconds (1);
   Next_Heartbeat := Clock + Seconds (1);

   loop
      USB_Stack.Poll;

      --  Service the link, then drain every buffered frame before any
      --  serial statistics or display work.
      if Radio_Ok then
         Service (Net, Adp, Ev);
         if Ev = Duplicate_Dropped then
            Net_Dup_Total := Net_Dup_Total + 1;
            Display_Dirty := True;
         end if;
         if Send_Result (Net) = SX1231_Net.Err_Radio then
            Radio_Ok := False;
            Display_Dirty := True;
            Log ("RADIO ERR");
         end if;
      end if;

      if Radio_Ok then
         loop
            Get_Received
              (Net, Src, Net_Payload, Net_Len, Rssi, F_St);
            exit when F_St = No_Data;

            Last_Rssi_dBm := Rssi;
            Last_Fetch_Time := Clock;
            Rx_Total := Rx_Total + 1;

            Rssi_History (History_Index) := Rssi;
            if History_Count < History_Size then
               History_Count := History_Count + 1;
            end if;
            if History_Index = History_Size - 1 then
               History_Index := 0;
            else
               History_Index := History_Index + 1;
            end if;

            Rssi_Sum := Rssi_Sum + Accum (Last_Rssi_dBm);
            if Rssi_Count = 0 then
               Rssi_Min := Accum (Last_Rssi_dBm);
               Rssi_Max := Accum (Last_Rssi_dBm);
            else
               if Accum (Last_Rssi_dBm) < Rssi_Min then
                  Rssi_Min := Accum (Last_Rssi_dBm);
               end if;
               if Accum (Last_Rssi_dBm) > Rssi_Max then
                  Rssi_Max := Accum (Last_Rssi_dBm);
               end if;
            end if;
            Rssi_Count := Rssi_Count + 1;

            declare
               N   : constant Natural :=
                 Natural'Min (Natural (Net_Len), 19);
               NP  : constant Natural := Natural (Net_Len);
               Rec : String (1 .. 64) := [others => ' '];
            begin
               Last_Message := [others => ' '];
               for I in 1 .. NP loop
                  Rec (I) := Character'Val (Natural (Net_Payload (I)));
               end loop;
               for I in 1 .. N loop
                  Last_Message (I) := Rec (I);
               end loop;
               Last_Len := N;
               Has_Message := True;

               if NP > 0 then
                  declare
                     Found : Boolean;
                     Recv  : constant Seq_Number :=
                       Parse_Seq (Rec (1 .. NP), Found);
                     T_Found : Boolean;
                     T_Val   : constant Accum :=
                       Parse_T (Rec (1 .. NP), T_Found);
                  begin
                     if T_Found then
                        Last_Tx_Uptime := T_Val;
                     end if;

                     if not Found then
                        Unparsed_Total := Unparsed_Total + 1;
                     elsif not Seq_Valid then
                        Last_Seq := Recv;
                        Seq_Valid := True;
                     elsif Recv = Last_Seq then
                        Dup_Total := Dup_Total + 1;
                     else
                        declare
                           Expected : constant Seq_Number := Last_Seq + 1;
                           Gap      : constant Seq_Number :=
                             Recv - Expected;
                        begin
                           if Recv /= Expected then
                              if Natural (Gap) in 1 .. 1000 then
                                 Lost_Total :=
                                   Lost_Total + Accum (Natural (Gap));
                                 Log ("LOSS," & Trim_LL (Uptime_Ms) & ","
                                      & Trim_LL (Accum (Natural (Expected)))
                                      & ","
                                      & Trim_LL (Accum (Natural (Recv)))
                                      & ","
                                      & Trim_LL (Accum (Natural (Gap))));
                              else
                                 Log ("RESYNC," & Trim_LL (Uptime_Ms) & ","
                                      & Trim_LL (Accum (Natural (Last_Seq)))
                                      & ","
                                      & Trim_LL (Accum (Natural (Recv))));
                              end if;
                           end if;
                           Last_Seq := Recv;
                        end;
                     end if;
                  end;
               else
                  Unparsed_Total := Unparsed_Total + 1;
               end if;
            end;

            LED.Toggle;
            Display_Dirty := True;
         end loop;
      end if;

      --  Periodic statistics line, every 5 s on an absolute schedule.
      if Clock >= Next_Stat then
         Next_Stat := Next_Stat + Seconds (5);
         Emit_Stat;
      end if;

      --  Retry a failed radio start every second; never a dead-end loop.
      if not Radio_Ok and then Clock >= Next_Radio_Retry then
         Next_Radio_Retry := Clock + Seconds (1);
         Initialize (Adp, Config, Radio_Init_St);
         Reinitialize (Net);
         Radio_Ok := Radio_Init_St = SX1231_Driver.Ok;
         if Radio_Ok then
            Log ("RADIO OK");
         else
            Log ("RADIO ERR");
         end if;
         Display_Dirty := True;
      end if;

      --  Display and buttons wait until the receive queue is drained.
      if Clock >= Next_Sample then
         Next_Sample := Clock + Milliseconds (20);
         declare
            Cur_A : constant Boolean := not Btn_A.Get;
            Cur_B : constant Boolean := not Btn_B.Get;
            Cur_C : constant Boolean := not Btn_C.Get;
         begin
            if Cur_A and then not Prev_A then
               Rx_Total := 0;
               Lost_Total := 0;
               Dup_Total := 0;
               Net_Dup_Total := 0;
               Unparsed_Total := 0;
               Last_Seq := 0;
               Seq_Valid := False;
               Last_Tx_Uptime := 0;
               Rssi_Min := 0;
               Rssi_Max := 0;
               Rssi_Sum := 0;
               Rssi_Count := 0;
               Last_Rssi_dBm := -127;
               Rssi_History := [others => -127];
               History_Index := 0;
               History_Count := 0;
               Has_Message := False;
               Last_Len := 0;
               Last_Message := [others => ' '];
               Display_Dirty := True;
            end if;

            if Cur_B and then not Prev_B then
               declare
                  Target : constant Boolean :=
                    not SH1107_Driver.Flipped (Display);
                  St : SH1107_Driver.Write_Status :=
                    SH1107_Driver.Ok;
               begin
                  SH1107_Driver.Set_Flip
                    (Display, I2C_Bus, Target, St);
                  if St = SH1107_Driver.Ok then
                     SH1107_Driver.Flush
                       (Display, I2C_Bus, St);
                  end if;
               end;
            end if;

            if Cur_C and then not Prev_C then
               declare
                  Target : constant Boolean :=
                    not SH1107_Driver.Blank (Display);
                  St : SH1107_Driver.Write_Status :=
                    SH1107_Driver.Ok;
               begin
                  SH1107_Driver.Set_Blank
                    (Display, I2C_Bus, Target, St);
                  if St = SH1107_Driver.Ok and then not Target then
                     SH1107_Driver.Flush
                       (Display, I2C_Bus, St);
                  end if;
               end;
            end if;

            Prev_A := Cur_A;
            Prev_B := Cur_B;
            Prev_C := Cur_C;
         end;
      end if;

      if not OLED_Ready and then Clock >= Next_OLED_Retry then
         Next_OLED_Retry := Clock + Milliseconds (500);
         SH1107_Driver.Init (Display, I2C_Bus, OLED_St);
         Refresh_Display;
         OLED_Ready := (OLED_St = SH1107_Driver.Ok
                        and then Flush_St = SH1107_Driver.Ok);
         Display_Dirty := False;
      end if;

      --  Once-a-second heartbeat refreshes the status tag for NO LINK
      --  aging, and rendering stays capped at one refresh per 250 ms.
      if Clock >= Next_Heartbeat then
         Next_Heartbeat := Next_Heartbeat + Seconds (1);
         Display_Dirty := True;
      end if;

      if Display_Dirty and then Clock >= Next_Display then
         Next_Display := Clock + Milliseconds (250);
         Refresh_Display;
         Display_Dirty := False;
      end if;

      delay until Clock + Milliseconds (5);
   end loop;
end Radio_Rx;
