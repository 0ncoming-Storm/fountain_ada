pragma SPARK_Mode (Off);

with Interfaces;

package body DS3231_Driver is

   use type Interfaces.Unsigned_8;

   procedure Read_Time
     (Bus    : in out I2C_Bus'Class;
      Now    : out Date_Time;
      Status : out IO_Status)
   is
      Regs  : Time_Reg_Array := [others => 0];
      Valid : Boolean := False;
      St    : IO_Status := Ok;
   begin
      Now := Default_Time;
      Bus.Mem_Read (Reg_Seconds, Regs, St);
      if St /= Ok then
         Status := Err_IO;
         return;
      end if;

      Decode_Time_Registers (Regs, Now, Valid);
      if Valid then
         Status := Ok;
      else
         Now := Default_Time;
         Status := Err_Bad_Data;
      end if;
   end Read_Time;

   procedure Set_Time
     (Bus    : in out I2C_Bus'Class;
      Target : Date_Time;
      Status : out IO_Status)
   is
      Regs         : Time_Reg_Array := [others => 0];
      Status_Read  : Byte_Array (0 .. 0) := [others => 0];
      Status_Write : Byte_Array (0 .. 0) := [others => 0];
      St           : IO_Status := Ok;
   begin
      Regs := Encode_Time_Registers (Target);
      Bus.Mem_Write (Reg_Seconds, Regs, St);
      if St /= Ok then
         Status := Err_IO;
         return;
      end if;

      Bus.Mem_Read (Reg_Status, Status_Read, St);
      if St /= Ok then
         Status := Err_IO;
         return;
      end if;

      Status_Write (0) := Clear_OSF_Bit (Status_Read (0));
      Bus.Mem_Write (Reg_Status, Status_Write, St);
      if St /= Ok then
         Status := Err_IO;
         return;
      end if;

      Status := Ok;
   end Set_Time;

   procedure Check_Oscillator_Stopped
     (Bus     : in out I2C_Bus'Class;
      Stopped : out Boolean;
      Status  : out IO_Status)
   is
      Buf : Byte_Array (0 .. 0) := [others => 0];
      St  : IO_Status := Ok;
   begin
      Stopped := False;
      Bus.Mem_Read (Reg_Status, Buf, St);
      if St /= Ok then
         Status := Err_IO;
         return;
      end if;

      Stopped := Has_Oscillator_Stopped (Buf (0));
      Status := Ok;
   end Check_Oscillator_Stopped;

   procedure Init
     (Bus         : in out I2C_Bus'Class;
      OSF_Tripped : out Boolean;
      Status      : out IO_Status)
   is
      Hours : Byte_Array (0 .. 0) := [others => 0];
      St    : IO_Status := Ok;
   begin
      OSF_Tripped := False;
      Bus.Mem_Read (Reg_Hours, Hours, St);
      if St /= Ok then
         Status := Err_IO;
         return;
      end if;

      if (Hours (0) and Bit_12_24_Mode) /= 0 then
         Hours (0) := Convert_12h_Hours (Hours (0));
         Bus.Mem_Write (Reg_Hours, Hours, St);
         if St /= Ok then
            Status := Err_IO;
            return;
         end if;
      end if;

      Check_Oscillator_Stopped (Bus, OSF_Tripped, Status);
   end Init;

end DS3231_Driver;
