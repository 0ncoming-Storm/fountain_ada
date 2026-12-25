with Ada.Text_IO; use Ada.Text_IO;
with Interfaces; use Interfaces;
with DS3231_Codec; use DS3231_Codec;
with DS3231_Driver; use DS3231_Driver;

procedure DS3231_Selftest is

   package Fake_Bus_Pkg is
      type Reg_Array is array (Natural range 0 .. 255) of U8;

      type Fake_Bus is new I2C_Bus with record
         Regs           : Reg_Array := [others => 0];
         Last_Write_Reg : U8 := 0;
         Write_Count    : Natural := 0;
         Read_Count     : Natural := 0;
         Fail_Write     : Boolean := False;
         Fail_Read      : Boolean := False;
      end record;

      overriding procedure Mem_Write
        (Bus      : in out Fake_Bus;
         Reg_Addr : U8;
         Data     : Byte_Array;
         Status   : out IO_Status);

      overriding procedure Mem_Read
        (Bus      : in out Fake_Bus;
         Reg_Addr : U8;
         Data     : out Byte_Array;
         Status   : out IO_Status);
   end Fake_Bus_Pkg;

   package body Fake_Bus_Pkg is

      overriding procedure Mem_Write
        (Bus      : in out Fake_Bus;
         Reg_Addr : U8;
         Data     : Byte_Array;
         Status   : out IO_Status)
      is
         Base : constant Natural := Natural (Reg_Addr);
      begin
         if Bus.Fail_Write then
            Status := Err_IO;
            return;
         end if;
         Bus.Write_Count := Bus.Write_Count + 1;
         Bus.Last_Write_Reg := Reg_Addr;
         for I in Data'Range loop
            declare
               Addr : constant Integer :=
                 Base + (I - Data'First);
            begin
               if Addr in 0 .. 255 then
                  Bus.Regs (Addr) := Data (I);
               end if;
            end;
         end loop;
         Status := Ok;
      end Mem_Write;

      overriding procedure Mem_Read
        (Bus      : in out Fake_Bus;
         Reg_Addr : U8;
         Data     : out Byte_Array;
         Status   : out IO_Status)
      is
         Base : constant Natural := Natural (Reg_Addr);
      begin
         Data := [others => 0];
         if Bus.Fail_Read then
            Status := Err_IO;
            return;
         end if;
         Bus.Read_Count := Bus.Read_Count + 1;
         for I in Data'Range loop
            declare
               Addr : constant Integer :=
                 Base + (I - Data'First);
            begin
               if Addr in 0 .. 255 then
                  Data (I) := Bus.Regs (Addr);
               end if;
            end;
         end loop;
         Status := Ok;
      end Mem_Read;

   end Fake_Bus_Pkg;

   use Fake_Bus_Pkg;

   procedure Check (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         Put_Line ("FAIL: " & Message);
         raise Program_Error with Message;
      end if;
   end Check;

   procedure Test_BCD is
      B : U8;
   begin
      for V in 0 .. 99 loop
         B := To_BCD (V);
         Check (Valid_BCD (B), "BCD valid");
         Check (From_BCD (B) = V, "BCD roundtrip");
      end loop;
      Check (From_BCD (16#00#) = 0, "BCD 00");
      Check (From_BCD (16#09#) = 9, "BCD 09");
      Check (From_BCD (16#23#) = 23, "BCD 23");
      Check (From_BCD (16#59#) = 59, "BCD 59");
      Check (From_BCD (16#99#) = 99, "BCD 99");
      Check (To_BCD (0) = 16#00#, "to BCD 0");
      Check (To_BCD (99) = 16#99#, "to BCD 99");
      Put_Line ("PASS BCD");
   end Test_BCD;

   procedure Test_12h_Conversion is
   begin
      --  12 AM -> 00, 12 PM -> 12.
      Check (Convert_12h_Hours (16#52#) = 16#00#, "12 AM to 00");
      Check (Convert_12h_Hours (16#72#) = 16#12#, "12 PM to 12");
      --  AM hours 1 .. 11 keep the same value.
      Check (Convert_12h_Hours (16#41#) = 16#01#, "1 AM to 01");
      Check (Convert_12h_Hours (16#51#) = 16#11#, "11 AM to 11");
      --  PM hours 1 .. 11 add 12.
      Check (Convert_12h_Hours (16#61#) = 16#13#, "1 PM to 13");
      Check (Convert_12h_Hours (16#71#) = 16#23#, "11 PM to 23");
      --  Upper bit 7 is ignored. Malformed values fall back to 00.
      Check (Convert_12h_Hours (16#D2#) = 16#00#, "bit 7 ignored");
      Check (Convert_12h_Hours (16#40#) = 16#00#, "hour 0 fallback");
      Check (Convert_12h_Hours (16#5A#) = 16#00#, "bad BCD fallback");
      Check (Convert_12h_Hours (16#7F#) = 16#00#, "bad BCD PM fallback");
      Put_Line ("PASS 12h conversion");
   end Test_12h_Conversion;

   procedure Test_Encode_Decode is
      Samples : constant array (1 .. 4) of Date_Time :=
        ((Year => 2000, Month => 1, Day => 1,
          Hour => 0, Minute => 0, Second => 0),
         (Year => 2026, Month => 12, Day => 24,
          Hour => 23, Minute => 59, Second => 59),
         (Year => 2099, Month => 12, Day => 31,
          Hour => 12, Minute => 34, Second => 56),
         (Year => 2004, Month => 2, Day => 29,
          Hour => 9, Minute => 5, Second => 7));
      Now   : Date_Time;
      Valid : Boolean := False;
   begin
      for H in 0 .. 23 loop
         declare
            Target : constant Date_Time :=
              (Year => 2026, Month => 6, Day => 15,
               Hour => H, Minute => 30, Second => 45);
            Regs : constant Time_Reg_Array :=
              Encode_Time_Registers (Target);
         begin
            Check
              ((Regs (Natural (Reg_Hours)) and Bit_12_24_Mode) = 0,
               "24h mode bit 6 clear");
            Decode_Time_Registers (Regs, Now, Valid);
            Check (Valid, "hour roundtrip valid");
            Check (Now = Target, "hour roundtrip value");
         end;
      end loop;

      for S in Samples'Range loop
         declare
            Regs : constant Time_Reg_Array :=
              Encode_Time_Registers (Samples (S));
         begin
            Decode_Time_Registers (Regs, Now, Valid);
            Check (Valid, "sample valid");
            Check (Now = Samples (S), "sample roundtrip");
         end;
      end loop;
      Put_Line ("PASS encode decode");
   end Test_Encode_Decode;

   procedure Test_Masked_Registers is
      Base  : constant Date_Time :=
        (Year => 2026, Month => 12, Day => 24,
         Hour => 10, Minute => 20, Second => 30);
      Good  : constant Time_Reg_Array :=
        Encode_Time_Registers (Base);
      Regs  : Time_Reg_Array;
      Now   : Date_Time;
      Valid : Boolean := False;
   begin
      Regs := Good;
      Regs (Natural (Reg_Seconds)) :=
        Regs (Natural (Reg_Seconds)) or 16#80#;
      Regs (Natural (Reg_Minutes)) :=
        Regs (Natural (Reg_Minutes)) or 16#80#;
      Regs (Natural (Reg_Hours)) :=
        Regs (Natural (Reg_Hours)) or 16#80#;
      Regs (Natural (Reg_Day)) :=
        Regs (Natural (Reg_Day)) or 16#80#;
      Regs (Natural (Reg_Date)) :=
        Regs (Natural (Reg_Date)) or 16#C0#;
      Regs (Natural (Reg_Month)) :=
        Regs (Natural (Reg_Month)) or Bit_Century;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (Valid, "masked bytes valid");
      Check (Now = Base, "masked bytes decoded");

      --  Century bit alone must not corrupt month decoding.
      Regs := Good;
      Regs (Natural (Reg_Month)) := 16#81#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (Valid, "century Jan valid");
      Check (Now.Month = 1 and then Now.Year = 2026,
             "century Jan decoded");

      Regs := Good;
      Regs (Natural (Reg_Month)) := 16#92#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (Valid, "century Dec valid");
      Check (Now.Month = 12 and then Now.Year = 2026,
             "century Dec decoded");

      --  Reserved upper month bits are also masked.
      Regs := Good;
      Regs (Natural (Reg_Month)) := 16#E1#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (Valid, "upper month bits masked");
      Check (Now.Month = 1, "upper month bits decoded");

      --  Weekday register uses only bits 2:0.
      Regs := Good;
      Regs (Natural (Reg_Day)) := 16#FF#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (Valid, "weekday upper bits masked");
      Check (Now = Base, "weekday upper bits decoded");
      Put_Line ("PASS masked registers");
   end Test_Masked_Registers;

   procedure Test_Rejection is
      Good  : constant Time_Reg_Array :=
        Encode_Time_Registers
          ((Year => 2026, Month => 12, Day => 24,
            Hour => 10, Minute => 20, Second => 30));
      Regs  : Time_Reg_Array;
      Now   : Date_Time;
      Valid : Boolean := True;
   begin
      Regs := [others => 16#FF#];
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "all FF invalid");
      Check (Now = Default_Time, "all FF default time");

      for I in Time_Reg_Array'Range loop
         if I /= Natural (Reg_Day) then
            Regs := Good;
            Regs (I) := 16#FF#;
            Decode_Time_Registers (Regs, Now, Valid);
            Check (not Valid, "FF byte invalid");
         end if;
      end loop;

      for I in Time_Reg_Array'Range loop
         if I /= Natural (Reg_Day) then
            Regs := Good;
            Regs (I) := 16#0A#;
            Decode_Time_Registers (Regs, Now, Valid);
            Check (not Valid, "bad low nibble invalid");
         end if;
      end loop;

      Regs := Good;
      Regs (Natural (Reg_Year)) := 16#A0#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "bad year high nibble invalid");

      Regs := Good;
      Regs (Natural (Reg_Seconds)) := 16#60#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "second 60 invalid");

      Regs := Good;
      Regs (Natural (Reg_Minutes)) := 16#60#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "minute 60 invalid");

      Regs := Good;
      Regs (Natural (Reg_Hours)) := 16#24#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "hour 24 invalid");

      Regs := Good;
      Regs (Natural (Reg_Hours)) := 16#52#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "12-hour mode invalid");

      Regs := Good;
      Regs (Natural (Reg_Day)) := 16#00#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "weekday 0 invalid");

      Regs := Good;
      Regs (Natural (Reg_Day)) := 16#08#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "weekday 8 invalid after mask");

      Regs := Good;
      Regs (Natural (Reg_Date)) := 16#00#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "day 0 invalid");

      Regs := Good;
      Regs (Natural (Reg_Date)) := 16#32#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "day 32 invalid");

      Regs := Good;
      Regs (Natural (Reg_Month)) := 16#00#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "month 0 invalid");

      Regs := Good;
      Regs (Natural (Reg_Month)) := 16#13#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "month 13 invalid");

      Regs := Good;
      Regs (Natural (Reg_Month)) := 16#80#;
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "month 0 with century invalid");

      --  Calendar validation, including leap years 2000 .. 2099.
      Regs := Good;
      Regs (Natural (Reg_Month)) := To_BCD (2);
      Regs (Natural (Reg_Date)) := To_BCD (30);
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "Feb 30 invalid");

      Regs := Good;
      Regs (Natural (Reg_Month)) := To_BCD (2);
      Regs (Natural (Reg_Date)) := To_BCD (31);
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "Feb 31 invalid");

      Regs := Good;
      Regs (Natural (Reg_Month)) := To_BCD (4);
      Regs (Natural (Reg_Date)) := To_BCD (31);
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "Apr 31 invalid");

      Regs := Good;
      Regs (Natural (Reg_Month)) := To_BCD (6);
      Regs (Natural (Reg_Date)) := To_BCD (31);
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "Jun 31 invalid");

      Regs := Good;
      Regs (Natural (Reg_Month)) := To_BCD (9);
      Regs (Natural (Reg_Date)) := To_BCD (31);
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "Sep 31 invalid");

      Regs := Good;
      Regs (Natural (Reg_Month)) := To_BCD (11);
      Regs (Natural (Reg_Date)) := To_BCD (31);
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "Nov 31 invalid");

      Regs := Good;
      Regs (Natural (Reg_Year)) := To_BCD (25);
      Regs (Natural (Reg_Month)) := To_BCD (2);
      Regs (Natural (Reg_Date)) := To_BCD (29);
      Decode_Time_Registers (Regs, Now, Valid);
      Check (not Valid, "Feb 29 2025 invalid");

      Regs := Good;
      Regs (Natural (Reg_Year)) := To_BCD (24);
      Regs (Natural (Reg_Month)) := To_BCD (2);
      Regs (Natural (Reg_Date)) := To_BCD (29);
      Decode_Time_Registers (Regs, Now, Valid);
      Check (Valid, "Feb 29 2024 valid");
      Check (Now.Year = 2024 and then Now.Month = 2
             and then Now.Day = 29,
             "Feb 29 2024 decoded");

      Regs := Good;
      Regs (Natural (Reg_Year)) := To_BCD (0);
      Regs (Natural (Reg_Month)) := To_BCD (2);
      Regs (Natural (Reg_Date)) := To_BCD (29);
      Decode_Time_Registers (Regs, Now, Valid);
      Check (Valid, "Feb 29 2000 valid");
      Check (Now.Year = 2000, "Feb 29 2000 decoded");
      Put_Line ("PASS rejection");
   end Test_Rejection;

   procedure Test_Driver is
      Bus      : Fake_Bus;
      Target   : constant Date_Time :=
        (Year => 2026, Month => 12, Day => 24,
         Hour => 23, Minute => 59, Second => 58);
      Now      : Date_Time;
      Stopped  : Boolean := True;
      Status   : IO_Status := Ok;
      Expected : constant Time_Reg_Array :=
        Encode_Time_Registers (Target);
   begin
      Bus.Regs (Natural (Reg_Status)) := 16#A5#;
      Set_Time (Bus, Target, Status);
      Check (Status = Ok, "set time status");
      for I in Time_Reg_Array'Range loop
         Check (Bus.Regs (I) = Expected (I),
                "time register written");
      end loop;
      Check (Bus.Regs (Natural (Reg_Status)) = 16#27#,
             "OSF cleared, alarm flags set");
      Check ((Bus.Regs (Natural (Reg_Status)) and 16#7C#) = 16#24#,
             "middle status bits kept");
      Check ((Bus.Regs (Natural (Reg_Status))
              and Mask_Alarm_Flags) = Mask_Alarm_Flags,
             "A1F and A2F written as 1");

      --  Clearing OSF also writes 1 to A1F/A2F when they were 0.
      Bus.Regs (Natural (Reg_Status)) := 16#A4#;
      Set_Time (Bus, Target, Status);
      Check (Status = Ok, "set time alarm zero status");
      Check (Bus.Regs (Natural (Reg_Status)) = 16#27#,
             "OSF cleared, alarm flags forced set");

      Read_Time (Bus, Now, Status);
      Check (Status = Ok, "read time status");
      Check (Now = Target, "read time value");

      Bus.Regs (Natural (Reg_Month)) :=
        Bus.Regs (Natural (Reg_Month)) or Bit_Century;
      Read_Time (Bus, Now, Status);
      Check (Status = Ok, "read century status");
      Check (Now = Target, "read century value");

      Bus.Regs (Natural (Reg_Status)) := 16#80#;
      Check_Oscillator_Stopped (Bus, Stopped, Status);
      Check (Status = Ok, "OSF read status");
      Check (Stopped, "OSF set reported");

      Bus.Regs (Natural (Reg_Status)) := 16#00#;
      Check_Oscillator_Stopped (Bus, Stopped, Status);
      Check (Status = Ok, "OSF clear read status");
      Check (not Stopped, "OSF clear reported");

      Bus.Regs (Natural (Reg_Status)) := 16#85#;
      Check_Oscillator_Stopped (Bus, Stopped, Status);
      Check (Stopped, "OSF set with low bits");

      Bus.Regs (Natural (Reg_Hours)) := 16#52#;
      Bus.Regs (Natural (Reg_Status)) := 16#80#;
      Init (Bus, Stopped, Status);
      Check (Status = Ok, "init 12 AM status");
      Check (Stopped, "init reports OSF");
      Check (Bus.Regs (Natural (Reg_Hours)) = 16#00#,
             "init converts 12 AM to 00");

      Bus.Regs (Natural (Reg_Hours)) := 16#72#;
      Bus.Regs (Natural (Reg_Status)) := 16#00#;
      Init (Bus, Stopped, Status);
      Check (Status = Ok, "init 12 PM status");
      Check (not Stopped, "init reports no OSF");
      Check (Bus.Regs (Natural (Reg_Hours)) = 16#12#,
             "init converts 12 PM to 12");

      Bus.Regs (Natural (Reg_Hours)) := 16#42#;
      Init (Bus, Stopped, Status);
      Check (Bus.Regs (Natural (Reg_Hours)) = 16#02#,
             "init converts 2 AM to 02");

      Bus.Regs (Natural (Reg_Hours)) := 16#71#;
      Init (Bus, Stopped, Status);
      Check (Bus.Regs (Natural (Reg_Hours)) = 16#23#,
             "init converts 11 PM to 23");

      Bus.Regs (Natural (Reg_Hours)) := 16#40#;
      Init (Bus, Stopped, Status);
      Check (Bus.Regs (Natural (Reg_Hours)) = 16#00#,
             "init malformed 12h to 00");

      Bus.Regs (Natural (Reg_Hours)) := 16#12#;
      Bus.Regs (Natural (Reg_Status)) := 16#00#;
      Init (Bus, Stopped, Status);
      Check (Status = Ok, "init 24h status");
      Check (not Stopped, "init 24h reports no OSF");
      Check (Bus.Regs (Natural (Reg_Hours)) = 16#12#,
             "init keeps 24h hours");

      Bus.Regs := [others => 16#FF#];
      Read_Time (Bus, Now, Status);
      Check (Status = Err_Bad_Data, "read bad data status");
      Check (Now = Default_Time, "read bad data default");

      Bus.Fail_Read := True;
      Read_Time (Bus, Now, Status);
      Check (Status = Err_IO, "read IO failure status");
      Check (Now = Default_Time, "read IO failure default");

      Bus.Fail_Read := False;
      Bus.Fail_Write := True;
      Set_Time (Bus, Target, Status);
      Check (Status = Err_IO, "write IO failure status");

      --  Read failures must leave Stopped and OSF_Tripped false.
      Bus.Fail_Write := False;
      Bus.Fail_Read := True;
      Stopped := True;
      Check_Oscillator_Stopped (Bus, Stopped, Status);
      Check (Status = Err_IO, "OSF read IO failure status");
      Check (not Stopped, "OSF read IO failure not stopped");

      Stopped := True;
      Init (Bus, Stopped, Status);
      Check (Status = Err_IO, "init read IO failure status");
      Check (not Stopped, "init read IO failure not tripped");
      Bus.Fail_Read := False;

      Put_Line ("PASS driver");
   end Test_Driver;

begin
   Test_BCD;
   Test_12h_Conversion;
   Test_Encode_Decode;
   Test_Masked_Registers;
   Test_Rejection;
   Test_Driver;
   Put_Line ("SELFTEST OK");
end DS3231_Selftest;
