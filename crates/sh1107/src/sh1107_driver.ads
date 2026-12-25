--  Driver for the SH1107 128x64 OLED FeatherWing.
--
--  The panel is natively 64x128, so landscape data is stored as 16 pages
--  of 64 columns:
--    page = X / 8,  column = 63 - Y,  bit = X mod 8.
--  A page byte holds 8 pixels along the X axis.
--
--  The shadow buffer is only sent for pages whose dirty flag is set.
pragma SPARK_Mode (On);

with Interfaces;
with SH1107_Codec; use SH1107_Codec;

package SH1107_Driver is

   use type Interfaces.Unsigned_8;

   type Write_Status is (Ok, Err_IO);

   type I2C_Writer is limited interface;
   procedure Write
     (Port   : in out I2C_Writer;
      Data   : Byte_Array;
      Status : out Write_Status) is abstract
   with Global => null;

   type Display is tagged private;

   --  Send the SH1107 power-on init sequence.
   --  On success the shadow buffer is cleared, all pages are marked dirty,
   --  and flip and blank state are reset.
   procedure Init
     (D      : in out Display;
      Port   : in out I2C_Writer'Class;
      Status : out Write_Status)
   with Global => null,
        Pre'Class => True,
        Post =>
          (if Status = Ok then
              Initialized (D)
              and then not Flipped (D)
              and then not Blank (D)
              and then Dirty_Count (D) = Pages
              and then (for all P in Page_Index => Dirty (D, P))
              and then
                (for all P in Page_Index =>
                   (for all C in Column_Index =>
                      Shadow_Byte (D, P, C) = 0))
           else
              Initialized (D) = Initialized (D'Old)
              and then Flipped (D) = Flipped (D'Old)
              and then Blank (D) = Blank (D'Old)
              and then
                (for all P in Page_Index =>
                   Dirty (D, P) = Dirty (D'Old, P)
                   and then
                     (for all C in Column_Index =>
                        Shadow_Byte (D, P, C) = Shadow_Byte (D'Old, P, C))));

   procedure Set_Pixel
     (D  : in out Display;
      X  : Natural;
      Y  : Natural;
      On : Boolean)
   with Global => null,
        Pre'Class => True,
        Post =>
          (if X > Width - 1 or else Y > Height - 1 then
              (for all P in Page_Index =>
                 Dirty (D, P) = Dirty (D'Old, P)
                 and then
                   (for all C in Column_Index =>
                      Shadow_Byte (D, P, C) = Shadow_Byte (D'Old, P, C)))
           else
              Pixel_On (D, X, Y) = On
              and then
                (if Pixel_On (D, X, Y) /= Pixel_On (D'Old, X, Y) then
                    Dirty (D, Page_Of (Pixel_X (X)))
                 else
                    Dirty (D, Page_Of (Pixel_X (X))) =
                      Dirty (D'Old, Page_Of (Pixel_X (X)))));

   function Pixel_On
     (D : Display;
      X : Natural;
      Y : Natural) return Boolean
   with Global => null,
        Pre'Class => True,
        Post =>
          (if X > Width - 1 or else Y > Height - 1 then
              not Pixel_On'Result);

   procedure Clear (D : in out Display)
   with Global => null,
        Pre'Class => True,
        Post =>
          (for all P in Page_Index =>
             (for all C in Column_Index => Shadow_Byte (D, P, C) = 0))
          and then Initialized (D) = Initialized (D'Old)
          and then Flipped (D) = Flipped (D'Old)
          and then Blank (D) = Blank (D'Old);

   --  Sends only dirty pages. A page stays dirty until its data write
   --  succeeds. Each page is sent as a command to set the page and column
   --  address, then one data packet with all 64 columns.
   procedure Flush
     (D      : in out Display;
      Port   : in out I2C_Writer'Class;
      Status : out Write_Status)
   with Global => null,
        Pre'Class => True,
        Post =>
          Initialized (D) = Initialized (D'Old)
          and then Flipped (D) = Flipped (D'Old)
          and then Blank (D) = Blank (D'Old)
          and then
            (for all P in Page_Index =>
               (for all C in Column_Index =>
                  Shadow_Byte (D, P, C) = Shadow_Byte (D'Old, P, C)))
          and then (if Blank (D) then Status = Ok)
          and then (if Blank (D) then
                       (for all P in Page_Index =>
                          Dirty (D, P) = Dirty (D'Old, P)))
          and then (if Status = Ok and then not Blank (D) then
                       Dirty_Count (D) = 0);

   --  Enable or disable the horizontal mirror in software. The shadow buffer
   --  is mirrored in place and all pages are marked dirty. Call Flush after
   --  this to redraw the display.
   procedure Set_Flip
     (D       : in out Display;
      Port    : in out I2C_Writer'Class;
      Enabled : Boolean;
      Status  : out Write_Status)
   with Global => null,
        Pre'Class => True,
        Post =>
          Status = Ok
          and then Flipped (D) = Enabled
          and then Initialized (D) = Initialized (D'Old)
          and then Blank (D) = Blank (D'Old)
          and then
            (if Enabled /= Flipped (D'Old) then
                (for all P in Page_Index =>
                   Dirty (D, P)
                   and then
                     (for all C in Column_Index =>
                        Shadow_Byte (D, P, C) =
                          Reverse_Bits
                            (Shadow_Byte (D'Old, Pages - 1 - P, C))))
             else
                (for all P in Page_Index =>
                   Dirty (D, P) = Dirty (D'Old, P)
                   and then
                     (for all C in Column_Index =>
                        Shadow_Byte (D, P, C) =
                          Shadow_Byte (D'Old, P, C))));

   --  Turn the display output off (Blank = True) or on (Blank = False).
   --  Display RAM is kept, so waking shows the previous image again.
   procedure Set_Blank
     (D      : in out Display;
      Port   : in out I2C_Writer'Class;
      Blanked : Boolean;
      Status : out Write_Status)
   with Global => null,
        Pre'Class => True,
        Post =>
          Initialized (D) = Initialized (D'Old)
          and then Flipped (D) = Flipped (D'Old)
          and then
            (for all P in Page_Index =>
               (for all C in Column_Index =>
                  Shadow_Byte (D, P, C) = Shadow_Byte (D'Old, P, C)))
          and then
            (if Status = Ok then
                (if Blanked then Blank (D) else not Blank (D))
             else
                Blank (D) = Blank (D'Old));

   function Flipped (D : Display) return Boolean
   with Global => null;

   function Blank (D : Display) return Boolean
   with Global => null;

   function Initialized (D : Display) return Boolean
   with Global => null;

   function Dirty_Count (D : Display) return Natural
   with Global => null,
        Post => Dirty_Count'Result <= Pages
          and then
            (if (for all P in Page_Index => Dirty (D, P)) then
                Dirty_Count'Result = Pages)
          and then
            (if (for all P in Page_Index => not Dirty (D, P)) then
                Dirty_Count'Result = 0);

   function Dirty (D : Display; P : Page_Index) return Boolean
   with Global => null;

   --  Return one byte from the shadow buffer.
   function Shadow_Byte
     (D : Display;
      P : Page_Index;
      X : Column_Index) return U8
   with Global => null;

   --  Ghost specification for reversing the eight bits of one page byte.
   function Reverse_Bits (B : U8) return U8
   with Ghost,
        Global => null,
        Post =>
          (for all I in 0 .. 7 =>
             ((Reverse_Bits'Result and
               Interfaces.Shift_Left (U8 (1), I)) /= 0)
             = ((B and Interfaces.Shift_Left (U8 (1), 7 - I)) /= 0));

private

   type Page_Buffer is array (Page_Index, Column_Index) of U8;

   type Display is tagged record
      Buf           : Page_Buffer := (others => (others => 0));
      Dirty_Flags   : Dirty_Array := (others => True);
      Flipped_State : Boolean := False;
      Blank_State   : Boolean := False;
      Init_Done     : Boolean := False;
   end record;

end SH1107_Driver;
