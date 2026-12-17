with Ada.Text_IO; use Ada.Text_IO;
with Ada.Command_Line;
with SH1107_Codec; use SH1107_Codec;
with SH1107_Driver; use SH1107_Driver;
with Virtual_Panel; use Virtual_Panel;
with Gfx_1bit;
with Pipe_IO;
with Ui_Sim_Selftest;

procedure Ui_Sim is
   W : constant := 128;
   H : constant := 64;

   Display : SH1107_Driver.Display;
   Panel   : Virtual_Panel.Panel;

   procedure Gfx_Set_Pixel (X : Natural; Y : Natural; On : Boolean) is
   begin
      SH1107_Driver.Set_Pixel (Display, X, Y, On);
   end Gfx_Set_Pixel;

   package Gfx is new Gfx_1bit
     (Width => SH1107_Codec.Width,
      Height => SH1107_Codec.Height,
      Set_Pixel => Gfx_Set_Pixel);

   Pattern : Natural range 0 .. 3 := 0;

   procedure Draw_Pattern is
   begin
      Gfx.Clear (False);
      case Pattern is
         when 0 =>
            --  Checkerboard of 8x8 squares (tests page boundaries).
            for I in 0 .. 15 loop
               for J in 0 .. 7 loop
                  if (I + J) mod 2 = 0 then
                     Gfx.Fill_Rect (I * 8, J * 8, 8, 8, On => True);
                  end if;
               end loop;
            end loop;
         when 1 =>
            --  Nested centered squares.
            for K in 0 .. 3 loop
               declare
                  S : constant Integer := 60 - K * 16;
                  X : constant Integer := (W - S) / 2;
                  Y : constant Integer := (H - S) / 2;
               begin
                  Gfx.Fill_Rect (X, Y, S, S, On => K mod 2 = 0);
               end;
            end loop;
         when 2 =>
            --  Corner and edge squares.
            Gfx.Fill_Rect (0, 0, 12, 12, On => True);
            Gfx.Fill_Rect (W - 12, 0, 12, 12, On => True);
            Gfx.Fill_Rect (0, H - 12, 12, 12, On => True);
            Gfx.Fill_Rect (W - 12, H - 12, 12, 12, On => True);
            Gfx.Fill_Rect (W / 2 - 2, 0, 4, 4, On => True);
            Gfx.Fill_Rect (W / 2 - 2, H - 4, 4, 4, On => True);
            Gfx.Fill_Rect (0, H / 2 - 2, 4, 4, On => True);
            Gfx.Fill_Rect (W - 4, H / 2 - 2, 4, 4, On => True);
         when others =>
            --  Diagonal squares plus a 1-pixel frame.
            for N in 0 .. 7 loop
               Gfx.Fill_Rect (N * 16, N * 8, 8, 8, On => True);
            end loop;
            Gfx.Draw_HLine (0, 0, W, On => True);
            Gfx.Draw_HLine (0, H - 1, W, On => True);
            Gfx.Draw_VLine (0, 0, H, On => True);
            Gfx.Draw_VLine (W - 1, 0, H, On => True);
      end case;
   end Draw_Pattern;

   procedure Send_Frame is
      Frame : String (1 .. 1024);
      Idx   : Natural := Frame'First;
   begin
      for OP in Page_Index loop
         for OX in Column_Index loop
            Frame (Idx) :=
              Character'Val (Natural (Displayed_Byte (Panel, OP, OX)));
            Idx := Idx + 1;
         end loop;
      end loop;
      Pipe_IO.Write (Frame);
   end Send_Frame;

   procedure Handle_Command (Ch : Character; Done : out Boolean) is
      St : Write_Status;
   begin
      Done := True;
      case Ch is
         when 'a' =>
            Pattern := (Pattern + 1) mod 4;
            Draw_Pattern;
            Flush (Display, Panel, St);
         when 'b' =>
            Set_Flip (Display, Panel, not Flipped (Display), St);
         when 'c' =>
            if Blank (Display) then
               Set_Blank (Display, Panel, False, St);
               if St = Ok then
                  Flush (Display, Panel, St);
               end if;
            else
               Set_Blank (Display, Panel, True, St);
            end if;
         when 'r' =>
            null;
         when others =>
            Done := False;
      end case;
   end Handle_Command;

   procedure Run_Pipe is
      K    : Integer;
      Ch   : Character;
      Done : Boolean;
   begin
      loop
         K := Pipe_IO.Read_Blocking;
         exit when K < 0;
         Ch := Character'Val (K);
         if Ch in 'A' .. 'C' then
            Ch := Character'Val (Character'Pos (Ch) + 32);
         end if;
         Handle_Command (Ch, Done);
         if Done then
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
      Draw_Pattern;
      Flush (Display, Panel, St);
   end;

   Run_Pipe;
end Ui_Sim;
