pragma SPARK_Mode (On);

with Interfaces;

package SH1107_Codec is

   subtype U8 is Interfaces.Unsigned_8;
   use type U8;
   type Byte_Array is array (Natural range <>) of U8;

   Width  : constant := 128;
   Height : constant := 64;
   Pages  : constant := Height / 8;
   I2C_Address : constant := 16#3C#;

   subtype Page_Index is Natural range 0 .. Pages - 1;
   subtype Column_Index is Natural range 0 .. Width - 1;
   subtype Row_Index is Natural range 0 .. Height - 1;

   type Dirty_Array is array (Page_Index) of Boolean;

   --  Command bytes (SH1107 datasheet).
   Cmd_Display_Off : constant U8 := 16#AE#;
   Cmd_Display_On  : constant U8 := 16#AF#;
   Cmd_Charge_Pump : constant U8 := 16#8D#;
   Cmd_Pump_On     : constant U8 := 16#14#;
   Cmd_Pump_Off    : constant U8 := 16#10#;
   Cmd_Segment_Normal : constant U8 := 16#A0#;
   Cmd_Segment_Remap  : constant U8 := 16#A1#;
   Cmd_Com_Normal     : constant U8 := 16#C0#;
   Cmd_Com_Remap      : constant U8 := 16#C8#;
   Cmd_Set_Contrast   : constant U8 := 16#81#;
   Cmd_Start_Line     : constant U8 := 16#40#;
   Cmd_Display_Offset : constant U8 := 16#D3#;
   Cmd_Multiplex      : constant U8 := 16#A8#;
   Cmd_Multiplex_64   : constant U8 := 16#3F#;
   Cmd_Clock_Divide   : constant U8 := 16#D5#;
   Cmd_Clock_80       : constant U8 := 16#80#;
   Cmd_Contrast_50    : constant U8 := 16#50#;
   Control_Command    : constant U8 := 16#00#;
   Control_Data       : constant U8 := 16#40#;
   Page_Base          : constant U8 := 16#B0#;

   --  Power-on init sequence sent as one command transaction.
   Init_Length : constant := 15;
   Init_Sequence : constant Byte_Array (1 .. Init_Length) :=
     (Cmd_Display_Off,
      Cmd_Clock_Divide, Cmd_Clock_80,
      Cmd_Multiplex, Cmd_Multiplex_64,
      Cmd_Display_Offset, 16#00#,
      Cmd_Start_Line,
      Cmd_Charge_Pump, Cmd_Pump_On,
      Cmd_Segment_Normal,
      Cmd_Com_Normal,
      Cmd_Set_Contrast, Cmd_Contrast_50,
      Cmd_Display_On);

   function Page_Address (P : Page_Index) return U8
   with Post => Page_Address'Result = Page_Base + U8 (P);

   function Column_Low (X : Column_Index) return U8
   with Post => Column_Low'Result = U8 (X mod 16);

   function Column_High (X : Column_Index) return U8
   with Post => Column_High'Result = U8 (16#10# + X / 16);

   function Flip_X (X : Column_Index) return Column_Index
   with Post => Flip_X'Result = Width - 1 - X;

   function Page_Of (Y : Row_Index) return Page_Index
   with Post => Page_Of'Result = Y / 8;

   function Bit_Of (Y : Row_Index) return Natural
   with Post => Bit_Of'Result = Y mod 8;

end SH1107_Codec;
