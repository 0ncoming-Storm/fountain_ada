with Interfaces; use Interfaces;

package body Virtual_Panel is

   procedure Log_Bytes (P : in out Panel; Data : Byte_Array) is
      Space : constant Natural := Log_Capacity - P.Log_Len;
      Copy  : constant Natural := Natural'Min (Data'Length, Space);
   begin
      for K in 0 .. Copy - 1 loop
         P.Log (P.Log_Len + K) := Data (Data'First + K);
      end loop;
      P.Log_Len := P.Log_Len + Copy;
   end Log_Bytes;

   procedure Process_Commands
     (P     : in out Panel;
      Data  : Byte_Array;
      First : Natural)
   is
      I : Natural := First;
      B : U8;
   begin
      while I <= Data'Last loop
         B := Data (I);
         case B is
            when Cmd_Display_Off =>
               P.Display_On := False;
               I := I + 1;
            when Cmd_Display_On =>
               P.Display_On := True;
               I := I + 1;
            when Cmd_Segment_Normal =>
               P.Seg_Remap := False;
               I := I + 1;
            when Cmd_Segment_Remap =>
               P.Seg_Remap := True;
               I := I + 1;
            when Cmd_Com_Normal =>
               P.Com_Remap := False;
               I := I + 1;
            when Cmd_Com_Remap =>
               P.Com_Remap := True;
               I := I + 1;
            when Cmd_Charge_Pump =>
               if I < Data'Last then
                  P.Charge_Pump := (Data (I + 1) = Cmd_Pump_On);
               end if;
               I := I + 2;
            when Cmd_Set_Contrast | Cmd_Clock_Divide
               | Cmd_Multiplex | Cmd_Display_Offset | 16#D9# =>
               I := I + 2;
            when Page_Base .. Page_Base + Pages - 1 =>
               P.Page := Page_Index (Natural (B - Page_Base));
               I := I + 1;
            when 16#00# .. 16#0F# =>
               P.Column := Column_Index
                 ((P.Column / 16) * 16 + Natural (B));
               I := I + 1;
            when 16#10# .. 16#1F# =>
               P.Column := Column_Index
                 (Natural (B - 16#10#) * 16 + (P.Column mod 16));
               I := I + 1;
            when others =>
               I := I + 1;
         end case;
      end loop;
   end Process_Commands;

   procedure Process_Data
     (P     : in out Panel;
      Data  : Byte_Array;
      First : Natural)
   is
      C : Column_Index := P.Column;
   begin
      for I in First .. Data'Last loop
         P.RAM (P.Page, C) := Data (I);
         if C = Width - 1 then
            C := 0;
         else
            C := C + 1;
         end if;
      end loop;
      P.Column := C;
   end Process_Data;

   procedure Process_Packet (P : in out Panel; Data : Byte_Array) is
   begin
      if Data'Length = 0 then
         return;
      end if;
      if Data (Data'First) = Control_Command then
         if Data'Length > 1 then
            Process_Commands (P, Data, Data'First + 1);
         end if;
      elsif Data (Data'First) = Control_Data then
         if Data'Length > 1 then
            Process_Data (P, Data, Data'First + 1);
         end if;
      end if;
   end Process_Packet;

   overriding procedure Write
     (Port   : in out Panel;
      Data   : Byte_Array;
      Status : out Write_Status)
   is
      Len     : constant Natural := Data'Length;
      Allowed : Natural;
   begin
      if Len = 0 then
         Status := Ok;
         return;
      end if;
      Log_Bytes (Port, Data);
      if Port.Bytes_Seen >= Port.Fail_At then
         Status := Err_IO;
         return;
      end if;
      Allowed := Port.Fail_At - Port.Bytes_Seen;
      if Allowed < Len then
         Process_Packet
           (Port, Data (Data'First .. Data'First + Allowed - 1));
         Port.Bytes_Seen := Port.Bytes_Seen + Allowed;
         Status := Err_IO;
      else
         Process_Packet (Port, Data);
         Port.Bytes_Seen := Port.Bytes_Seen + Len;
         Status := Ok;
      end if;
   end Write;

   procedure Reset (P : in out Panel) is
   begin
      P.RAM := (others => (others => 0));
      P.Column := 0;
      P.Page := 0;
      P.Display_On := False;
      P.Charge_Pump := False;
      P.Seg_Remap := False;
      P.Com_Remap := False;
      P.Log := (others => 0);
      P.Log_Len := 0;
      P.Bytes_Seen := 0;
      P.Fail_At := Natural'Last;
   end Reset;

   procedure Reset_Log (P : in out Panel) is
   begin
      P.Log_Len := 0;
   end Reset_Log;

   function Log_Length (P : Panel) return Natural is
   begin
      return P.Log_Len;
   end Log_Length;

   function Log_At (P : Panel; Index : Natural) return U8 is
   begin
      return P.Log (Index);
   end Log_At;

   procedure Fail_After (P : in out Panel; Bytes : Natural) is
   begin
      P.Fail_At := P.Bytes_Seen + Bytes;
   end Fail_After;

   procedure Clear_Failure (P : in out Panel) is
   begin
      P.Fail_At := Natural'Last;
   end Clear_Failure;

   function Displayed_Pixel
     (P : Panel;
      X : Natural;
      Y : Natural) return Boolean
   is
      IX : Column_Index;
      IY : Row_Index;
   begin
      if X > Width - 1 or else Y > Height - 1 then
         return False;
      end if;
      if not (P.Display_On and then P.Charge_Pump) then
         return False;
      end if;
      if P.Seg_Remap then
         IX := Column_Index (Width - 1 - X);
      else
         IX := X;
      end if;
      if P.Com_Remap then
         IY := Row_Index (Height - 1 - Y);
      else
         IY := Y;
      end if;
      return (P.RAM (Page_Of (IY), IX)
              and Shift_Left (U8 (1), Bit_Of (IY))) /= 0;
   end Displayed_Pixel;

   function Displayed_Byte
     (P  : Panel;
      OP : Page_Index;
      OX : Column_Index) return U8
   is
      Res : U8 := 0;
   begin
      for B in 0 .. 7 loop
         if Displayed_Pixel (P, OX, OP * 8 + B) then
            Res := Res or Shift_Left (U8 (1), B);
         end if;
      end loop;
      return Res;
   end Displayed_Byte;

end Virtual_Panel;
