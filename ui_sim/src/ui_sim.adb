with Ada.Text_IO; use Ada.Text_IO;
with Ada.Command_Line;
with App_UI;
with SH1107_Driver; use SH1107_Driver;
with Virtual_Panel; use Virtual_Panel;
with Pipe_IO;
with Ui_Sim_Selftest;

procedure Ui_Sim is
   Display : SH1107_Driver.Display;
   Panel   : Virtual_Panel.Panel;
   State   : App_UI.UI_State;

   procedure Send_Frame is
      Frame : String (1 .. 1024);
      Idx   : Natural := Frame'First;
   begin
      for OP in Frame_Page_Index loop
         for OX in Frame_Column_Index loop
            Frame (Idx) :=
              Character'Val (Natural (Displayed_Byte (Panel, OP, OX)));
            Idx := Idx + 1;
         end loop;
      end loop;
      Pipe_IO.Write (Frame);
   end Send_Frame;

   procedure Run_Pipe is
      K    : Integer;
      Ch   : Character;
      Btn  : App_UI.Button := App_UI.Button_A;
      St   : Write_Status;
      Done : Boolean;
      Act  : Boolean;
   begin
      loop
         K := Pipe_IO.Read_Blocking;
         exit when K < 0;
         Ch := Character'Val (K);
         if Ch in 'A' .. 'C' then
            Ch := Character'Val (Character'Pos (Ch) + 32);
         end if;

         Done := True;
         Act  := True;
         case Ch is
            when 'a' =>
               Btn := App_UI.Button_A;
            when 'b' =>
               Btn := App_UI.Button_B;
            when 'c' =>
               Btn := App_UI.Button_C;
            when 'r' =>
               Act := False;
            when others =>
               Done := False;
               Act  := False;
         end case;

         if Done then
            if Act then
               App_UI.Handle_Button (State, Display, Panel, Btn, St);
               App_UI.Render (State, Display);
               Flush (Display, Panel, St);
            end if;
            Send_Frame;
         end if;
      end loop;
   end Run_Pipe;

begin
   if Ada.Command_Line.Argument_Count >= 1
     and then Ada.Command_Line.Argument (1) = "--selftest"
   then
      Ui_Sim_Selftest.Run;
      return;
   end if;

   declare
      St : Write_Status;
   begin
      Init (Display, Panel, St);
      if St /= Ok then
         Put_Line ("ui_sim: display init failed");
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      end if;
      App_UI.Set_Status_Tag (State, "SIM");
      App_UI.Render (State, Display);
      Flush (Display, Panel, St);
   end;

   Run_Pipe;
end Ui_Sim;
