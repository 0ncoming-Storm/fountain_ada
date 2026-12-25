with Interfaces; use Interfaces;

package Bootloader_Logic
  with SPARK_Mode => On
is
   Magic_0 : constant Unsigned_32 := 16#B007_10AD#;
   Magic_1 : constant Unsigned_32 := 16#4F52_4D32#;

   function Is_Double_Tap
     (Word_0 : Unsigned_32;
      Word_1 : Unsigned_32) return Boolean
   with Global => null;

   function Is_Valid_App_Header
     (App_SP    : Unsigned_32;
      App_Reset : Unsigned_32) return Boolean
   with Global => null;
end Bootloader_Logic;
