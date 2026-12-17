with SH1107_Codec; use SH1107_Codec;

package SH1107_Driver is

   type Write_Status is (Ok, Err_IO);

   type I2C_Writer is limited interface;
   procedure Write
     (Port   : in out I2C_Writer;
      Data   : Byte_Array;
      Status : out Write_Status) is abstract;

   type Display is tagged limited private;

   procedure Init
     (D      : in out Display;
      Port   : in out I2C_Writer'Class;
      Status : out Write_Status);

   procedure Set_Pixel
     (D  : in out Display;
      X  : Natural;
      Y  : Natural;
      On : Boolean);

   function Pixel_On
     (D : Display;
      X : Natural;
      Y : Natural) return Boolean;

   procedure Clear (D : in out Display);

   --  Sends only dirty pages. A page stays dirty until its data write
   --  succeeds.
   procedure Flush
     (D      : in out Display;
      Port   : in out I2C_Writer'Class;
      Status : out Write_Status);

   procedure Set_Flip
     (D       : in out Display;
      Port    : in out I2C_Writer'Class;
      Enabled : Boolean;
      Status  : out Write_Status);

   procedure Set_Blank
     (D      : in out Display;
      Port   : in out I2C_Writer'Class;
      Blank  : Boolean;
      Status : out Write_Status);

   function Flipped (D : Display) return Boolean;
   function Blank (D : Display) return Boolean;
   function Initialized (D : Display) return Boolean;
   function Dirty_Count (D : Display) return Natural;
   function Dirty (D : Display; P : Page_Index) return Boolean;

   function Shadow_Byte
     (D : Display;
      P : Page_Index;
      X : Column_Index) return U8;

private

   type Page_Buffer is array (Page_Index, Column_Index) of U8;

   type Display is tagged limited record
      Buf           : Page_Buffer := (others => (others => 0));
      Dirty_Flags   : Dirty_Array := (others => True);
      Flipped_State : Boolean := False;
      Blank_State   : Boolean := False;
      Init_Done     : Boolean := False;
   end record;

end SH1107_Driver;
