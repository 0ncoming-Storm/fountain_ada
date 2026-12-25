package body Bootloader_Logic
  with SPARK_Mode => On
is
   function Is_Double_Tap
     (Word_0 : Unsigned_32;
      Word_1 : Unsigned_32) return Boolean
   is (Word_0 = Magic_0 and then Word_1 = Magic_1);

   function Is_Valid_App_Header
     (App_SP    : Unsigned_32;
      App_Reset : Unsigned_32) return Boolean
   is
   begin
      return (App_SP and 3) = 0
        and then App_SP in 16#2000_0100# .. 16#2004_2000#
        and then (App_Reset and 1) = 1
        and then App_Reset in 16#1000_10C1# .. 16#107F_FFFF#;
   end Is_Valid_App_Header;
end Bootloader_Logic;
