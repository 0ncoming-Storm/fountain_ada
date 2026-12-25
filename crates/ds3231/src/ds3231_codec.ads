pragma SPARK_Mode (On);

with Interfaces;

package DS3231_Codec is

   --  Register map, BCD helpers, and frame validation for the DS3231
   --  real-time clock. All operations are pure and proved with GNATprove.

   subtype U8 is Interfaces.Unsigned_8;
   use type U8;

   type Byte_Array is array (Natural range <>) of U8;
   subtype Time_Reg_Array is Byte_Array (0 .. 6);

   I2C_Address : constant U8 := 16#68#;

   Reg_Seconds  : constant U8 := 16#00#;
   Reg_Minutes  : constant U8 := 16#01#;
   Reg_Hours    : constant U8 := 16#02#;
   Reg_Day      : constant U8 := 16#03#;
   Reg_Date     : constant U8 := 16#04#;
   Reg_Month    : constant U8 := 16#05#;
   Reg_Year     : constant U8 := 16#06#;
   Reg_Control  : constant U8 := 16#0E#;
   Reg_Status   : constant U8 := 16#0F#;
   Reg_Temp_Msb : constant U8 := 16#11#;

   --  Register bitmasks and flag bits.
   Bit_12_24_Mode       : constant U8 := 16#40#;
   Bit_AM_PM            : constant U8 := 16#20#;
   Bit_OSF              : constant U8 := 16#80#;
   Bit_Century          : constant U8 := 16#80#;
   Mask_Seconds_Minutes : constant U8 := 16#7F#;
   Mask_Hours_24        : constant U8 := 16#3F#;
   Mask_Hours_12        : constant U8 := 16#1F#;
   Mask_Day             : constant U8 := 16#07#;
   Mask_Date            : constant U8 := 16#3F#;
   Mask_Month           : constant U8 := 16#1F#;
   Mask_Alarm_Flags     : constant U8 := 16#03#;

   type Date_Time is record
      Year   : Natural range 2000 .. 2099 := 2000;
      Month  : Natural range 1 .. 12      := 1;
      Day    : Natural range 1 .. 31      := 1;
      Hour   : Natural range 0 .. 23      := 0;
      Minute : Natural range 0 .. 59      := 0;
      Second : Natural range 0 .. 59      := 0;
   end record;

   Default_Time : constant Date_Time :=
     (Year => 2000, Month => 1, Day => 1,
      Hour => 0, Minute => 0, Second => 0);

   function Valid_BCD (B : U8) return Boolean
   with Post => Valid_BCD'Result = (B / 16 <= 9 and then B mod 16 <= 9);

   function From_BCD (B : U8) return Natural
   with Pre => Valid_BCD (B),
        Post =>
          From_BCD'Result in 0 .. 99
          and then From_BCD'Result =
            Natural (B mod 16) + 10 * Natural (B / 16);

   function To_BCD (V : Natural) return U8
   with Pre => V in 0 .. 99,
        Post =>
          Valid_BCD (To_BCD'Result)
          and then Natural (To_BCD'Result mod 16) = V mod 10
          and then Natural (To_BCD'Result / 16) = V / 10
          and then To_BCD'Result <= 16#99#
          and then From_BCD (To_BCD'Result) = V;

   --  Days in Month for 2000 .. 2099. Leap years are divisible by 4.
   function Days_In_Month (Year : Natural; Month : Natural) return Natural
   with Pre => Year in 2000 .. 2099 and then Month in 1 .. 12,
        Post => Days_In_Month'Result in 28 .. 31;

   --  Convert a 12-hour mode Reg_Hours byte to 24-hour BCD.
   --  Returns 00 when the raw 12-hour value is malformed.
   function Convert_12h_Hours (Raw : U8) return U8
   with Post =>
     Valid_BCD (Convert_12h_Hours'Result)
     and then (Convert_12h_Hours'Result and Bit_12_24_Mode) = 0
     and then From_BCD (Convert_12h_Hours'Result) <= 23
     and then
       (if not Valid_BCD (Raw and Mask_Hours_12)
        then Convert_12h_Hours'Result = 0)
     and then
       (if Valid_BCD (Raw and Mask_Hours_12)
           and then From_BCD (Raw and Mask_Hours_12) not in 1 .. 12
        then Convert_12h_Hours'Result = 0)
     and then
       (if Valid_BCD (Raw and Mask_Hours_12)
           and then From_BCD (Raw and Mask_Hours_12) = 12
           and then (Raw and Bit_AM_PM) = 0
        then Convert_12h_Hours'Result = 16#00#)
     and then
       (if Valid_BCD (Raw and Mask_Hours_12)
           and then From_BCD (Raw and Mask_Hours_12) = 12
           and then (Raw and Bit_AM_PM) /= 0
        then Convert_12h_Hours'Result = 16#12#);

   function Encode_Time_Registers (Target : Date_Time)
     return Time_Reg_Array
   with Post =>
     (for all I in Time_Reg_Array'Range =>
        Valid_BCD (Encode_Time_Registers'Result (I)))
     and then
       Encode_Time_Registers'Result (Natural (Reg_Seconds)) =
         To_BCD (Target.Second)
     and then
       Encode_Time_Registers'Result (Natural (Reg_Minutes)) =
         To_BCD (Target.Minute)
     and then
       Encode_Time_Registers'Result (Natural (Reg_Hours)) =
         (To_BCD (Target.Hour) and Mask_Hours_24)
     and then
       (Encode_Time_Registers'Result (Natural (Reg_Hours))
        and Bit_12_24_Mode) = 0
     and then
       Encode_Time_Registers'Result (Natural (Reg_Day)) = 16#01#
     and then
       Encode_Time_Registers'Result (Natural (Reg_Date)) =
         To_BCD (Target.Day)
     and then
       Encode_Time_Registers'Result (Natural (Reg_Month)) =
         To_BCD (Target.Month)
     and then
       (Encode_Time_Registers'Result (Natural (Reg_Month))
        and Bit_Century) = 0
     and then
       Encode_Time_Registers'Result (Natural (Reg_Year)) =
         To_BCD (Target.Year mod 100);

   procedure Decode_Time_Registers
     (Regs  : Time_Reg_Array;
      Now   : out Date_Time;
      Valid : out Boolean)
   with Post =>
     (if Valid then
        Valid_BCD (Regs (Natural (Reg_Seconds))
                   and Mask_Seconds_Minutes) and then
        Valid_BCD (Regs (Natural (Reg_Minutes))
                   and Mask_Seconds_Minutes) and then
        Valid_BCD (Regs (Natural (Reg_Hours))
                   and Mask_Hours_24) and then
        (Regs (Natural (Reg_Hours)) and Bit_12_24_Mode) = 0 and then
        Valid_BCD (Regs (Natural (Reg_Day)) and Mask_Day) and then
        From_BCD (Regs (Natural (Reg_Day)) and Mask_Day) in 1 .. 7 and then
        Valid_BCD (Regs (Natural (Reg_Date)) and Mask_Date) and then
        Valid_BCD (Regs (Natural (Reg_Month)) and Mask_Month) and then
        Valid_BCD (Regs (Natural (Reg_Year))) and then
        Now.Second = From_BCD (Regs (Natural (Reg_Seconds))
                               and Mask_Seconds_Minutes) and then
        Now.Minute = From_BCD (Regs (Natural (Reg_Minutes))
                               and Mask_Seconds_Minutes) and then
        Now.Hour = From_BCD (Regs (Natural (Reg_Hours))
                             and Mask_Hours_24) and then
        Now.Day = From_BCD (Regs (Natural (Reg_Date))
                            and Mask_Date) and then
        Now.Month = From_BCD (Regs (Natural (Reg_Month))
                              and Mask_Month) and then
        Now.Year = 2000 + From_BCD (Regs (Natural (Reg_Year))) and then
        Now.Day <= Days_In_Month (Now.Year, Now.Month)
      else
        Now = Default_Time)
     and then
       (Valid =
          (Valid_BCD (Regs (Natural (Reg_Seconds))
                      and Mask_Seconds_Minutes)
           and then
           Valid_BCD (Regs (Natural (Reg_Minutes))
                      and Mask_Seconds_Minutes)
           and then
           Valid_BCD (Regs (Natural (Reg_Hours))
                      and Mask_Hours_24)
           and then
           (Regs (Natural (Reg_Hours)) and Bit_12_24_Mode) = 0
           and then
           Valid_BCD (Regs (Natural (Reg_Day)) and Mask_Day)
           and then
           From_BCD (Regs (Natural (Reg_Day)) and Mask_Day) in 1 .. 7
           and then
           Valid_BCD (Regs (Natural (Reg_Date)) and Mask_Date)
           and then
           Valid_BCD (Regs (Natural (Reg_Month)) and Mask_Month)
           and then
           Valid_BCD (Regs (Natural (Reg_Year)))
           and then
           From_BCD (Regs (Natural (Reg_Seconds))
                     and Mask_Seconds_Minutes) <= 59
           and then
           From_BCD (Regs (Natural (Reg_Minutes))
                     and Mask_Seconds_Minutes) <= 59
           and then
           From_BCD (Regs (Natural (Reg_Hours))
                     and Mask_Hours_24) <= 23
           and then
           From_BCD (Regs (Natural (Reg_Date))
                     and Mask_Date) >= 1
           and then
           From_BCD (Regs (Natural (Reg_Month))
                     and Mask_Month) in 1 .. 12
           and then
           From_BCD (Regs (Natural (Reg_Date)) and Mask_Date) <=
             Days_In_Month
               (2000 + From_BCD (Regs (Natural (Reg_Year))),
                From_BCD (Regs (Natural (Reg_Month))
                          and Mask_Month))));

   function Has_Oscillator_Stopped (Status_Reg : U8) return Boolean
   with Post =>
     Has_Oscillator_Stopped'Result = ((Status_Reg and Bit_OSF) /= 0);

   function Clear_OSF_Bit (Status_Reg : U8) return U8
   with Post =>
     Clear_OSF_Bit'Result =
       ((Status_Reg and (not Bit_OSF)) or Mask_Alarm_Flags)
     and then (Clear_OSF_Bit'Result and Bit_OSF) = 0
     and then (Clear_OSF_Bit'Result and Mask_Alarm_Flags) =
              Mask_Alarm_Flags
     and then
       (Clear_OSF_Bit'Result and (not (Bit_OSF or Mask_Alarm_Flags))) =
       (Status_Reg and (not (Bit_OSF or Mask_Alarm_Flags)));

end DS3231_Codec;
