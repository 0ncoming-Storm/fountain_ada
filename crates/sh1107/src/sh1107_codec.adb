pragma SPARK_Mode (On);

with Interfaces;
use type Interfaces.Unsigned_8;

package body SH1107_Codec is

   function Page_Address (P : Page_Index) return U8 is
   begin
      return Page_Base + U8 (P);
   end Page_Address;

   function Column_Low (C : Column_Index) return U8 is
   begin
      return U8 (C mod 16);
   end Column_Low;

   function Column_High (C : Column_Index) return U8 is
   begin
      return U8 (16#10# + C / 16);
   end Column_High;

   function Page_Of (X : Pixel_X) return Page_Index is
   begin
      return X / 8;
   end Page_Of;

   function Column_Of (Y : Row_Index) return Column_Index is
   begin
      return Height - 1 - Y;
   end Column_Of;

   function Bit_Of (X : Pixel_X) return Natural is
   begin
      return X mod 8;
   end Bit_Of;

end SH1107_Codec;
