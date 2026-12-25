with Ada.Real_Time;         use Ada.Real_Time;
with RP.Device;
with RP.GPIO;               use RP.GPIO;
with RP2040_SX1231_Bus;
with SX1231_Codec;
with SX1231_Driver;
with SX1231_Net;            use SX1231_Net;
with SX1231_Net.SX1231_Link; use SX1231_Net.SX1231_Link;

--  Headless 4 Hz sequenced net beacon for the Feather RP2040.
--  The node runs from any USB wall-wart supply with no host: there is no
--  USB stack, no enumeration, no serial settle loop, and no fatal path.
--  Boot and radio faults are retried from the main loop forever.
procedure Radio_Tx is
   use type SX1231_Driver.Status_Code;
   use type SX1231_Net.Submit_Status;
   use type SX1231_Net.Delivery_Status;
   use type SX1231_Net.Link_Event;

   type Seq_Number is mod 65536;
   subtype Accum is Long_Long_Integer;

   LED : GPIO_Point := (Pin => 13);

   Radio_Bus : RP2040_SX1231_Bus.RP2040_Bus
     (RP.Device.SPI_1'Access);
   Adp : Adapter;
   Net : Link;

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

   Net_Cfg : constant Net_Config :=
     (Node_Addr      => 16#02#,
      Broadcast_Addr => 16#FF#,
      Session_Id     => RP2040_SX1231_Bus.Boot_Session_Id,
      Ack_Window_Ms  => 30,
      Max_Attempts   => 3,
      Retry_Gap_Ms   => 5);

   Init_St      : SX1231_Driver.Status_Code := SX1231_Driver.Ok;
   Submit_St    : Submit_Status := Submitted;
   Ev           : Link_Event := Nothing;
   Radio_Ready  : Boolean := False;
   Recovering   : Boolean := False;
   In_Flight    : Boolean := False;

   Start_Time : constant Time := Clock;
   Tick_Period : constant Time_Span := Milliseconds (2);
   Next_Tick   : Time := Clock;
   Next_Tx     : Time := Clock + Milliseconds (250);
   Next_Init   : Time := Clock;
   Next_Blink  : Time := Clock;

   Seq : Seq_Number := 1;

   --  64-bit lifetime counters. There is no console on a headless beacon;
   --  the counters remain in RAM for debugger inspection.
   Count_Delivered    : Accum := 0;
   Count_No_Ack       : Accum := 0;
   Count_Channel_Busy : Accum := 0;
   Count_Radio_Err    : Accum := 0;
   Skipped            : Accum := 0;

   function Trim_LL (V : Accum) return String is
      Img : constant String := Accum'Image (V);
   begin
      if Img (Img'First) = ' ' then
         return Img (Img'First + 1 .. Img'Last);
      else
         return Img;
      end if;
   end Trim_LL;

   function Uptime_S return Accum is
   begin
      return Accum (To_Duration (Clock - Start_Time));
   end Uptime_S;

begin
   LED.Configure (Output);

   --  Let the 3.3 V rail settle before first SPI traffic.
   delay until Clock + Milliseconds (100);
   RP2040_SX1231_Bus.Configure_Bus (Radio_Bus);
   Attach (Adp, Radio_Bus);
   Initialize (Adp, Config, Init_St);
   Configure (Net, Net_Cfg);

   if Init_St = SX1231_Driver.Ok then
      Radio_Ready := True;
      Next_Tx := Clock + Milliseconds (250);
   else
      Next_Init := Clock + Seconds (1);
      Next_Blink := Clock;
   end if;

   Next_Tick := Clock + Tick_Period;

   loop
      if Radio_Ready then
         --  Service the link on every 2 ms tick.
         Service (Net, Adp, Ev);

         if Ev = Send_Completed then
            In_Flight := False;
            case Send_Result (Net) is
               when SX1231_Net.Delivered =>
                  Count_Delivered := Count_Delivered + 1;
               when SX1231_Net.No_Ack =>
                  Count_No_Ack := Count_No_Ack + 1;
               when SX1231_Net.Channel_Busy =>
                  Count_Channel_Busy := Count_Channel_Busy + 1;
               when SX1231_Net.Err_Radio =>
                  Count_Radio_Err := Count_Radio_Err + 1;
               when SX1231_Net.Pending =>
                  null;
            end case;
         end if;

         if Send_Result (Net) = SX1231_Net.Err_Radio then
            --  Enter fault recovery: fast blink, retry Initialize every 1 s.
            Radio_Ready := False;
            Recovering := True;
            In_Flight := False;
            Next_Init := Clock;
            Next_Blink := Clock;
         elsif Clock >= Next_Tx then
            Next_Tx := Next_Tx + Milliseconds (250);
            if not In_Flight then
               declare
                  Text : constant String :=
                    "S=" & Trim_LL (Accum (Seq))
                    & ",T=" & Trim_LL (Uptime_S);
                  Buf : SX1231_Codec.Byte_Array (1 .. 32) := [others => 0];
                  N   : constant Natural :=
                    Natural'Min (Text'Length, Buf'Length);
               begin
                  for I in 1 .. N loop
                     Buf (I) := SX1231_Codec.U8
                       (Character'Pos (Text (Text'First + I - 1)));
                  end loop;
                  Start_Send (Net, 16#01#, Buf (1 .. N), Submit_St);
                  if Submit_St = SX1231_Net.Submitted then
                     In_Flight := True;
                     Seq := Seq + 1;
                     LED.Toggle;
                  elsif Submit_St = SX1231_Net.Err_Busy then
                     Skipped := Skipped + 1;
                  end if;
               end;
            end if;
         end if;
      end if;

      if not Radio_Ready then
         --  Boot retry or fault recovery: rapid blink, retry every 1 s.
         if Clock >= Next_Blink then
            Next_Blink := Next_Blink + Milliseconds (100);
            LED.Toggle;
         end if;

         if Clock >= Next_Init then
            Next_Init := Next_Init + Seconds (1);
            Initialize (Adp, Config, Init_St);
            if Init_St = SX1231_Driver.Ok then
               if Recovering then
                  Reinitialize (Net);
                  Recovering := False;
               end if;
               In_Flight := False;
               Radio_Ready := True;
               Next_Tx := Clock + Milliseconds (250);
            end if;
         end if;
      end if;

      delay until Next_Tick;
      Next_Tick := Next_Tick + Tick_Period;
   end loop;
end Radio_Tx;
