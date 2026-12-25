with Gfx_1bit;
with SH1107_Codec;

package body App_UI is

   use type SH1107_Driver.Write_Status;

   --  Set_Flip only mirrors the shadow buffer and does not use its port.
   type Null_Writer is new SH1107_Driver.I2C_Writer with null record;

   overriding procedure Write
     (Port   : in out Null_Writer;
      Data   : SH1107_Codec.Byte_Array;
      Status : out SH1107_Driver.Write_Status)
   is
      pragma Unreferenced (Port, Data);
   begin
      Status := SH1107_Driver.Ok;
   end Write;

   procedure Set_Status_Tag (State : in out UI_State; Tag : String) is
      Len : constant Natural :=
        Natural'Min (Tag'Length, Max_Tag_Length);
   begin
      State.Tag := [others => ' '];
      if Len > 0 then
         State.Tag (1 .. Len) := Tag (Tag'First .. Tag'First + Len - 1);
      end if;
      State.Tag_Len := Len;
   end Set_Status_Tag;

   procedure Handle_Button
     (State   : in out UI_State;
      Display : in out SH1107_Driver.Display;
      Port    : in out SH1107_Driver.I2C_Writer'Class;
      Btn     : Button;
      Status  : out SH1107_Driver.Write_Status)
   is
   begin
      Status := SH1107_Driver.Ok;
      case Btn is
         when Button_A =>
            if State.Screen = Screen_Index'Last then
               State.Screen := Screen_Index'First;
            else
               State.Screen := State.Screen + 1;
            end if;
         when Button_B =>
            declare
               Target : constant Boolean := not State.Flipped;
            begin
               SH1107_Driver.Set_Flip (Display, Port, Target, Status);
               if Status = SH1107_Driver.Ok then
                  State.Flipped := Target;
               end if;
            end;
         when Button_C =>
            declare
               Target : constant Boolean := not State.Blanked;
            begin
               SH1107_Driver.Set_Blank (Display, Port, Target, Status);
               if Status = SH1107_Driver.Ok then
                  State.Blanked := Target;
               end if;
            end;
      end case;
   end Handle_Button;

   procedure Render
     (State   : UI_State;
      Display : in out SH1107_Driver.Display)
   is
      W     : constant Natural := SH1107_Codec.Width;
      H     : constant Natural := SH1107_Codec.Height;
      Dummy : Null_Writer;
      St    : SH1107_Driver.Write_Status;

      procedure Set_Pixel (X : Natural; Y : Natural; On : Boolean) is
      begin
         SH1107_Driver.Set_Pixel (Display, X, Y, On);
      end Set_Pixel;

      package Gfx is new Gfx_1bit
        (Width     => SH1107_Codec.Width,
         Height    => SH1107_Codec.Height,
         Set_Pixel => Set_Pixel);

      procedure Draw_Lines is
      begin
         --  Exact 1-pixel perimeter border.
         Gfx.Draw_HLine (0, 0, W, On => True);
         Gfx.Draw_HLine (0, H - 1, W, On => True);
         Gfx.Draw_VLine (0, 0, H, On => True);
         Gfx.Draw_VLine (W - 1, 0, H, On => True);

         --  Concentric hairline frames.
         for I in 1 .. 2 loop
            declare
               Inset : constant Natural := I * 4;
            begin
               Gfx.Draw_HLine (Inset, Inset, W - 2 * Inset, On => True);
               Gfx.Draw_HLine
                 (Inset, H - 1 - Inset, W - 2 * Inset, On => True);
               Gfx.Draw_VLine (Inset, Inset, H - 2 * Inset, On => True);
               Gfx.Draw_VLine
                 (W - 1 - Inset, Inset, H - 2 * Inset, On => True);
            end;
         end loop;

         --  Crosshair centerlines with a cleared center pixel.
         Gfx.Draw_HLine (8, H / 2, W - 16, On => True);
         Gfx.Draw_VLine (W / 2, 8, H - 16, On => True);
         Gfx.Put_Pixel (W / 2, H / 2, On => False);

         --  Ruler ticks along the top and bottom edges.
         for X in 4 .. W - 5 loop
            if X mod 8 = 0 then
               Gfx.Draw_VLine (X, 1, 3, On => True);
               Gfx.Draw_VLine (X, H - 4, 3, On => True);
            elsif X mod 4 = 0 then
               Gfx.Put_Pixel (X, 2, On => True);
               Gfx.Put_Pixel (X, H - 3, On => True);
            end if;
         end loop;

         --  Ruler ticks along the left and right edges.
         for Y in 4 .. H - 5 loop
            if Y mod 8 = 0 then
               Gfx.Draw_HLine (1, Y, 3, On => True);
               Gfx.Draw_HLine (W - 4, Y, 3, On => True);
            elsif Y mod 4 = 0 then
               Gfx.Put_Pixel (2, Y, On => True);
               Gfx.Put_Pixel (W - 3, Y, On => True);
            end if;
         end loop;
      end Draw_Lines;

      procedure Draw_Rects is
      begin
         --  Nested alternating fills with non-byte-aligned edges.
         for I in 0 .. 4 loop
            declare
               X  : constant Integer := 2 + I * 9;
               Y  : constant Integer := 2 + I * 4;
               RW : constant Natural := 124 - I * 18;
               RH : constant Natural := 60 - I * 8;
            begin
               Gfx.Fill_Rect (X, Y, RW, RH, On => (I mod 2 = 0));
            end;
         end loop;

         --  1-pixel checkerboard in a cleared window.
         Gfx.Fill_Rect (92, 44, 32, 16, On => False);
         for Y in 0 .. 15 loop
            for X in 0 .. 31 loop
               Gfx.Put_Pixel
                 (92 + X, 44 + Y, On => ((X + Y) mod 2 = 0));
            end loop;
         end loop;

         --  Single-pixel corner dots.
         Gfx.Put_Pixel (0, 0, On => True);
         Gfx.Put_Pixel (W - 1, 0, On => True);
         Gfx.Put_Pixel (0, H - 1, On => True);
         Gfx.Put_Pixel (W - 1, H - 1, On => True);
      end Draw_Rects;

      procedure Draw_Text is
      begin
         --  Full printable ASCII set (32 .. 126), clear of the tag.
         Gfx.Draw_String (0, 8, " !""#$%&'()*+", Invert => False);
         Gfx.Draw_String
           (0, 16, ",-./0123456789:;<=>?", Invert => False);
         Gfx.Draw_String
           (0, 24, "@ABCDEFGHIJKLMNOPQRS", Invert => False);
         Gfx.Draw_String
           (0, 32, "TUVWXYZ[\]^_`abcdefg", Invert => False);
         Gfx.Draw_String
           (0, 40, "hijklmnopqrstuvwxyz{", Invert => False);
         Gfx.Draw_String (0, 48, "|}~", Invert => False);
         Gfx.Draw_String (24, 48, "AaZz 09", Invert => False);

         --  Inverted highlight bar with a selector glyph.
         Gfx.Draw_String (0, 56, "SELECT ITEM", Invert => True);
         Gfx.Draw_Char (66, 56, '>', Invert => True);
      end Draw_Text;

      procedure Draw_Clip is
      begin
         --  Reference border shows where clipped drawing must stop.
         Gfx.Draw_HLine (0, 0, W, On => True);
         Gfx.Draw_HLine (0, H - 1, W, On => True);
         Gfx.Draw_VLine (0, 0, H, On => True);
         Gfx.Draw_VLine (W - 1, 0, H, On => True);

         --  Rectangles partly outside the top-left and bottom-right.
         Gfx.Fill_Rect (-10, -4, 30, 20, On => True);
         Gfx.Draw_HLine (-10, 4, 40, On => False);
         Gfx.Fill_Rect (115, 58, 24, 16, On => True);

         --  Lines crossing the edges in both directions.
         Gfx.Draw_HLine (-10, 14, 40, On => True);
         Gfx.Draw_VLine (14, -4, 30, On => True);
         Gfx.Draw_HLine (100, 32, 60, On => True);
         Gfx.Draw_VLine (110, 40, 50, On => True);
         Gfx.Draw_HLine (-10, 44, 200, On => True);
         Gfx.Draw_VLine (50, -4, 100, On => True);

         --  Strings partly outside the left, top, right, and bottom.
         Gfx.Draw_String (-10, 24, "LEFT CLIP", Invert => False);
         Gfx.Draw_String (40, -4, "TOP CLIP", Invert => False);
         Gfx.Draw_String (104, 20, "RIGHT CLIP", Invert => False);
         Gfx.Draw_String (115, 58, "BOTTOM", Invert => False);
         Gfx.Draw_Char (-2, 56, 'X', Invert => False);
      end Draw_Clip;

      procedure Draw_Telemetry is
      begin
         --  Outer border and inverted header bar.
         Gfx.Draw_HLine (0, 0, W, On => True);
         Gfx.Draw_HLine (0, H - 1, W, On => True);
         Gfx.Draw_VLine (0, 0, H, On => True);
         Gfx.Draw_VLine (W - 1, 0, H, On => True);
         Gfx.Fill_Rect (1, 1, W - 2, 9, On => True);
         Gfx.Draw_String (2, 2, "TELEMETRY", Invert => True);

         --  Frequency readout.
         Gfx.Draw_String (37, 12, "915.0 MHz", Invert => False);

         --  RSSI bar graph.
         Gfx.Draw_String (2, 22, "RSSI", Invert => False);
         Gfx.Draw_HLine (30, 43, 96, On => True);
         for I in 0 .. 7 loop
            declare
               Bar_H : constant Natural := 4 + (I * 3) mod 16;
               Bar_X : constant Integer := 32 + I * 11;
            begin
               Gfx.Fill_Rect (Bar_X, 43 - Bar_H, 8, Bar_H, On => True);
            end;
         end loop;

         --  Packet status lines.
         Gfx.Draw_String (2, 47, "RX: OK  RSSI:-68dBm", Invert => False);
         Gfx.Draw_String (2, 55, "PKT: 042  TX: 12", Invert => False);
      end Draw_Telemetry;

   begin
      --  Redraw from an unflipped shadow image, then apply the saved flip.
      if SH1107_Driver.Flipped (Display) then
         SH1107_Driver.Set_Flip (Display, Dummy, False, St);
      end if;

      Gfx.Clear (On => False);

      case State.Screen is
         when 0 =>
            Draw_Lines;
         when 1 =>
            Draw_Rects;
         when 2 =>
            Draw_Text;
         when 3 =>
            Draw_Clip;
         when 4 =>
            Draw_Telemetry;
      end case;

      if State.Tag_Len > 0 then
         declare
            Tag_X : constant Integer := W - 6 * State.Tag_Len - 3;
         begin
            Gfx.Draw_String
              (Tag_X, 1, State.Tag (1 .. State.Tag_Len), Invert => True);
         end;
      end if;

      if State.Flipped then
         SH1107_Driver.Set_Flip (Display, Dummy, True, St);
      end if;
   end Render;

end App_UI;
