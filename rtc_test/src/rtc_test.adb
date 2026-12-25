with Ada.Real_Time;         use Ada.Real_Time;
with DS3231_Codec;          use DS3231_Codec;
with DS3231_Driver;
with HAL;
with RP.Device;
with RP.GPIO;               use RP.GPIO;
with RP2040_I2C1_Bus;
with USB;
with USB.Device;
with USB.Device.Serial;

procedure Rtc_Test is
   use type HAL.UInt32;
   use type DS3231_Driver.IO_Status;
   use type USB.Device.Init_Result;

   LED : GPIO_Point := (Pin => 13);

   USB_Stack   : USB.Device.USB_Device_Stack (Max_Classes => 1);
   Serial_Port : aliased USB.Device.Serial.Default_Serial_Class
     (TX_Buffer_Size => 256,
      RX_Buffer_Size => 256);

   I2C_Bus  : aliased RP2040_I2C1_Bus.I2C1_Bus
     (RP.Device.I2CM_1'Access);
   Baudrate : RP2040_I2C1_Bus.I2C1_Baudrate := 400_000;

   RTC_Ready : Boolean := False;
   Next_Tick : Time := Clock + Seconds (1);

   Rx_Char : String (1 .. 1);
   Rx_Len  : HAL.UInt32;

   subtype Sync_String is String (1 .. 19);
   Sync_Buf      : Sync_String;
   Sync_Len      : Natural := 0;
   Sync_Active   : Boolean := False;
   Sync_Overflow : Boolean := False;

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

   function Bool_Image (B : Boolean) return String is
   begin
      if B then
         return "TRUE";
      else
         return "FALSE";
      end if;
   end Bool_Image;

   function Status_Image (St : DS3231_Driver.IO_Status) return String is
   begin
      case St is
         when DS3231_Driver.Ok => return "OK";
         when DS3231_Driver.Err_IO => return "ERR_IO";
         when DS3231_Driver.Err_Bad_Data => return "ERR_BAD_DATA";
      end case;
   end Status_Image;

   function Rate_Tag
     (Rate : RP2040_I2C1_Bus.I2C1_Baudrate) return String
   is
   begin
      if Rate = 400_000 then
         return "400kHz";
      else
         return "100kHz";
      end if;
   end Rate_Tag;

   procedure Send (S : String) is
      Len : HAL.UInt32;
   begin
      Serial_Port.Write (RP.Device.UDC, S, Len);
   end Send;

   procedure Do_Init (Report : Boolean := False) is
      OSF : Boolean;
      St  : DS3231_Driver.IO_Status;
   begin
      DS3231_Driver.Init (I2C_Bus, OSF, St);
      RTC_Ready := St = DS3231_Driver.Ok;
      if Report then
         Send ("INIT | OSF=" & Bool_Image (OSF) & " | Status="
           & Status_Image (St) & CRLF);
      end if;
   end Do_Init;

   procedure Print_Status is
      Now     : Date_Time;
      Time_St : DS3231_Driver.IO_Status;
      OSF     : Boolean;
      OSF_St  : DS3231_Driver.IO_Status;
   begin
      DS3231_Driver.Read_Time (I2C_Bus, Now, Time_St);
      USB_Stack.Poll;
      DS3231_Driver.Check_Oscillator_Stopped (I2C_Bus, OSF, OSF_St);
      if Time_St = DS3231_Driver.Ok then
         Send (Format_Time (Now) & " | OSF=" & Bool_Image (OSF)
           & " | Rate=" & Rate_Tag (Baudrate) & " | Status="
           & Status_Image (OSF_St) & CRLF);
      else
         Send ("---- -- -- --:--:-- | OSF=" & Bool_Image (OSF)
           & " | Rate=" & Rate_Tag (Baudrate) & " | Status="
           & Status_Image (Time_St) & CRLF);
      end if;
   end Print_Status;

   function Is_Digits (S : String) return Boolean is
   begin
      for C of S loop
         if C not in '0' .. '9' then
            return False;
         end if;
      end loop;
      return True;
   end Is_Digits;

   function To_Number (S : String) return Natural is
      V : Natural := 0;
   begin
      for C of S loop
         V := V * 10 + (Character'Pos (C) - Character'Pos ('0'));
      end loop;
      return V;
   end To_Number;

   function Parse_Sync_Time
     (S      : Sync_String;
      Target : out Date_Time) return Boolean
   is
   begin
      Target := Default_Time;
      if S (5) /= '-'
        or else S (8) /= '-'
        or else S (11) /= ' '
        or else S (14) /= ':'
        or else S (17) /= ':'
      then
         return False;
      end if;

      if not Is_Digits (S (1 .. 4))
        or else not Is_Digits (S (6 .. 7))
        or else not Is_Digits (S (9 .. 10))
        or else not Is_Digits (S (12 .. 13))
        or else not Is_Digits (S (15 .. 16))
        or else not Is_Digits (S (18 .. 19))
      then
         return False;
      end if;

      declare
         Year   : constant Natural := To_Number (S (1 .. 4));
         Month  : constant Natural := To_Number (S (6 .. 7));
         Day    : constant Natural := To_Number (S (9 .. 10));
         Hour   : constant Natural := To_Number (S (12 .. 13));
         Minute : constant Natural := To_Number (S (15 .. 16));
         Second : constant Natural := To_Number (S (18 .. 19));
      begin
         if Year not in 2000 .. 2099
           or else Month not in 1 .. 12
           or else Day not in 1 .. 31
           or else Hour not in 0 .. 23
           or else Minute not in 0 .. 59
           or else Second not in 0 .. 59
         then
            return False;
         end if;

         Target := (Year => Year, Month => Month, Day => Day,
                    Hour => Hour, Minute => Minute, Second => Second);
         return True;
      end;
   end Parse_Sync_Time;

   procedure Handle_Command (C : Character) is
   begin
      case C is
         when 's' | 'S' =>
            declare
               Target : constant Date_Time :=
                 (Year => 2026, Month => 12, Day => 24,
                  Hour => 16, Minute => 21, Second => 0);
               St     : DS3231_Driver.IO_Status;
               OSF    : Boolean;
               OSF_St : DS3231_Driver.IO_Status;
            begin
               DS3231_Driver.Set_Time (I2C_Bus, Target, St);
               if St = DS3231_Driver.Ok then
                  DS3231_Driver.Check_Oscillator_Stopped
                    (I2C_Bus, OSF, OSF_St);
                  if OSF_St = DS3231_Driver.Ok then
                     Send ("SET 2026-12-24 16:21:00 | OSF="
                       & Bool_Image (OSF) & " | Status=OK" & CRLF);
                  else
                     Send ("SET 2026-12-24 16:21:00 | Status="
                       & Status_Image (OSF_St) & CRLF);
                  end if;
               else
                  Send ("SET 2026-12-24 16:21:00 | Status="
                    & Status_Image (St) & CRLF);
               end if;
            end;

         when 'f' | 'F' =>
            if Baudrate = 400_000 then
               Baudrate := 100_000;
            else
               Baudrate := 400_000;
            end if;
            RP2040_I2C1_Bus.Set_Baudrate (I2C_Bus, Baudrate);
            Send ("BAUDRATE=" & Rate_Tag (Baudrate) & CRLF);

         when 'i' | 'I' =>
            Do_Init (Report => True);

         when 'h' | 'H' | '?' =>
            Send ("Commands: [s]et 2026-12-24 16:21:00, "
              & "[f]lip 100k/400k, [i]nit, [h]elp" & CRLF);

         when others =>
            null;
      end case;
   end Handle_Command;

   procedure Process_Char (C : Character) is
      Target : Date_Time;
      St     : DS3231_Driver.IO_Status;
   begin
      if Sync_Active then
         if C = ASCII.CR or else C = ASCII.LF then
            if not Sync_Overflow and then Sync_Len = 19
              and then Parse_Sync_Time (Sync_Buf, Target)
            then
               DS3231_Driver.Set_Time (I2C_Bus, Target, St);
               if St = DS3231_Driver.Ok then
                  Send ("SYNCED " & Format_Time (Target)
                    & " | OSF=FALSE | Status=OK" & CRLF);
               else
                  Send ("SYNCED " & Format_Time (Target)
                    & " | Status=" & Status_Image (St) & CRLF);
               end if;
            else
               Send ("ERR_PARSE" & CRLF);
            end if;
            Sync_Active := False;
            Sync_Len := 0;
            Sync_Overflow := False;
         else
            if Sync_Len < 19 then
               Sync_Len := Sync_Len + 1;
               Sync_Buf (Sync_Len) := C;
            else
               Sync_Overflow := True;
            end if;
         end if;
      elsif C = 't' or else C = 'T' then
         Sync_Active := True;
         Sync_Len := 0;
         Sync_Overflow := False;
      else
         Handle_Command (C);
      end if;
   end Process_Char;

begin
   LED.Configure (Output);

   --  Let the 3.3V rail and the DS3231 settle before I2C traffic.
   delay until Clock + Milliseconds (100);

   --  Complete slow I2C init before USB enumeration starts, so that
   --  USB_Stack.Poll can service setup packets without interruption.
   RP2040_I2C1_Bus.Configure_Bus (I2C_Bus, 400_000);
   Do_Init;

   if not USB.Device.Register_Class
     (This  => USB_Stack,
      Class => Serial_Port'Unchecked_Access)
   then
      loop
         LED.Toggle;
         delay until Clock + Milliseconds (100);
      end loop;
   end if;

   if USB_Stack.Initialize
     (Controller      => RP.Device.UDC'Access,
      Manufacturer    => USB.To_USB_String ("Fountain"),
      Product         => USB.To_USB_String ("Feather RP2040 RTC Test"),
      Serial_Number   => USB.To_USB_String ("0001"),
      Max_Packet_Size => 64) = USB.Device.Ok
   then
      USB_Stack.Start;
      Next_Tick := Clock + Seconds (1);
   end if;

   loop
      USB_Stack.Poll;

      if Serial_Port.List_Ctrl_State.DTE_Is_Present then
         Serial_Port.Read (Rx_Char, Rx_Len);
         if Natural (Rx_Len) > 0 then
            Process_Char (Rx_Char (1));
         end if;
      end if;

      if Clock >= Next_Tick then
         Next_Tick := Next_Tick + Seconds (1);
         LED.Toggle;
         if not RTC_Ready then
            Do_Init;
         end if;
         if Serial_Port.List_Ctrl_State.DTE_Is_Present then
            Print_Status;
         end if;
      end if;
   end loop;
end Rtc_Test;
