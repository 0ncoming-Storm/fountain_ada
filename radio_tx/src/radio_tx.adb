with Ada.Real_Time;         use Ada.Real_Time;
with DS3231_Driver;
with HAL;
with RP.Device;
with RP.GPIO;               use RP.GPIO;
with RP2040_I2C1_Bus;
with RP2040_SX1231_Bus;
with SX1231_Codec;
with SX1231_Driver;
with USB;
with USB.Device;
with USB.Device.Serial;

--  4 Hz sequenced beacon. Payload: "S=<seq>,T=<uptime_s>".
--  One TXSTAT line every 5 s; no per-packet serial output.
procedure Radio_Tx is
   use type SX1231_Driver.Status_Code;
   use type USB.Device.Init_Result;

   type Seq_Number is mod 65536;
   subtype Accum is Long_Long_Integer;

   LED : GPIO_Point := (Pin => 13);

   USB_Stack   : USB.Device.USB_Device_Stack (Max_Classes => 1);
   Serial_Port : aliased USB.Device.Serial.Default_Serial_Class
     (TX_Buffer_Size => 256,
      RX_Buffer_Size => 256);

   I2C_Bus : aliased RP2040_I2C1_Bus.I2C1_Bus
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
      AES_Enabled       => False,
      AES_Key           => [others => 0]);

   RTC_St        : DS3231_Driver.IO_Status := DS3231_Driver.Ok;
   OSF_Tripped   : Boolean := False;
   Radio_Init_St : SX1231_Driver.Status_Code := SX1231_Driver.Ok;
   Tx_St         : SX1231_Driver.Status_Code := SX1231_Driver.Ok;
   USB_Ready      : Boolean := False;
   Serial_Enabled : Boolean := False;

   Start_Time : constant Time := Clock;
   Next_Tx    : Time := Clock + Milliseconds (250);
   Next_Stat  : Time := Clock + Seconds (5);
   Seq        : Seq_Number := 1;
   Last_Seq   : Seq_Number := 0;
   Tx_Total   : Accum := 0;
   Err_Total  : Accum := 0;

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

   function Uptime_S return Accum is
   begin
      return Accum (To_Duration (Clock - Start_Time));
   end Uptime_S;

   procedure Send (S : String) is
      Len : HAL.UInt32;
   begin
      Serial_Port.Write (RP.Device.UDC, S, Len);
   end Send;

begin
   LED.Configure (Output);

   --  Allow the 3.3V rail and the DS3231 to settle before I2C traffic.
   delay until Clock + Milliseconds (100);
   RP2040_I2C1_Bus.Configure_Bus (I2C_Bus, 400_000);
   DS3231_Driver.Init (I2C_Bus, OSF_Tripped, RTC_St);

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

   --  Start USB early so /dev/ttyACM0 enumerates cleanly.  Keep polling for
   --  one second before any serial write: the host debounces connect for
   --  about 100 ms and then resets the port, which clears endpoint buffers.
   --  Writing before that can leave the serial class TX_In_Progress stuck.
   --  Also do not use List_Ctrl_State.DTE_Is_Present: the class leaves that
   --  state uninitialized until the host sends its first control request.
   if USB_Ready then
      USB_Stack.Start;
      for Settle in 1 .. 500 loop
         USB_Stack.Poll;
         delay until Clock + Milliseconds (2);
      end loop;
      Serial_Enabled := True;
   end if;

   --  Initialize SPI1 and the RFM69HCW transceiver.
   RP2040_SX1231_Bus.Configure_Bus (Radio_Bus);
   SX1231_Driver.Initialize (Radio, Radio_Bus, Config, Radio_Init_St);

   if Serial_Enabled then
      Send ("BOOT | Role=TX | RTC=" & RTC_St'Image
            & " | RFM69 Status=" & Radio_Init_St'Image & CRLF);
   end if;

   Next_Tx := Clock + Milliseconds (250);
   Next_Stat := Clock + Seconds (5);

   loop
      USB_Stack.Poll;

      if Clock >= Next_Tx then
         Next_Tx := Next_Tx + Milliseconds (250);
         declare
            Text : constant String :=
              "S=" & Trim_LL (Accum (Seq)) & ",T=" & Trim_LL (Uptime_S);
            Buf : SX1231_Codec.Byte_Array (1 .. 32) := [others => 0];
            N   : constant Natural :=
              Natural'Min (Text'Length, Buf'Length);
         begin
            for I in 1 .. N loop
               Buf (I) := SX1231_Codec.U8
                 (Character'Pos (Text (Text'First + I - 1)));
            end loop;
            SX1231_Driver.Transmit
              (Radio, Radio_Bus, 16#01#, Buf (1 .. N), Tx_St);
            Tx_Total := Tx_Total + 1;
            Last_Seq := Seq;
            if Tx_St /= SX1231_Driver.Ok then
               Err_Total := Err_Total + 1;
            end if;
            Seq := Seq + 1;
         end;
         LED.Toggle;
      end if;

      if Clock >= Next_Stat then
         Next_Stat := Next_Stat + Seconds (5);
         if Serial_Enabled then
            Send ("TXSTAT," & Trim_LL (Uptime_Ms) & ","
                  & Trim_LL (Tx_Total) & ","
                  & Trim_LL (Accum (Last_Seq)) & ","
                  & Trim_LL (Err_Total) & CRLF);
         end if;
      end if;

      --  Sleep until the next TX tick, but poll USB at least every 10 ms.
      declare
         Poll_Wake : constant Time := Clock + Milliseconds (10);
      begin
         if Next_Tx < Poll_Wake then
            if Next_Tx > Clock then
               delay until Next_Tx;
            end if;
         else
            delay until Poll_Wake;
         end if;
      end;
   end loop;
end Radio_Tx;
