pragma SPARK_Mode (On);

with Interfaces; use Interfaces;

package body SH1107_Driver is

   function Reverse_Bits (B : U8) return U8 is
     (Shift_Left (B and 16#01#, 7) or
      Shift_Left (B and 16#02#, 5) or
      Shift_Left (B and 16#04#, 3) or
      Shift_Left (B and 16#08#, 1) or
      Shift_Right (B and 16#10#, 1) or
      Shift_Right (B and 16#20#, 3) or
      Shift_Right (B and 16#40#, 5) or
      Shift_Right (B and 16#80#, 7));

   function Reverse_Byte (B : U8) return U8 is
     (Shift_Left (B and 16#01#, 7) or
      Shift_Left (B and 16#02#, 5) or
      Shift_Left (B and 16#04#, 3) or
      Shift_Left (B and 16#08#, 1) or
      Shift_Right (B and 16#10#, 1) or
      Shift_Right (B and 16#20#, 3) or
      Shift_Right (B and 16#40#, 5) or
      Shift_Right (B and 16#80#, 7))
   with Post => Reverse_Byte'Result = Reverse_Bits (B);

   function Pair_Index (R : Page_Index) return Page_Index is
     (if R < Pages / 2 then R else Pages - 1 - R)
   with Ghost,
        Post => Pair_Index'Result < Pages / 2;

   function Processed
     (P_Idx : Natural;
      C_Idx : Natural;
      R     : Page_Index;
      K     : Column_Index) return Boolean
   is
     (Pair_Index (R) < P_Idx
      or else (Pair_Index (R) = P_Idx and then Natural (K) < C_Idx))
   with Ghost;

   procedure Send_Command
     (Port   : in out I2C_Writer'Class;
      Cmds   : Byte_Array;
      Status : out Write_Status)
   with Pre => Cmds'First = 1,
        Post => True
   is
      Packet : Byte_Array (0 .. Cmds'Length) := (others => 0);
   begin
      Packet (0) := Control_Command;
      for I in Cmds'Range loop
         pragma Loop_Invariant
           (for all K in Cmds'First .. I - 1 => Packet (K) = Cmds (K));
         Packet (I) := Cmds (I);
      end loop;
      Port.Write (Packet, Status);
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
      P := Page_Of (Pixel_X (X));
      C := Column_Of (Row_Index (Y));
      B := Bit_Of (Pixel_X (X));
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
     (if X > Width - 1 or else Y > Height - 1 then
         False
      else
         (D.Buf (Page_Of (Pixel_X (X)), Column_Of (Row_Index (Y)))
          and Shift_Left (U8 (1), Bit_Of (Pixel_X (X)))) /= 0);

   procedure Clear (D : in out Display) is
   begin
      for P in Page_Index loop
         for C in Column_Index loop
            if D.Buf (P, C) /= 0 then
               D.Dirty_Flags (P) := True;
               exit;
            end if;
         end loop;
      end loop;
      D.Buf := (others => (others => 0));
   end Clear;

   procedure Flush
     (D      : in out Display;
      Port   : in out I2C_Writer'Class;
      Status : out Write_Status)
   is
      Cmds  : Byte_Array (1 .. 3) := (others => 0);
      Data  : Byte_Array (1 .. 1 + Height) := (others => 0);
      P_Idx : Natural := 0;
   begin
      Status := Ok;
      if D.Blank_State then
         return;
      end if;
      while P_Idx < Pages loop
         pragma Loop_Invariant
           (P_Idx <= Pages
            and then
              (for all Q in Page_Index =>
                 (if Q < P_Idx then not D.Dirty_Flags (Q))));
         pragma Loop_Variant (Decreases => Pages - P_Idx);
         declare
            P : constant Page_Index := Page_Index (P_Idx);
         begin
            if D.Dirty_Flags (P) then
               Cmds (1) := Page_Address (P);
               Cmds (2) := Column_Low (0);
               Cmds (3) := Column_High (0);
               Send_Command (Port, Cmds, Status);
               if Status /= Ok then
                  return;
               end if;
               Data (1) := Control_Data;
               for C in Column_Index loop
                  pragma Loop_Invariant
                    (for all K in Column_Index =>
                       (if K < C then Data (2 + K) = D.Buf (P, K)));
                  Data (2 + C) := D.Buf (P, C);
               end loop;
               Port.Write (Data, Status);
               if Status /= Ok then
                  return;
               end if;
               D.Dirty_Flags (P) := False;
            end if;
         end;
         P_Idx := P_Idx + 1;
      end loop;
   end Flush;

   procedure Set_Flip
     (D       : in out Display;
      Port    : in out I2C_Writer'Class;
      Enabled : Boolean;
      Status  : out Write_Status)
   is
      pragma Unreferenced (Port);
      Old_Buf : constant Page_Buffer := D.Buf
        with Ghost;
      P_Idx   : Natural := 0;
   begin
      if D.Flipped_State /= Enabled then
         while P_Idx < Pages / 2 loop
            pragma Loop_Invariant
              (P_Idx <= Pages / 2
               and then
                 (for all R in Page_Index =>
                    (for all K in Column_Index =>
                       (if Processed (P_Idx, 0, R, K) then
                           D.Buf (R, K) =
                             Reverse_Bits (Old_Buf (Pages - 1 - R, K))
                        else
                           D.Buf (R, K) = Old_Buf (R, K)))));
            pragma Loop_Variant (Decreases => Pages / 2 - P_Idx);
            declare
               P     : constant Page_Index := Page_Index (P_Idx);
               Q     : constant Page_Index := Pages - 1 - P;
               C_Idx : Natural := 0;
            begin
               while C_Idx < Height loop
                  pragma Loop_Invariant
                    (C_Idx <= Height
                     and then
                       (for all R in Page_Index =>
                          (for all K in Column_Index =>
                             (if Processed (P_Idx, C_Idx, R, K) then
                                 D.Buf (R, K) =
                                   Reverse_Bits (Old_Buf (Pages - 1 - R, K))
                              else
                                 D.Buf (R, K) = Old_Buf (R, K)))));
                  pragma Loop_Variant (Decreases => Height - C_Idx);
                  declare
                     C : constant Column_Index := Column_Index (C_Idx);
                     A : constant U8 := D.Buf (P, C);
                     B : constant U8 := D.Buf (Q, C);
                  begin
                     pragma Assert (A = Old_Buf (P, C));
                     pragma Assert (B = Old_Buf (Q, C));
                     D.Buf (P, C) := Reverse_Byte (B);
                     D.Buf (Q, C) := Reverse_Byte (A);
                     pragma Assert
                       (D.Buf (P, C) = Reverse_Bits (Old_Buf (Q, C)));
                     pragma Assert
                       (D.Buf (Q, C) = Reverse_Bits (Old_Buf (P, C)));
                  end;
                  C_Idx := C_Idx + 1;
               end loop;
               pragma Assert
                 (for all R in Page_Index =>
                    (for all K in Column_Index =>
                       (if Pair_Index (R) <= P_Idx then
                           D.Buf (R, K) =
                             Reverse_Bits (Old_Buf (Pages - 1 - R, K))
                        else
                           D.Buf (R, K) = Old_Buf (R, K))));
            end;
            P_Idx := P_Idx + 1;
         end loop;
         D.Dirty_Flags := (others => True);
         D.Flipped_State := Enabled;
      end if;
      Status := Ok;
   end Set_Flip;

   procedure Set_Blank
     (D       : in out Display;
      Port    : in out I2C_Writer'Class;
      Blanked : Boolean;
      Status  : out Write_Status)
   is
      Cmds : Byte_Array (1 .. 3);
   begin
      if Blanked then
         Cmds := (Cmd_Display_Off, Cmd_Display_Off, Cmd_Display_Off);
      else
         Cmds := (Cmd_DCDC, Cmd_DCDC_On, Cmd_Display_On);
      end if;
      Send_Command (Port, Cmds, Status);
      if Status = Ok then
         D.Blank_State := Blanked;
      end if;
   end Set_Blank;

   function Flipped (D : Display) return Boolean is
     (D.Flipped_State);

   function Blank (D : Display) return Boolean is
     (D.Blank_State);

   function Initialized (D : Display) return Boolean is
     (D.Init_Done);

   function Dirty_Count (D : Display) return Natural is
      Count : Natural := 0;
      P_Idx : Natural := 0;
   begin
      while P_Idx < Pages loop
         pragma Loop_Invariant
           (P_Idx <= Pages
            and then Count <= P_Idx
            and then
              ((Count = P_Idx) =
                 (for all Q in Page_Index =>
                    (if Q < P_Idx then D.Dirty_Flags (Q))))
            and then
              ((Count = 0) =
                 (for all Q in Page_Index =>
                    (if Q < P_Idx then not D.Dirty_Flags (Q)))));
         pragma Loop_Variant (Decreases => Pages - P_Idx);
         if D.Dirty_Flags (Page_Index (P_Idx)) then
            Count := Count + 1;
         end if;
         P_Idx := P_Idx + 1;
      end loop;
      return Count;
   end Dirty_Count;

   function Dirty (D : Display; P : Page_Index) return Boolean is
     (D.Dirty_Flags (P));

   function Shadow_Byte
     (D : Display;
      P : Page_Index;
      X : Column_Index) return U8
   is
     (D.Buf (P, X));

end SH1107_Driver;
