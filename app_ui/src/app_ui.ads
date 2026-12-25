with SH1107_Driver;

--  Shared OLED showcase UI for ui_sim and hello_usb.
--  All screen drawing, state, and button handling live here so both targets
--  run the exact same application code.
package App_UI is

   type Screen_Index is range 0 .. 4;
   type Button is (Button_A, Button_B, Button_C);

   Max_Tag_Length : constant := 8;

   type UI_State is record
      Screen  : Screen_Index := 0;
      Flipped : Boolean := False;
      Blanked : Boolean := False;
      Tag     : String (1 .. Max_Tag_Length) := [others => ' '];
      Tag_Len : Natural range 0 .. Max_Tag_Length := 0;
   end record;

   --  Set the short status tag shown in the top-right corner.
   procedure Set_Status_Tag (State : in out UI_State; Tag : String);

   procedure Handle_Button
     (State   : in out UI_State;
      Display : in out SH1107_Driver.Display;
      Port    : in out SH1107_Driver.I2C_Writer'Class;
      Btn     : Button;
      Status  : out SH1107_Driver.Write_Status);

   procedure Render
     (State   : UI_State;
      Display : in out SH1107_Driver.Display);

end App_UI;
