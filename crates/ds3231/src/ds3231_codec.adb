pragma SPARK_Mode (On);

package body DS3231_Codec is

   function Valid_BCD (B : U8) return Boolean is
     (B / 16 <= 9 and then B mod 16 <= 9);

   function From_BCD (B : U8) return Natural is
     (Natural (B mod 16) + 10 * Natural (B / 16));

   function To_BCD (V : Natural) return U8 is
   begin
      return U8 (V / 10 * 16 + V mod 10);
   end To_BCD;

   function Days_In_Month (Year : Natural; Month : Natural) return Natural is
   begin
      case Month is
         when 2 =>
            if Year mod 4 = 0 then
               return 29;
            else
               return 28;
            end if;
         when 4 | 6 | 9 | 11 =>
            return 30;
         when others =>
            return 31;
      end case;
   end Days_In_Month;

   function Convert_12h_Hours (Raw : U8) return U8 is
      H12 : constant U8 := Raw and Mask_Hours_12;
      H   : Natural;
      H24 : Natural;
   begin
      if not Valid_BCD (H12) then
         return 0;
      end if;

      H := From_BCD (H12);
      if H not in 1 .. 12 then
         return 0;
      end if;

      if (Raw and Bit_AM_PM) /= 0 then
         if H = 12 then
            H24 := 12;
         else
            H24 := H + 12;
         end if;
      else
         if H = 12 then
            H24 := 0;
         else
            H24 := H;
         end if;
      end if;

      return To_BCD (H24);
   end Convert_12h_Hours;

   function Encode_Time_Registers (Target : Date_Time)
     return Time_Reg_Array
   is
      Regs : Time_Reg_Array := [others => 0];
   begin
      Regs (Natural (Reg_Seconds)) := To_BCD (Target.Second);
      Regs (Natural (Reg_Minutes)) := To_BCD (Target.Minute);
      Regs (Natural (Reg_Hours)) :=
        To_BCD (Target.Hour) and Mask_Hours_24;
      Regs (Natural (Reg_Day)) := 16#01#;
      Regs (Natural (Reg_Date)) := To_BCD (Target.Day);
      Regs (Natural (Reg_Month)) := To_BCD (Target.Month);
      Regs (Natural (Reg_Year)) := To_BCD (Target.Year - 2000);
      return Regs;
   end Encode_Time_Registers;

   procedure Decode_Time_Registers
     (Regs  : Time_Reg_Array;
      Now   : out Date_Time;
      Valid : out Boolean)
   is
      Sec_Raw  : constant U8 :=
        Regs (Natural (Reg_Seconds)) and Mask_Seconds_Minutes;
      Min_Raw  : constant U8 :=
        Regs (Natural (Reg_Minutes)) and Mask_Seconds_Minutes;
      Hr_Raw   : constant U8 :=
        Regs (Natural (Reg_Hours)) and Mask_Hours_24;
      Day_Raw  : constant U8 :=
        Regs (Natural (Reg_Day)) and Mask_Day;
      Date_Raw : constant U8 :=
        Regs (Natural (Reg_Date)) and Mask_Date;
      Mon_Raw  : constant U8 :=
        Regs (Natural (Reg_Month)) and Mask_Month;
      Yr_Raw   : constant U8 := Regs (Natural (Reg_Year));
      Sec, Min, Hr, Wday, Day, Mon, Yr : Natural;
      Year : Natural;
   begin
      Now := Default_Time;
      Valid := False;

      if not (Valid_BCD (Sec_Raw)
              and then Valid_BCD (Min_Raw)
              and then Valid_BCD (Hr_Raw)
              and then Valid_BCD (Day_Raw)
              and then Valid_BCD (Date_Raw)
              and then Valid_BCD (Mon_Raw)
              and then Valid_BCD (Yr_Raw))
      then
         return;
      end if;

      if (Regs (Natural (Reg_Hours)) and Bit_12_24_Mode) /= 0 then
         return;
      end if;

      Sec := From_BCD (Sec_Raw);
      Min := From_BCD (Min_Raw);
      Hr := From_BCD (Hr_Raw);
      Wday := From_BCD (Day_Raw);
      Day := From_BCD (Date_Raw);
      Mon := From_BCD (Mon_Raw);
      Yr := From_BCD (Yr_Raw);

      if Sec > 59
        or else Min > 59
        or else Hr > 23
        or else Wday < 1
        or else Wday > 7
        or else Day < 1
        or else Mon < 1
        or else Mon > 12
      then
         return;
      end if;

      Year := 2000 + Yr;
      if Day > Days_In_Month (Year, Mon) then
         return;
      end if;

      Now.Year := Year;
      Now.Month := Mon;
      Now.Day := Day;
      Now.Hour := Hr;
      Now.Minute := Min;
      Now.Second := Sec;
      Valid := True;
   end Decode_Time_Registers;

   function Has_Oscillator_Stopped (Status_Reg : U8) return Boolean is
     ((Status_Reg and Bit_OSF) /= 0);

   function Clear_OSF_Bit (Status_Reg : U8) return U8 is
     ((Status_Reg and (not Bit_OSF)) or Mask_Alarm_Flags);

end DS3231_Codec;
