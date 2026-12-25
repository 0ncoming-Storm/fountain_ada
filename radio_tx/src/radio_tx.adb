with Ada.Real_Time;         use Ada.Real_Time;
with DS3231_Codec;          use DS3231_Codec;
with DS3231_Driver;
with HAL;
with RP.Device;
with RP.GPIO;               use RP.GPIO;
with RP2040_DS3231_Bus;
with RP2040_SX1231_Bus;
with SX1231_Codec;
with SX1231_Driver;
with USB;
with USB.Device;
with USB.Device.Serial;

procedure Radio_Tx is
   use type DS3231_Driver.IO_Status;
   use type SX1231_Driver.Status_Code;
   use type USB.Device.Init_Result;

   LED : GPIO_Point := (Pin => 13);

   USB_Stack   : USB.Device.USB_Device_Stack (Max_Classes => 1);
   Serial_Port : aliased USB.Device.Serial.Default_Serial_Class
     (TX_Buffer_Size => 256,
      RX_Buffer_Size => 256);

   RTC_Bus   : RP2040_DS3231_Bus.RP2040_Bus
     (RP.Device.I2CM_1'Access);
   Radio_Bus : RP2040_SX1231_Bus.RP2040_Bus
     (RP.Device.SPI_1'Access);

   Radio : SX1231_Driver.Radio;
   Config : constant SX1231_Driver.Radio_Config :=
     (Frequency_Hz      => 915_000_000,
      Node_Addr         => 16#02#,
      Broadcast_Addr    => 16#FF#,
      Power_dBm         => 13,
      Is_HCW            => True,
      LBT_Threshold_dBm => -85,
      LBT_Timeout_Ms    => 50,
      AES_Enabled       => False);

   RTC_St        : DS3231_Driver.IO_Status := DS3231_Driver.Ok;
   OSF_Tripped   : Boolean := False;
   Radio_Init_St : SX1231_Driver.Status_Code := SX1231_Driver.Ok;
   Tx_St         : SX1231_Driver.Status_Code := SX1231_Driver.Ok;
   USB_Ready     : Boolean := False;
   Now           : Date_Time;
   Msg           : String (1 .. 19) := [others => ' '];
   Msg_Len       : Natural := 0;
   Prev_DTE      : Boolean := False;
   Next_Tx       : Time := Clock + Seconds (1);

   CRLF : constant String := ASCII.CR & ASCII.LF;

   function Trim_Image (V : Natural) return String is
      Img : constant String := Natural'Image (V);
   begin
      return Img (Img'First + 1 .. Img'Last);
   end Trim_Image;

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

   procedure Send (S : String) is
      Len : HAL.UInt32;
   begin
      Serial_Port.Write (RP.Device.UDC, S, Len);
   end Send;

begin
   LED.Configure (Output);

   --  Allow the 3.3V rail and the DS3231 to settle before I2C traffic.
   delay until Clock + Milliseconds (100);
   RP2040_DS3231_Bus.Configure_Bus (RTC_Bus, 400_000);
   DS3231_Driver.Init (RTC_Bus, OSF_Tripped, RTC_St);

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
      Product         => USB.To_USB_String ("Feather RP2040 Radio TX"),
      Serial_Number   => USB.To_USB_String ("0001"),
      Max_Packet_Size => 64) = USB.Device.Ok;

   --  Start USB early so /dev/ttyACM0 enumerates cleanly.
   if USB_Ready then
      USB_Stack.Start;
      for Settle in 1 .. 50 loop
         USB_Stack.Poll;
         delay until Clock + Milliseconds (2);
      end loop;
   end if;

   --  Initialize SPI1 and the RFM69HCW transceiver.
   RP2040_SX1231_Bus.Configure_Bus (Radio_Bus);
   SX1231_Driver.Initialize (Radio, Radio_Bus, Config, Radio_Init_St);

   Next_Tx := Clock + Seconds (1);

   loop
      USB_Stack.Poll;

      declare
         DTE : constant Boolean :=
           Serial_Port.List_Ctrl_State.DTE_Is_Present;
      begin
         if DTE and then not Prev_DTE then
            Send ("BOOT | Role=TX | RTC=" & RTC_St'Image
                  & " | RFM69 Status=" & Radio_Init_St'Image & CRLF);
         end if;
         Prev_DTE := DTE;
      end;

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
            Buf : SX1231_Codec.Byte_Array (1 .. 19) := [others => 0];
         begin
            for I in 1 .. Msg_Len loop
               Buf (I) := SX1231_Codec.U8
                 (Character'Pos (Msg (I)));
            end loop;
            SX1231_Driver.Transmit
              (Radio, Radio_Bus, 16#01#, Buf (1 .. Msg_Len), Tx_St);
         end;

         LED.Toggle;
         if Serial_Port.List_Ctrl_State.DTE_Is_Present then
            Send ("[TX] " & Msg (1 .. Msg_Len) & " -> "
                  & Tx_St'Image & CRLF);
         end if;
      end if;
   end loop;
end Radio_Tx;
