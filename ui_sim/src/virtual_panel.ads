with SH1107_Codec; use SH1107_Codec;
with SH1107_Driver; use SH1107_Driver;

package Virtual_Panel is

   Log_Capacity : constant := 8192;

   type Log_Buffer is array (0 .. Log_Capacity - 1) of U8;
   type RAM_Array is array (Page_Index, Column_Index) of U8;

   --  The frame sent to tools/viewer.py is always 8 pages x 128 columns,
   --  even though the SH1107 RAM is 16 pages x 64 columns.
   subtype Frame_Page_Index is Natural range 0 .. Height / 8 - 1;
   subtype Frame_Column_Index is Natural range 0 .. Width - 1;

   type Panel is new I2C_Writer with record
      RAM         : RAM_Array := [others => [others => 0]];
      Column      : Column_Index := 0;
      Page        : Page_Index := 0;
      Display_On  : Boolean := False;
      Charge_Pump : Boolean := False;
      Seg_Remap   : Boolean := False;
      Com_Remap   : Boolean := False;
      Log         : Log_Buffer := [others => 0];
      Log_Len     : Natural := 0;
      Bytes_Seen  : Natural := 0;
      Fail_At     : Natural := Natural'Last;
   end record;

   overriding procedure Write
     (Port   : in out Panel;
      Data   : Byte_Array;
      Status : out Write_Status);

   procedure Reset (P : in out Panel);
   procedure Reset_Log (P : in out Panel);
   function Log_Length (P : Panel) return Natural;
   function Log_At (P : Panel; Index : Natural) return U8;

   --  Fail after N more received bytes. Bytes before the failure are
   --  still applied to the panel model.
   procedure Fail_After (P : in out Panel; Bytes : Natural);
   procedure Clear_Failure (P : in out Panel);

   function Displayed_Pixel
     (P : Panel;
      X : Natural;
      Y : Natural) return Boolean;

   function Displayed_Byte
     (P  : Panel;
      OP : Frame_Page_Index;
      OX : Frame_Column_Index) return U8;

end Virtual_Panel;
