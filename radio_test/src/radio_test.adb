with Ada.Real_Time;         use Ada.Real_Time;
with DS3231_Codec;          use DS3231_Codec;
with DS3231_Driver;
with Gfx_1bit;
with HAL;
with Last_Chance_Handler;
with RP.Device;
with RP.GPIO;               use RP.GPIO;
with RP2040_DS3231_Bus;
with RP2040_I2C_Writer;
with RP2040_SX1231_Bus;
with SH1107_Codec;
with SH1107_Driver;
with SX1231_Codec;
with SX1231_Driver;
with USB;
with USB.Device;
with USB.Device.Serial;

procedure Radio_Test is
   use type DS3231_Driver.IO_Status;
   use type SH1107_Driver.Write_Status;
   use type SX1231_Driver.Status_Code;
   use type USB.Device.Init_Result;

   LED   : GPIO_Point := (Pin => 13);
   Btn_A : constant GPIO_Point := (Pin => 9);
   Btn_B : constant GPIO_Point := (Pin => 6);
   Btn_C : constant GPIO_Point := (Pin => 5);

   USB_Stack   : USB.Device.USB_Device_Stack (Max_Classes => 1);
   Serial_Port : aliased USB.Device.Serial.Default_Serial_Class
     (TX_Buffer_Size => 256,
      RX_Buffer_Size => 256);

   OLED_Port : aliased RP2040_I2C_Writer.RP2040_Writer
     (RP.Device.I2CM_1'Access);
   RTC_Bus   : RP2040_DS3231_Bus.RP2040_Bus
     (RP.Device.I2CM_1'Access);
   Radio_Bus : RP2040_SX1231_Bus.RP2040_Bus
     (RP.Device.SPI_1'Access);

   Display : aliased SH1107_Driver.Display;
   Radio   : SX1231_Driver.Radio;

   Receiver_Mode  : Boolean := False;
   Node_Addr      : SX1231_Codec.U8 := 16#01#;
   Radio_Ok       : Boolean := False;
   USB_Ready      : Boolean := False;
   Has_Message    : Boolean := False;
   Last_Message   : String (1 .. 19) := [others => ' '];
   Last_Len       : Natural := 0;
   Rx_Count       : Natural := 0;
   Last_Rssi_dBm  : Integer := 0;
   Dest           : SX1231_Codec.U8 := 0;
   Payload        : SX1231_Codec.FIFO_Buffer := [others => 0];
   Payload_Len    : SX1231_Codec.Payload_Length := 0;
   Rx_St          : SX1231_Driver.Status_Code := SX1231_Driver.Ok;
   Tx_St          : SX1231_Driver.Status_Code := SX1231_Driver.Ok;
   Radio_Init_St  : SX1231_Driver.Status_Code := SX1231_Driver.Ok;
   OLED_St        : SH1107_Driver.Write_Status := SH1107_Driver.Ok;
   Flush_St       : SH1107_Driver.Write_Status := SH1107_Driver.Ok;
   OLED_Ready     : Boolean := False;
   RTC_St         : DS3231_Driver.IO_Status := DS3231_Driver.Ok;
   OSF_Tripped    : Boolean := False;
   Config         : SX1231_Driver.Radio_Config;
   Now            : Date_Time;
   Msg            : String (1 .. 19) := [others => ' '];
   Msg_Len        : Natural := 0;
   Prev_A, Prev_B, Prev_C : Boolean := False;
   Prev_DTE       : Boolean := False;
   Next_Sample    : Time := Clock + Milliseconds (20);
   Next_Tx        : Time := Clock + Seconds (1);
   Next_OLED_Retry : Time := Clock + Milliseconds (500);

   CRLF : constant String := ASCII.CR & ASCII.LF;

   function Trim_Image (V : Natural) return String is
      Img : constant String := Natural'Image (V);
   begin
      return Img (Img'First + 1 .. Img'Last);
   end Trim_Image;

   function Trim_Int (V : Integer) return String is
      Img : constant String := Integer'Image (V);
   begin
      if Img (Img'First) = ' ' then
         return Img (Img'First + 1 .. Img'Last);
      else
         return Img;
      end if;
   end Trim_Int;

   function Pad2 (V : Natural) return String is
      S : constant String := Trim_Image (V);
   begin
      if S'Length >= 2 then
         return S;
      else
         return "0" & S;
      end if;
   end Pad2;

   function Pad4 (V : Natural) return String is
   begin
      return Pad2 (V / 100) & Pad2 (V mod 100);
   end Pad4;

   function Format_Time (T : Date_Time) return String is
   begin
      return Pad4 (T.Year) & "-" & Pad2 (T.Month) & "-"
        & Pad2 (T.Day) & " " & Pad2 (T.Hour) & ":"
        & Pad2 (T.Minute) & ":" & Pad2 (T.Second);
   end Format_Time;

   function Format_Count (V : Natural) return String is
      S : constant String := Trim_Image (V);
   begin
      if V < 10 then
         return "00" & S;
      elsif V < 100 then
         return "0" & S;
      else
         return S;
      end if;
   end Format_Count;

   procedure Send (S : String) is
      Len : HAL.UInt32;
   begin
      Serial_Port.Write (RP.Device.UDC, S, Len);
   end Send;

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

   procedure Render_Receiver is
      St    : SH1107_Driver.Write_Status := SH1107_Driver.Ok;
      Was_Flipped : constant Boolean :=
        SH1107_Driver.Flipped (Display);
      Status_Text : constant String :=
        (if Radio_Ok then "OK" else "ERR");
      Count_Text  : constant String := Format_Count (Rx_Count);
      Line        : constant String :=
        "RSSI:" & Trim_Int (Last_Rssi_dBm) & "dBm #" & Count_Text;
   begin
      if Was_Flipped then
         SH1107_Driver.Set_Flip (Display, OLED_Port, False, St);
      end if;
      Gfx.Clear (On => False);

      Gfx.Draw_String (0, 0, "RX HUB 0x01", Invert => False);
      Gfx.Draw_String
        (SH1107_Codec.Width - 6 * Status_Text'Length, 0,
         Status_Text, Invert => False);

      if Has_Message then
         Gfx.Draw_String (0, 14, Last_Message (1 .. 10),
                          Invert => False);
         Gfx.Draw_String (0, 26, Last_Message (12 .. 19),
                          Invert => False);
      elsif not Radio_Ok then
         Gfx.Draw_String (0, 14, "RAD:" & Radio_Init_St'Image,
                          Invert => False);
      else
         Gfx.Draw_String (0, 14, "WAITING...", Invert => False);
      end if;

      Gfx.Draw_String (0, 38, Line, Invert => False);
      Gfx.Draw_String (0, 56, "A:RST  B:FLIP  C:BLK",
                       Invert => False);

      if Was_Flipped then
         SH1107_Driver.Set_Flip (Display, OLED_Port, True, St);
      end if;
   end Render_Receiver;

   procedure Refresh_Display is
   begin
      Render_Receiver;
      SH1107_Driver.Flush (Display, OLED_Port, Flush_St);
   end Refresh_Display;

begin
   LED.Configure (Output);

   --  Allow the 3.3V rail and attached FeatherWings to settle.
   delay until Clock + Milliseconds (100);

   --  Configure I2C1 (GPIO2 SDA, GPIO3 SCL) once at 400 kHz.
   RP2040_I2C_Writer.Configure_Bus;
   RP2040_I2C_Writer.Set_Baudrate (400_000);

   --  Detect hardware role: an OLED at 0x3C means receiver mode.
   SH1107_Driver.Init (Display, OLED_Port, OLED_St);
   Receiver_Mode := OLED_St = SH1107_Driver.Ok;
   if Receiver_Mode then
      Last_Chance_Handler.Set_Display
        (Display'Unchecked_Access, OLED_Port'Unchecked_Access);
      Node_Addr := 16#01#;
      --  Clear the OLED snow before the radio bus is initialized.
      Btn_A.Configure (Input, Pull_Up);
      Btn_B.Configure (Input, Pull_Up);
      Btn_C.Configure (Input, Pull_Up);
      Refresh_Display;
   else
      Node_Addr := 16#02#;
      DS3231_Driver.Init (RTC_Bus, OSF_Tripped, RTC_St);
   end if;

   --  Start USB early so /dev/ttyACM0 enumerates cleanly.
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
      Product         => USB.To_USB_String ("Feather RP2040 Radio Test"),
      Serial_Number   => USB.To_USB_String ("0001"),
      Max_Packet_Size => 64) = USB.Device.Ok;
   --  Initialize SPI1 and the RFM69HCW transceiver.
   RP2040_SX1231_Bus.Configure_Bus (Radio_Bus);
   Config :=
     (Frequency_Hz      => 915_000_000,
      Node_Addr         => Node_Addr,
      Broadcast_Addr    => 16#FF#,
      Power_dBm         => 13,
      Is_HCW            => True,
      LBT_Threshold_dBm => -85,
      LBT_Timeout_Ms    => 50,
      AES_Enabled       => False);
   SX1231_Driver.Initialize (Radio, Radio_Bus, Config, Radio_Init_St);
   Radio_Ok := Radio_Init_St = SX1231_Driver.Ok;

   if Receiver_Mode then
      --  Update the status text after the radio initialization result.
      Refresh_Display;
   end if;
   OLED_Ready := (OLED_St = SH1107_Driver.Ok
                  and then Flush_St = SH1107_Driver.Ok);

   --  Start USB after slow init, so the main loop polls USB continuously
   --  while the host enumerates the serial port.
   if USB_Ready then
      USB_Stack.Start;
   end if;

   Next_Sample := Clock + Milliseconds (20);
   Next_Tx := Clock + Seconds (1);
   Next_OLED_Retry := Clock + Milliseconds (500);

   loop
      USB_Stack.Poll;

      declare
         DTE : constant Boolean :=
           Serial_Port.List_Ctrl_State.DTE_Is_Present;
      begin
         if DTE and then not Prev_DTE then
            Send ("BOOT | Role="
                  & (if Receiver_Mode then "RX" else "TX")
                  & " | OLED_Init=" & OLED_St'Image
                  & " | OLED_Flush=" & Flush_St'Image
                  & " | Radio=" & Radio_Init_St'Image
                  & CRLF);
         end if;
         Prev_DTE := DTE;
      end;

      if Receiver_Mode then
         if not OLED_Ready and then Clock >= Next_OLED_Retry then
            Next_OLED_Retry := Clock + Milliseconds (500);
            SH1107_Driver.Init (Display, OLED_Port, OLED_St);
            Refresh_Display;
            OLED_Ready := (OLED_St = SH1107_Driver.Ok
                           and then Flush_St = SH1107_Driver.Ok);
         end if;

         if Clock >= Next_Sample then
            Next_Sample := Next_Sample + Milliseconds (20);
            declare
               Cur_A : constant Boolean := not Btn_A.Get;
               Cur_B : constant Boolean := not Btn_B.Get;
               Cur_C : constant Boolean := not Btn_C.Get;
            begin
               if Cur_A and then not Prev_A then
                  Rx_Count := 0;
                  Has_Message := False;
                  Last_Len := 0;
                  Last_Message := [others => ' '];
                  Refresh_Display;
               end if;

               if Cur_B and then not Prev_B then
                  declare
                     Target : constant Boolean :=
                       not SH1107_Driver.Flipped (Display);
                     St : SH1107_Driver.Write_Status :=
                       SH1107_Driver.Ok;
                  begin
                     SH1107_Driver.Set_Flip
                       (Display, OLED_Port, Target, St);
                     if St = SH1107_Driver.Ok then
                        SH1107_Driver.Flush
                          (Display, OLED_Port, St);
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
                       (Display, OLED_Port, Target, St);
                     if St = SH1107_Driver.Ok and then not Target then
                        SH1107_Driver.Flush
                          (Display, OLED_Port, St);
                     end if;
                  end;
               end if;

               Prev_A := Cur_A;
               Prev_B := Cur_B;
               Prev_C := Cur_C;
            end;
         end if;

         if Radio_Ok
           and then SX1231_Driver.Is_Payload_Ready (Radio, Radio_Bus)
         then
            SX1231_Driver.Receive
              (Radio, Radio_Bus, Dest, Payload, Payload_Len, Rx_St);
            if Rx_St = SX1231_Driver.Ok then
               Radio_Ok := True;
               Last_Rssi_dBm := SX1231_Driver.Last_RSSI_dBm (Radio);
               Rx_Count := Rx_Count + 1;
               declare
                  N : constant Natural :=
                    Natural'Min (Natural (Payload_Len), 19);
               begin
                  Last_Message := [others => ' '];
                  for I in 1 .. N loop
                     Last_Message (I) :=
                       Character'Val (Natural (Payload (I)));
                  end loop;
                  Last_Len := N;
                  Has_Message := True;
               end;
               LED.Toggle;
               Refresh_Display;
               if Serial_Port.List_Ctrl_State.DTE_Is_Present then
                  Send ("[RX] ");
                  if Last_Len > 0 then
                     Send (Last_Message (1 .. Last_Len));
                  end if;
                  Send (" | RSSI=" & Trim_Int (Last_Rssi_dBm)
                        & "dBm" & CRLF);
               end if;
            else
               Radio_Ok := False;
               Refresh_Display;
            end if;
         end if;
      else
         if Clock >= Next_Tx then
            Next_Tx := Next_Tx + Seconds (1);
            DS3231_Driver.Read_Time (RTC_Bus, Now, RTC_St);
            if RTC_St = DS3231_Driver.Ok then
               Msg := Format_Time (Now);
               Msg_Len := 19;
            else
               Msg := [others => ' '];
               Msg (1 .. 7) := "RTC_ERR";
               Msg_Len := 7;
            end if;

            declare
               Buf : SX1231_Codec.Byte_Array (1 .. 19) :=
                 [others => 0];
            begin
               for I in 1 .. Msg_Len loop
                  Buf (I) := SX1231_Codec.U8
                    (Character'Pos (Msg (I)));
               end loop;
               SX1231_Driver.Transmit
                 (Radio, Radio_Bus, 16#01#, Buf (1 .. Msg_Len),
                  Tx_St);
               LED.Toggle;
               if Serial_Port.List_Ctrl_State.DTE_Is_Present then
                  Send ("[TX] " & Msg (1 .. Msg_Len) & " -> "
                        & Tx_St'Image & CRLF);
               end if;
            end;
         end if;
      end if;
   end loop;
end Radio_Test;
