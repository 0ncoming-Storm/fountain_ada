pragma SPARK_Mode (On);

package Gfx_Proof with SPARK_Mode is

   procedure Set_Pixel_128
     (X : Natural; Y : Natural; On : Boolean)
   with Pre => X < 128 and then Y < 64;

end Gfx_Proof;
