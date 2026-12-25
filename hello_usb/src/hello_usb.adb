with Ada.Real_Time;     use Ada.Real_Time;
with App_UI;
with RP.Device;
with RP.GPIO;           use RP.GPIO;
with RP2040_I2C_Writer;
with SH1107_Driver;     use SH1107_Driver;
with USB.Device;
with USB.Device.Serial;
with USB;

procedure Hello_Usb is
   use type USB.Device.Init_Result;

   LED         : GPIO_Point := (Pin => 13);
   Btn_A       : constant GPIO_Point := (Pin => 9);
   Btn_B       : constant GPIO_Point := (Pin => 6);
   Btn_C       : constant GPIO_Point := (Pin => 5);

   USB_Stack   : USB.Device.USB_Device_Stack (Max_Classes => 1);
   Serial_Port : aliased USB.Device.Serial.Default_Serial_Class
     (TX_Buffer_Size => 256,
      RX_Buffer_Size => 256);

   Display     : SH1107_Driver.Display;
   I2C_Baudrate : constant Positive := 400_000;
   Panel : RP2040_I2C_Writer.RP2040_Writer (RP.Device.I2CM_1'Access);
   State       : App_UI.UI_State;

   Prev_A, Prev_B, Prev_C : Boolean := False;
   Next_Sample            : Time := Clock + Milliseconds (20);
   OLED_Ready             : Boolean := False;
   USB_Ready              : Boolean := False;
   Init_St                : Write_Status;
   Next_Init              : Time := Clock + Seconds (1);

   procedure Press (Btn : App_UI.Button) is
      St : Write_Status;
   begin
      App_UI.Handle_Button (State, Display, Panel, Btn, St);
      App_UI.Render (State, Display);
      Flush (Display, Panel, St);
   end Press;

   function Baudrate_Tag (Rate : Positive) return String is
   begin
      if Rate >= 1_000_000 and then Rate mod 1_000_000 = 0 then
         declare
            Img : constant String := Positive'Image (Rate / 1_000_000);
         begin
            return Img (Img'First + 1 .. Img'Last) & "MHz";
         end;
      elsif Rate >= 1_000 then
         declare
            Img : constant String := Positive'Image (Rate / 1_000);
         begin
            return Img (Img'First + 1 .. Img'Last) & "kHz";
         end;
      else
         declare
            Img : constant String := Positive'Image (Rate);
         begin
            return Img (Img'First + 1 .. Img'Last) & "Hz";
         end;
      end if;
   end Baudrate_Tag;

   procedure Init_And_Draw is
   begin
      Init (Display, Panel, Init_St);
      if Init_St = Ok then
         State.Flipped := False;
         State.Blanked := False;
         App_UI.Render (State, Display);
         Flush (Display, Panel, Init_St);
         OLED_Ready := (Init_St = Ok);
      end if;
   end Init_And_Draw;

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
      Product         => USB.To_USB_String ("Feather RP2040 Ada"),
      Serial_Number   => USB.To_USB_String ("0001"),
      Max_Packet_Size => 64) = USB.Device.Ok;

   --  Allow the SH1107 power rail to settle before init.
   delay until Clock + Milliseconds (100);
   RP2040_I2C_Writer.Configure_Bus;
   RP2040_I2C_Writer.Set_Baudrate (I2C_Baudrate);
   App_UI.Set_Status_Tag (State, Baudrate_Tag (I2C_Baudrate));
   Init_And_Draw;

   --  Start USB only after slow I2C init, so the host can enumerate
   --  while the main loop polls USB_Stack.Poll continuously.
   if USB_Ready then
      USB_Stack.Start;
   end if;

   loop
      USB_Stack.Poll;

      --  20 ms debounce poll on physical OLED Wing buttons A, B, C
      if Clock >= Next_Sample then
         Next_Sample := Next_Sample + Milliseconds (20);

         declare
            Cur_A : constant Boolean := not Btn_A.Get;
            Cur_B : constant Boolean := not Btn_B.Get;
            Cur_C : constant Boolean := not Btn_C.Get;
         begin
            if Cur_A and then not Prev_A then
               Press (App_UI.Button_A);
            end if;
            if Cur_B and then not Prev_B then
               Press (App_UI.Button_B);
            end if;
            if Cur_C and then not Prev_C then
               Press (App_UI.Button_C);
            end if;
            Prev_A := Cur_A;
            Prev_B := Cur_B;
            Prev_C := Cur_C;
         end;

         --  Retry Init every second if the OLED failed on startup
         if not OLED_Ready and then Clock >= Next_Init then
            Next_Init := Clock + Seconds (1);
            Init_And_Draw;
         end if;
      end if;
   end loop;
end Hello_Usb;
