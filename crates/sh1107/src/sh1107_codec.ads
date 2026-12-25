pragma SPARK_Mode (On);

with Interfaces;

package SH1107_Codec is

   --  Pixel geometry and command bytes for the SH1107 128x64 OLED FeatherWing.
   --  Logical coordinates are X in 0 .. 127 and Y in 0 .. 63.
   --  The panel is natively 64x128, so the buffer has 16 pages of 64 columns.

   subtype U8 is Interfaces.Unsigned_8;
   use type U8;
   type Byte_Array is array (Natural range <>) of U8;

   Width  : constant := 128;
   Height : constant := 64;
   --  The FeatherWing SH1107 panel is natively 64x128: landscape X runs
   --  along pages and landscape Y runs along columns.
   Pages  : constant := Width / 8;
   I2C_Address : constant := 16#3C#;

   subtype Page_Index is Natural range 0 .. Pages - 1;
   subtype Column_Index is Natural range 0 .. Height - 1;
   subtype Row_Index is Natural range 0 .. Height - 1;
   subtype Pixel_X is Natural range 0 .. Width - 1;

   type Dirty_Array is array (Page_Index) of Boolean;

   --  Command bytes (SH1107 datasheet).
   Cmd_Display_Off : constant U8 := 16#AE#;
   Cmd_Display_On  : constant U8 := 16#AF#;
   Cmd_Memory_Mode : constant U8 := 16#20#;
   Cmd_DCDC        : constant U8 := 16#AD#;
   Cmd_DCDC_On     : constant U8 := 16#8A#;
   Cmd_Segment_Normal : constant U8 := 16#A0#;
   Cmd_Segment_Remap  : constant U8 := 16#A1#;
   Cmd_Com_Normal     : constant U8 := 16#C0#;
   Cmd_Com_Remap      : constant U8 := 16#C8#;
   Cmd_Set_Contrast   : constant U8 := 16#81#;
   Cmd_Contrast_2F    : constant U8 := 16#00#; -- screen contrast
   Cmd_Start_Line     : constant U8 := 16#DC#;
   Cmd_Display_Offset : constant U8 := 16#D3#;
   Cmd_Offset_60      : constant U8 := 16#60#;
   Cmd_Precharge      : constant U8 := 16#D9#;
   Cmd_Precharge_22   : constant U8 := 16#22#;
   Cmd_Vcom           : constant U8 := 16#DB#;
   Cmd_Vcom_35        : constant U8 := 16#35#;
   Cmd_Multiplex      : constant U8 := 16#A8#;
   Cmd_Multiplex_64   : constant U8 := 16#3F#;
   Cmd_Clock_Divide   : constant U8 := 16#D5#;
   Cmd_Clock_51       : constant U8 := 16#51#;
   Cmd_Display_All_On : constant U8 := 16#A4#;
   Cmd_Normal_Display : constant U8 := 16#A6#;
   Control_Command    : constant U8 := 16#00#;
   Control_Data       : constant U8 := 16#40#;
   Page_Base          : constant U8 := 16#B0#;

   --  Power-on init sequence for the 128x64 SH1107 FeatherWing.
   Init_Length : constant := 23;
   Init_Sequence : constant Byte_Array (1 .. Init_Length) :=
     (Cmd_Display_Off,
      Cmd_Clock_Divide, Cmd_Clock_51,
      Cmd_Memory_Mode,
      Cmd_Set_Contrast, Cmd_Contrast_2F,
      Cmd_DCDC, Cmd_DCDC_On,
      Cmd_Segment_Normal,
      Cmd_Com_Normal,
      Cmd_Start_Line, 16#00#,
      Cmd_Display_Offset, Cmd_Offset_60,
      Cmd_Precharge, Cmd_Precharge_22,
      Cmd_Vcom, Cmd_Vcom_35,
      Cmd_Multiplex, Cmd_Multiplex_64,
      Cmd_Display_All_On,
      Cmd_Normal_Display,
      Cmd_Display_On);

   --  Page address command (0xB0 + page).
   function Page_Address (P : Page_Index) return U8
   with Post => Page_Address'Result = Page_Base + U8 (P);

   --  Low and high nibble of the column address command.
   function Column_Low (C : Column_Index) return U8
   with Post => Column_Low'Result = U8 (C mod 16);

   function Column_High (C : Column_Index) return U8
   with Post => Column_High'Result = U8 (16#10# + C / 16);

   --  Convert logical pixel X to page and bit, and Y to column.
   function Page_Of (X : Pixel_X) return Page_Index
   with Post => Page_Of'Result = X / 8;

   function Column_Of (Y : Row_Index) return Column_Index
   with Post => Column_Of'Result = Height - 1 - Y;

   function Bit_Of (X : Pixel_X) return Natural
   with Post => Bit_Of'Result = X mod 8;

end SH1107_Codec;
