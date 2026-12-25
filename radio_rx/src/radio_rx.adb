with Ada.Real_Time;         use Ada.Real_Time;
with Gfx_1bit;
with HAL;
with RP.Device;
with RP.GPIO;               use RP.GPIO;
with RP2040_I2C_Writer;
with RP2040_SX1231_Bus;
with SH1107_Codec;
with SH1107_Driver;
with SX1231_Codec;
with SX1231_Driver;
with USB;
with USB.Device;
with USB.Device.Serial;

procedure Radio_Rx is
   use type SH1107_Driver.Write_Status;
   use type SX1231_Driver.Status_Code;
   use type USB.Device.Init_Result;

   LED   : GPIO_Point := (Pin => 13);
   Btn_A : constant GPIO_Point := (Pin => 9);
   Btn_B : constant GPIO_Point := (Pin => 6);
   Btn_C : constant GPIO_Point := (Pin => 5);
   Max_Chars : constant := SH1107_Codec.Width / 6;

   USB_Stack   : USB.Device.USB_Device_Stack (Max_Classes => 1);
   Serial_Port : aliased USB.Device.Serial.Default_Serial_Class
     (TX_Buffer_Size => 256,
      RX_Buffer_Size => 256);

   OLED_Port : RP2040_I2C_Writer.RP2040_Writer
     (RP.Device.I2CM_1'Access);
   Radio_Bus : RP2040_SX1231_Bus.RP2040_Bus
     (RP.Device.SPI_1'Access);

   Display : SH1107_Driver.Display;
   Radio   : SX1231_Driver.Radio;
   Config  : constant SX1231_Driver.Radio_Config :=
     (Frequency_Hz      => 915_000_000,
      Node_Addr         => 16#01#,
      Broadcast_Addr    => 16#FF#,
      Power_dBm         => 13,
      Is_HCW            => True,
      LBT_Threshold_dBm => -85,
      LBT_Timeout_Ms    => 50,
      AES_Enabled       => False);

   Radio_Ok       : Boolean := False;
   Init_Done      : Boolean := False;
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
   Radio_Init_St  : SX1231_Driver.Status_Code := SX1231_Driver.Ok;
   OLED_St        : SH1107_Driver.Write_Status := SH1107_Driver.Ok;
   Flush_St       : SH1107_Driver.Write_Status := SH1107_Driver.Ok;
   OLED_Ready     : Boolean := False;
   Step_Text      : String (1 .. 13) := [others => ' '];
   Prev_A, Prev_B, Prev_C : Boolean := False;
   Prev_DTE       : Boolean := False;
   Next_Sample    : Time := Clock + Milliseconds (20);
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

   procedure Log (S : String) is
   begin
      if Serial_Port.List_Ctrl_State.DTE_Is_Present then
         Send (S & CRLF);
      end if;
   end Log;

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
      St : SH1107_Driver.Write_Status := SH1107_Driver.Ok;
      Was_Flipped : constant Boolean :=
        SH1107_Driver.Flipped (Display);
      Status_Text : constant String :=
        (if Radio_Ok then "OK" else "ERR");
      Count_Text  : constant String := Format_Count (Rx_Count);
      Rssi_Line   : constant String :=
        "RSSI:" & Trim_Int (Last_Rssi_dBm) & "dBm #" & Count_Text;
      Status_Full : constant String :=
        (if Init_Done then "Status=" & Radio_Init_St'Image
         else "Status=PENDING");
      N : constant Natural := Natural'Min (Status_Full'Length, Max_Chars);
   begin
      if Was_Flipped then
         SH1107_Driver.Set_Flip (Display, OLED_Port, False, St);
      end if;
      Gfx.Clear (On => False);

      Gfx.Draw_String (0, 0, "RX HUB 0x01", Invert => False);
      Gfx.Draw_String
        (SH1107_Codec.Width - 6 * Status_Text'Length, 0,
         Status_Text, Invert => False);

      if Has_Message and then Last_Len > 0 then
         Gfx.Draw_String (0, 14, Last_Message (1 .. Last_Len),
                          Invert => False);
      else
         Gfx.Draw_String (0, 14, Step_Text, Invert => False);
      end if;

      Gfx.Draw_String
        (0, 26,
         Status_Full (Status_Full'First
                      .. Status_Full'First + N - 1),
         Invert => False);
      if Status_Full'Length > Max_Chars then
         Gfx.Draw_String
           (0, 38,
            Status_Full (Status_Full'First + Max_Chars
                         .. Status_Full'Last),
            Invert => False);
      end if;

      Gfx.Draw_String (0, 48, Rssi_Line, Invert => False);
      Gfx.Draw_String (0, 56, "A:RST B:FLIP C:BLK", Invert => False);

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
   RP2040_I2C_Writer.Configure_Bus;
   RP2040_I2C_Writer.Set_Baudrate (400_000);
   SH1107_Driver.Init (Display, OLED_Port, OLED_St);
   Set_Step ("STEP 0: OLED");
   Refresh_Display;
   OLED_Ready := (OLED_St = SH1107_Driver.Ok);

   --  Start USB early so /dev/ttyACM0 enumerates cleanly.
   if USB_Ready then
      USB_Stack.Start;
      for Settle in 1 .. 50 loop
         USB_Stack.Poll;
         delay until Clock + Milliseconds (2);
      end loop;
   end if;

   --  Step 1: SPI1 bus setup.
   Set_Step ("STEP 1: SPI");
   Refresh_Display;
   Log ("STEP 1: SPI");
   USB_Stack.Poll;
   RP2040_SX1231_Bus.Configure_Bus (Radio_Bus);
   Log ("STEP 1: SPI DONE");
   USB_Stack.Poll;

   --  Step 2: RFM69HCW initialization.
   Set_Step ("STEP 2: RADIO");
   Refresh_Display;
   Log ("STEP 2: RADIO");
   USB_Stack.Poll;
   SX1231_Driver.Initialize (Radio, Radio_Bus, Config, Radio_Init_St);
   Init_Done := True;
   Radio_Ok := Radio_Init_St = SX1231_Driver.Ok;
   Set_Step ("INIT DONE");
   Refresh_Display;
   Log ("Status=" & Radio_Init_St'Image);
   USB_Stack.Poll;
   OLED_Ready := (OLED_St = SH1107_Driver.Ok
                  and then Flush_St = SH1107_Driver.Ok);

   Next_Sample := Clock + Milliseconds (20);
   Next_OLED_Retry := Clock + Milliseconds (500);

   loop
      USB_Stack.Poll;

      declare
         DTE : constant Boolean :=
           Serial_Port.List_Ctrl_State.DTE_Is_Present;
      begin
         if DTE and then not Prev_DTE then
            Send ("BOOT | Role=RX | OLED=" & OLED_St'Image
                  & " | Status=" & Radio_Init_St'Image & CRLF);
         end if;
         Prev_DTE := DTE;
      end;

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
   end loop;
end Radio_Rx;
