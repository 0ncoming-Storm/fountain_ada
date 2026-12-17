pragma SPARK_Mode (On);

with Interfaces;
use type Interfaces.Unsigned_8;

package body SH1107_Codec is

   function Page_Address (P : Page_Index) return U8 is
   begin
      return Page_Base + U8 (P);
   end Page_Address;

   function Column_Low (X : Column_Index) return U8 is
   begin
      return U8 (X mod 16);
   end Column_Low;

   function Column_High (X : Column_Index) return U8 is
   begin
      return U8 (16#10# + X / 16);
   end Column_High;

   function Flip_X (X : Column_Index) return Column_Index is
   begin
      return Width - 1 - X;
   end Flip_X;

   function Page_Of (Y : Row_Index) return Page_Index is
   begin
      return Y / 8;
   end Page_Of;

   function Bit_Of (Y : Row_Index) return Natural is
   begin
      return Y mod 8;
   end Bit_Of;

end SH1107_Codec;
