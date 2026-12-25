with Ada.Real_Time;
with Gfx_1bit;
with RP.GPIO;
with SH1107_Codec;
with System.Address_To_Access_Conversions;

package body Last_Chance_Handler is

   use type SH1107_Driver.Write_Status;
   use type System.Address;

   Max_Scan : constant := 512;
   type Char_Array is array (0 .. Max_Scan - 1) of Character;
   package Char_Conversions is new
     System.Address_To_Access_Conversions (Char_Array);

   Active_Display : Display_Access := null;
   Active_Port    : Port_Access := null;

   procedure Set_Display
     (Display : Display_Access;
      Port    : Port_Access)
   is
   begin
      Active_Display := Display;
      Active_Port := Port;
   end Set_Display;

   procedure Set_Pixel
     (X  : Natural;
      Y  : Natural;
      On : Boolean)
   is
   begin
      if Active_Display /= null then
         SH1107_Driver.Set_Pixel (Active_Display.all, X, Y, On);
      end if;
   end Set_Pixel;

   package Gfx is new Gfx_1bit
     (Width     => SH1107_Codec.Width,
      Height    => SH1107_Codec.Height,
      Set_Pixel => Set_Pixel);

   function File_Name
     (Source_Location : System.Address) return String
   is
      Max_Chars : constant Natural := SH1107_Codec.Width / 6;
      Len       : Natural := 0;
      Slash     : Natural := 0;
      Idx       : Natural := 0;
      Name      : String (1 .. Max_Chars) := [others => ' '];
      N         : Natural := 0;
   begin
      if Source_Location = System.Null_Address then
         return Name;
      end if;

      declare
         Chars : constant Char_Conversions.Object_Pointer :=
           Char_Conversions.To_Pointer (Source_Location);
      begin
         --  Find the null terminator, up to a bounded length.
         while Len < Max_Scan loop
            exit when Chars (Len) = ASCII.NUL;
            Len := Len + 1;
         end loop;

         --  Find the last path separator to keep only the base name.
         while Idx < Len loop
            if Chars (Idx) = '/' or else Chars (Idx) = '\' then
               Slash := Idx + 1;
            end if;
            Idx := Idx + 1;
         end loop;

         --  Copy the base name, limited to the screen width.
         Idx := Slash;
         while Idx < Len and then N < Max_Chars loop
            N := N + 1;
            Name (N) := Chars (Idx);
            Idx := Idx + 1;
         end loop;
      end;

      return Name (1 .. N);
   end File_Name;

   procedure Last_Chance_Handler
     (Source_Location : System.Address;
      Line            : Integer)
   is
      use Ada.Real_Time;
      LED : RP.GPIO.GPIO_Point := (Pin => 13);
      St  : SH1107_Driver.Write_Status := SH1107_Driver.Ok;
      Name : constant String := File_Name (Source_Location);
      Line_Text : constant String := "LINE:" & Line'Image;
   begin
      LED.Configure (RP.GPIO.Output);

      if Active_Display /= null and then Active_Port /= null then
         declare
            Was_Flipped : constant Boolean :=
              SH1107_Driver.Flipped (Active_Display.all);
         begin
            if Was_Flipped then
               SH1107_Driver.Set_Flip
                 (Active_Display.all, Active_Port.all, False, St);
            end if;
            Gfx.Clear (On => False);
            Gfx.Draw_String (0, 0, Name, Invert => False);
            Gfx.Draw_String (0, 14, Line_Text, Invert => False);
            SH1107_Driver.Flush
              (Active_Display.all, Active_Port.all, St);
         end;
      end if;

      loop
         LED.Toggle;
         delay until Clock + Milliseconds (100);
      end loop;
   end Last_Chance_Handler;

end Last_Chance_Handler;
