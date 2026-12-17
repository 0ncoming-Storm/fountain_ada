pragma SPARK_Mode (On);

with Interfaces;

package body Gfx_1bit is

   use type Interfaces.Unsigned_8;
   use type Interfaces.Integer_64;

   type Column_Array is array (0 .. 4) of Interfaces.Unsigned_8;
   type Font_Array is array (Character'(' ') .. '~') of Column_Array;

   type Mask_Array is array (0 .. 7) of Interfaces.Unsigned_8;

   Masks : constant Mask_Array :=
     (16#01#, 16#02#, 16#04#, 16#08#,
      16#10#, 16#20#, 16#40#, 16#80#);

   --  Each glyph is five columns; bit 0 is the top row, bit 6 the bottom.
   Font : constant Font_Array :=
     (' ' => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#),
      '!' => (16#00#, 16#00#, 16#5F#, 16#00#, 16#00#),
      '"' => (16#00#, 16#07#, 16#00#, 16#07#, 16#00#),
      '#' => (16#14#, 16#7F#, 16#14#, 16#7F#, 16#14#),
      '$' => (16#24#, 16#2A#, 16#7F#, 16#2A#, 16#12#),
      '%' => (16#23#, 16#13#, 16#08#, 16#64#, 16#62#),
      '&' => (16#36#, 16#49#, 16#55#, 16#22#, 16#50#),
      ''' => (16#00#, 16#05#, 16#03#, 16#00#, 16#00#),
      '(' => (16#00#, 16#1C#, 16#22#, 16#41#, 16#00#),
      ')' => (16#00#, 16#41#, 16#22#, 16#1C#, 16#00#),
      '*' => (16#14#, 16#08#, 16#3E#, 16#08#, 16#14#),
      '+' => (16#08#, 16#08#, 16#3E#, 16#08#, 16#08#),
      ',' => (16#00#, 16#50#, 16#30#, 16#00#, 16#00#),
      '-' => (16#08#, 16#08#, 16#08#, 16#08#, 16#08#),
      '.' => (16#00#, 16#60#, 16#60#, 16#00#, 16#00#),
      '/' => (16#20#, 16#10#, 16#08#, 16#04#, 16#02#),
      '0' => (16#3E#, 16#51#, 16#49#, 16#45#, 16#3E#),
      '1' => (16#00#, 16#42#, 16#7F#, 16#40#, 16#00#),
      '2' => (16#42#, 16#61#, 16#51#, 16#49#, 16#46#),
      '3' => (16#21#, 16#41#, 16#45#, 16#4B#, 16#31#),
      '4' => (16#18#, 16#14#, 16#12#, 16#7F#, 16#10#),
      '5' => (16#27#, 16#45#, 16#45#, 16#45#, 16#39#),
      '6' => (16#3C#, 16#4A#, 16#49#, 16#49#, 16#30#),
      '7' => (16#01#, 16#71#, 16#09#, 16#05#, 16#03#),
      '8' => (16#36#, 16#49#, 16#49#, 16#49#, 16#36#),
      '9' => (16#06#, 16#49#, 16#49#, 16#29#, 16#1E#),
      ':' => (16#00#, 16#36#, 16#36#, 16#00#, 16#00#),
      ';' => (16#00#, 16#56#, 16#36#, 16#00#, 16#00#),
      '<' => (16#00#, 16#08#, 16#14#, 16#22#, 16#41#),
      '=' => (16#14#, 16#14#, 16#14#, 16#14#, 16#14#),
      '>' => (16#41#, 16#22#, 16#14#, 16#08#, 16#00#),
      '?' => (16#02#, 16#01#, 16#51#, 16#09#, 16#06#),
      '@' => (16#32#, 16#49#, 16#79#, 16#41#, 16#3E#),
      'A' => (16#7E#, 16#11#, 16#11#, 16#11#, 16#7E#),
      'B' => (16#7F#, 16#49#, 16#49#, 16#49#, 16#36#),
      'C' => (16#3E#, 16#41#, 16#41#, 16#41#, 16#22#),
      'D' => (16#7F#, 16#41#, 16#41#, 16#22#, 16#1C#),
      'E' => (16#7F#, 16#49#, 16#49#, 16#49#, 16#41#),
      'F' => (16#7F#, 16#09#, 16#09#, 16#01#, 16#01#),
      'G' => (16#3E#, 16#41#, 16#41#, 16#51#, 16#32#),
      'H' => (16#7F#, 16#08#, 16#08#, 16#08#, 16#7F#),
      'I' => (16#00#, 16#41#, 16#7F#, 16#41#, 16#00#),
      'J' => (16#20#, 16#40#, 16#41#, 16#3F#, 16#01#),
      'K' => (16#7F#, 16#08#, 16#14#, 16#22#, 16#41#),
      'L' => (16#7F#, 16#40#, 16#40#, 16#40#, 16#40#),
      'M' => (16#7F#, 16#02#, 16#04#, 16#02#, 16#7F#),
      'N' => (16#7F#, 16#04#, 16#08#, 16#10#, 16#7F#),
      'O' => (16#3E#, 16#41#, 16#41#, 16#41#, 16#3E#),
      'P' => (16#7F#, 16#09#, 16#09#, 16#09#, 16#06#),
      'Q' => (16#3E#, 16#41#, 16#51#, 16#21#, 16#5E#),
      'R' => (16#7F#, 16#09#, 16#19#, 16#29#, 16#46#),
      'S' => (16#46#, 16#49#, 16#49#, 16#49#, 16#31#),
      'T' => (16#01#, 16#01#, 16#7F#, 16#01#, 16#01#),
      'U' => (16#3F#, 16#40#, 16#40#, 16#40#, 16#3F#),
      'V' => (16#1F#, 16#20#, 16#40#, 16#20#, 16#1F#),
      'W' => (16#7F#, 16#20#, 16#18#, 16#20#, 16#7F#),
      'X' => (16#63#, 16#14#, 16#08#, 16#14#, 16#63#),
      'Y' => (16#03#, 16#04#, 16#78#, 16#04#, 16#03#),
      'Z' => (16#61#, 16#51#, 16#49#, 16#45#, 16#43#),
      '[' => (16#00#, 16#00#, 16#7F#, 16#41#, 16#41#),
      '\' => (16#02#, 16#04#, 16#08#, 16#10#, 16#20#),
      ']' => (16#41#, 16#41#, 16#7F#, 16#00#, 16#00#),
      '^' => (16#04#, 16#02#, 16#01#, 16#02#, 16#04#),
      '_' => (16#40#, 16#40#, 16#40#, 16#40#, 16#40#),
      '`' => (16#00#, 16#01#, 16#02#, 16#04#, 16#00#),
      'a' => (16#20#, 16#54#, 16#54#, 16#54#, 16#78#),
      'b' => (16#7F#, 16#48#, 16#44#, 16#44#, 16#38#),
      'c' => (16#38#, 16#44#, 16#44#, 16#44#, 16#20#),
      'd' => (16#38#, 16#44#, 16#44#, 16#48#, 16#7F#),
      'e' => (16#38#, 16#54#, 16#54#, 16#54#, 16#18#),
      'f' => (16#08#, 16#7E#, 16#09#, 16#01#, 16#02#),
      'g' => (16#08#, 16#14#, 16#54#, 16#54#, 16#3C#),
      'h' => (16#7F#, 16#08#, 16#04#, 16#04#, 16#78#),
      'i' => (16#00#, 16#44#, 16#7D#, 16#40#, 16#00#),
      'j' => (16#20#, 16#40#, 16#44#, 16#3D#, 16#00#),
      'k' => (16#00#, 16#7F#, 16#10#, 16#28#, 16#44#),
      'l' => (16#00#, 16#41#, 16#7F#, 16#40#, 16#00#),
      'm' => (16#7C#, 16#04#, 16#18#, 16#04#, 16#78#),
      'n' => (16#7C#, 16#08#, 16#04#, 16#04#, 16#78#),
      'o' => (16#38#, 16#44#, 16#44#, 16#44#, 16#38#),
      'p' => (16#7C#, 16#14#, 16#14#, 16#14#, 16#08#),
      'q' => (16#08#, 16#14#, 16#14#, 16#18#, 16#7C#),
      'r' => (16#7C#, 16#08#, 16#04#, 16#04#, 16#08#),
      's' => (16#48#, 16#54#, 16#54#, 16#54#, 16#20#),
      't' => (16#04#, 16#3F#, 16#44#, 16#40#, 16#20#),
      'u' => (16#3C#, 16#40#, 16#40#, 16#20#, 16#7C#),
      'v' => (16#1C#, 16#20#, 16#40#, 16#20#, 16#1C#),
      'w' => (16#3C#, 16#40#, 16#30#, 16#40#, 16#3C#),
      'x' => (16#44#, 16#28#, 16#10#, 16#28#, 16#44#),
      'y' => (16#0C#, 16#50#, 16#50#, 16#50#, 16#3C#),
      'z' => (16#44#, 16#64#, 16#54#, 16#4C#, 16#44#),
      '{' => (16#00#, 16#08#, 16#36#, 16#41#, 16#00#),
      '|' => (16#00#, 16#00#, 16#7F#, 16#00#, 16#00#),
      '}' => (16#00#, 16#41#, 16#36#, 16#08#, 16#00#),
      '~' => (16#08#, 16#08#, 16#2A#, 16#1C#, 16#08#));

   procedure Clear (On : Boolean := False) is
   begin
      for Y in Y_Coord loop
         for X in X_Coord loop
            pragma Assert (X < Width and then Y < Height);
            Set_Pixel (X, Y, On);
         end loop;
      end loop;
   end Clear;

   procedure Put_Pixel (X : Integer; Y : Integer; On : Boolean := True) is
   begin
      if X in 0 .. Width - 1 and then Y in 0 .. Height - 1 then
         pragma Assert
           (Natural (X) < Width and then Natural (Y) < Height);
         Set_Pixel (Natural (X), Natural (Y), On);
      end if;
   end Put_Pixel;

   procedure Draw_HLine
     (X : Integer; Y : Integer; Length : Natural; On : Boolean := True)
   is
      X1 : Interfaces.Integer_64;
      X2 : Interfaces.Integer_64;
      XA : Integer;
      XB : Integer;
   begin
      if Length = 0 or else Y not in 0 .. Height - 1 then
         return;
      end if;
      X1 := Interfaces.Integer_64 (X);
      X2 := X1 + Interfaces.Integer_64 (Length) - 1;
      if X2 < 0 or else X1 > Interfaces.Integer_64 (Width - 1) then
         return;
      end if;
      if X1 < 0 then
         X1 := 0;
      end if;
      if X2 > Interfaces.Integer_64 (Width - 1) then
         X2 := Interfaces.Integer_64 (Width - 1);
      end if;
      pragma Assert
        (X1 >= 0 and then X2 <= Interfaces.Integer_64 (Width - 1));
      XA := Integer (X1);
      XB := Integer (X2);
      for I in XA .. XB loop
         Put_Pixel (I, Y, On);
      end loop;
   end Draw_HLine;

   procedure Draw_VLine
     (X : Integer; Y : Integer; Length : Natural; On : Boolean := True)
   is
      Y1 : Interfaces.Integer_64;
      Y2 : Interfaces.Integer_64;
      YA : Integer;
      YB : Integer;
   begin
      if Length = 0 or else X not in 0 .. Width - 1 then
         return;
      end if;
      Y1 := Interfaces.Integer_64 (Y);
      Y2 := Y1 + Interfaces.Integer_64 (Length) - 1;
      if Y2 < 0 or else Y1 > Interfaces.Integer_64 (Height - 1) then
         return;
      end if;
      if Y1 < 0 then
         Y1 := 0;
      end if;
      if Y2 > Interfaces.Integer_64 (Height - 1) then
         Y2 := Interfaces.Integer_64 (Height - 1);
      end if;
      pragma Assert
        (Y1 >= 0 and then Y2 <= Interfaces.Integer_64 (Height - 1));
      YA := Integer (Y1);
      YB := Integer (Y2);
      for I in YA .. YB loop
         Put_Pixel (X, I, On);
      end loop;
   end Draw_VLine;

   procedure Fill_Rect
     (X : Integer; Y : Integer; W : Natural; H : Natural;
      On : Boolean := True)
   is
      Y1 : Interfaces.Integer_64;
      Y2 : Interfaces.Integer_64;
      YA : Integer;
      YB : Integer;
   begin
      if W = 0 or else H = 0
        or else X >= Width or else X <= -Integer (W)
      then
         return;
      end if;
      Y1 := Interfaces.Integer_64 (Y);
      Y2 := Y1 + Interfaces.Integer_64 (H) - 1;
      if Y2 < 0 or else Y1 > Interfaces.Integer_64 (Height - 1) then
         return;
      end if;
      if Y1 < 0 then
         Y1 := 0;
      end if;
      if Y2 > Interfaces.Integer_64 (Height - 1) then
         Y2 := Interfaces.Integer_64 (Height - 1);
      end if;
      pragma Assert
        (Y1 >= 0 and then Y2 <= Interfaces.Integer_64 (Height - 1));
      YA := Integer (Y1);
      YB := Integer (Y2);
      for Row in YA .. YB loop
         Draw_HLine (X, Row, W, On);
      end loop;
   end Fill_Rect;

   procedure Draw_Char
     (X : Integer; Y : Integer; C : Character; Invert : Boolean := False)
   is
      Bits   : Interfaces.Unsigned_8;
      Bit_On : Boolean;
      PX     : Interfaces.Integer_64;
      PY     : Interfaces.Integer_64;
   begin
      for Col in 0 .. 5 loop
         for Row in 0 .. 7 loop
            if Col = 5 or else Row = 7 then
               Bit_On := False;
            elsif C in ' ' .. '~' then
               Bits := Font (C) (Col);
               Bit_On := (Bits and Masks (Row)) /= 0;
            else
               Bit_On := False;
            end if;
            PX := Interfaces.Integer_64 (X) + Interfaces.Integer_64 (Col);
            PY := Interfaces.Integer_64 (Y) + Interfaces.Integer_64 (Row);
            if PX >= 0 and then PX < Interfaces.Integer_64 (Width)
              and then PY >= 0 and then PY < Interfaces.Integer_64 (Height)
            then
               Put_Pixel (Integer (PX), Integer (PY),
                          On => Bit_On xor Invert);
            end if;
         end loop;
      end loop;
   end Draw_Char;

   procedure Draw_String
     (X : Integer; Y : Integer; Text : String; Invert : Boolean := False)
   is
      Pos_X : Interfaces.Integer_64;
      Step  : Interfaces.Integer_64;
   begin
      for I in Text'Range loop
         declare
            Diff : constant Interfaces.Integer_64 :=
              Interfaces.Integer_64 (I)
              - Interfaces.Integer_64 (Text'First);
         begin
            pragma Assert
              (Diff >= 0 and then Diff <= 16#FFFF_FFFF#);
            Step := Diff * 6;
            pragma Assert (Step <= 25_769_803_770);
            Pos_X := Interfaces.Integer_64 (X) + Step;
            exit when Pos_X >= Interfaces.Integer_64 (Width);
            if Pos_X >= 0
              and then Pos_X <= Interfaces.Integer_64 (Integer'Last)
            then
               Draw_Char (Integer (Pos_X), Y, Text (I), Invert);
            end if;
         end;
      end loop;
   end Draw_String;

end Gfx_1bit;
