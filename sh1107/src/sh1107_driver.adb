with Interfaces; use Interfaces;
use type Interfaces.Unsigned_8;

package body SH1107_Driver is

   procedure Send_Command
     (Port   : in out I2C_Writer'Class;
      Cmds   : Byte_Array;
      Status : out Write_Status)
   is
      Packet : Byte_Array (0 .. Cmds'Length) := (others => 0);
   begin
      Packet (0) := Control_Command;
      for I in Cmds'Range loop
         Packet (1 + I - Cmds'First) := Cmds (I);
      end loop;
      Port.Write (Packet (Packet'First .. Packet'Last), Status);
   end Send_Command;

   procedure Init
     (D      : in out Display;
      Port   : in out I2C_Writer'Class;
      Status : out Write_Status)
   is
   begin
      Send_Command (Port, Init_Sequence, Status);
      if Status = Ok then
         D.Buf := (others => (others => 0));
         D.Dirty_Flags := (others => True);
         D.Flipped_State := False;
         D.Blank_State := False;
         D.Init_Done := True;
      end if;
   end Init;

   procedure Set_Pixel
     (D  : in out Display;
      X  : Natural;
      Y  : Natural;
      On : Boolean)
   is
      P    : Page_Index;
      C    : Column_Index;
      B    : Natural;
      Mask : U8;
   begin
      if X > Width - 1 or else Y > Height - 1 then
         return;
      end if;
      P := Page_Of (Y);
      C := X;
      B := Bit_Of (Y);
      Mask := Shift_Left (U8 (1), B);
      if On then
         if (D.Buf (P, C) and Mask) = 0 then
            D.Buf (P, C) := D.Buf (P, C) or Mask;
            D.Dirty_Flags (P) := True;
         end if;
      else
         if (D.Buf (P, C) and Mask) /= 0 then
            D.Buf (P, C) := D.Buf (P, C) and not Mask;
            D.Dirty_Flags (P) := True;
         end if;
      end if;
   end Set_Pixel;

   function Pixel_On
     (D : Display;
      X : Natural;
      Y : Natural) return Boolean
   is
      P    : Page_Index;
      B    : Natural;
      Mask : U8;
   begin
      if X > Width - 1 or else Y > Height - 1 then
         return False;
      end if;
      P := Page_Of (Y);
      B := Bit_Of (Y);
      Mask := Shift_Left (U8 (1), B);
      return (D.Buf (P, X) and Mask) /= 0;
   end Pixel_On;

   procedure Clear (D : in out Display) is
   begin
      for P in Page_Index loop
         for X in Column_Index loop
            if D.Buf (P, X) /= 0 then
               D.Buf (P, X) := 0;
               D.Dirty_Flags (P) := True;
            end if;
         end loop;
      end loop;
   end Clear;

   procedure Flush
     (D      : in out Display;
      Port   : in out I2C_Writer'Class;
      Status : out Write_Status)
   is
      Cmds : Byte_Array (1 .. 3) := (others => 0);
      Data : Byte_Array (1 .. 1 + Width) := (others => 0);
   begin
      Status := Ok;
      if D.Blank_State then
         return;
      end if;
      for P in Page_Index loop
         if D.Dirty_Flags (P) then
            Cmds (1) := Page_Address (P);
            Cmds (2) := Column_Low (0);
            Cmds (3) := Column_High (0);
            Send_Command (Port, Cmds, Status);
            if Status /= Ok then
               return;
            end if;
            Data (1) := Control_Data;
            for X in Column_Index loop
               Data (2 + X) := D.Buf (P, X);
            end loop;
            Port.Write (Data, Status);
            if Status /= Ok then
               return;
            end if;
            D.Dirty_Flags (P) := False;
         end if;
      end loop;
   end Flush;

   procedure Set_Flip
     (D       : in out Display;
      Port    : in out I2C_Writer'Class;
      Enabled : Boolean;
      Status  : out Write_Status)
   is
      Cmds : Byte_Array (1 .. 2);
   begin
      if Enabled then
         Cmds (1) := Cmd_Segment_Remap;
         Cmds (2) := Cmd_Com_Remap;
      else
         Cmds (1) := Cmd_Segment_Normal;
         Cmds (2) := Cmd_Com_Normal;
      end if;
      Send_Command (Port, Cmds, Status);
      if Status = Ok then
         D.Flipped_State := Enabled;
      end if;
   end Set_Flip;

   procedure Set_Blank
     (D      : in out Display;
      Port   : in out I2C_Writer'Class;
      Blank  : Boolean;
      Status : out Write_Status)
   is
      Cmds : Byte_Array (1 .. 3);
   begin
      if Blank then
         Cmds := (Cmd_Display_Off, Cmd_Charge_Pump, Cmd_Pump_Off);
      else
         Cmds := (Cmd_Charge_Pump, Cmd_Pump_On, Cmd_Display_On);
      end if;
      Send_Command (Port, Cmds, Status);
      if Status = Ok then
         D.Blank_State := Blank;
      end if;
   end Set_Blank;

   function Flipped (D : Display) return Boolean is
   begin
      return D.Flipped_State;
   end Flipped;

   function Blank (D : Display) return Boolean is
   begin
      return D.Blank_State;
   end Blank;

   function Initialized (D : Display) return Boolean is
   begin
      return D.Init_Done;
   end Initialized;

   function Dirty_Count (D : Display) return Natural is
      Count : Natural := 0;
   begin
      for P in Page_Index loop
         if D.Dirty_Flags (P) then
            Count := Count + 1;
         end if;
      end loop;
      return Count;
   end Dirty_Count;

   function Dirty (D : Display; P : Page_Index) return Boolean is
   begin
      return D.Dirty_Flags (P);
   end Dirty;

   function Shadow_Byte
     (D : Display;
      P : Page_Index;
      X : Column_Index) return U8
   is
   begin
      return D.Buf (P, X);
   end Shadow_Byte;

end SH1107_Driver;
