pragma SPARK_Mode (On);

generic
   Width : Positive;
   Height : Positive;
   with procedure Set_Pixel (X : Natural; Y : Natural; On : Boolean)
     with Pre => X < Width and then Y < Height;
package Gfx_1bit is
   subtype X_Coord is Natural range 0 .. Width - 1;
   subtype Y_Coord is Natural range 0 .. Height - 1;

   procedure Clear (On : Boolean := False);

   procedure Put_Pixel (X : Integer; Y : Integer; On : Boolean := True);

   procedure Draw_HLine
   (X : Integer; Y : Integer; Length : Natural; On : Boolean := True);

   procedure Draw_VLine
   (X : Integer; Y : Integer; Length : Natural; On : Boolean := True);

   procedure Fill_Rect
   (X : Integer; Y : Integer; W : Natural; H : Natural; On : Boolean := True);

   procedure Draw_Char
   (X : Integer; Y : Integer; C : Character; Invert : Boolean := False);

   procedure Draw_String
   (X : Integer; Y : Integer; Text : String; Invert : Boolean := False);

end Gfx_1bit;
