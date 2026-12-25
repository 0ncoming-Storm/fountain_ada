pragma SPARK_Mode (On);

with Gfx_1bit;

package body Gfx_Proof is

   procedure Set_Pixel_128
     (X : Natural; Y : Natural; On : Boolean)
   is
   begin
      null;
   end Set_Pixel_128;

   package Big is new Gfx_1bit
     (Width => 128, Height => 64, Set_Pixel => Set_Pixel_128);

end Gfx_Proof;
