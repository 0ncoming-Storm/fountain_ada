with Ada.Text_IO; use Ada.Text_IO;
with Gfx_1bit;

procedure Ui_Sim is
   W : constant := 128;
   H : constant := 64;

   Screen : array (0 .. W - 1, 0 .. H - 1) of Boolean :=
     (others => (others => False));

   procedure Sim_Set_Pixel (X : Natural; Y : Natural; On : Boolean) is
   begin
      if X < W and then Y < H then
         Screen (X, Y) := On;
      end if;
   end Sim_Set_Pixel;

   package Gfx is new Gfx_1bit
     (Width => W, Height => H, Set_Pixel => Sim_Set_Pixel);

   procedure Render_To_Terminal is
   begin
      Put_Line ("+" & (1 .. W * 2 => '-') & "+");
      for Y in 0 .. H - 1 loop
         Put ('|');
         for X in 0 .. W - 1 loop
            if Screen (X, Y) then
               Put ("##");
            else
               Put ("  ");
            end if;
         end loop;
         Put_Line ("|");
      end loop;
      Put_Line ("+" & (1 .. W * 2 => '-') & "+");
   end Render_To_Terminal;

begin
   Gfx.Clear (False);
   Gfx.Draw_String (0, 0, "14:35  W:12km/h  [OK]");
   Gfx.Draw_HLine  (0, 10, 128);
   Gfx.Fill_Rect   (0, 24, 128, 11, On => True);
   Gfx.Draw_String (4, 26, "!! FOUNTAIN 1 EMPTY !!", Invert => True);
   Gfx.Draw_String (0, 56, "[NEXT]   [ACK]   [WAKE]");
   Render_To_Terminal;
end Ui_Sim;
