pragma SPARK_Mode (Off);

with DS3231_Codec; use DS3231_Codec;

--  Hardware-agnostic DS3231 driver. All bus access goes through the
--  abstract I2C_Bus interface so the driver has no HAL coupling.
package DS3231_Driver is

   type IO_Status is (Ok, Err_IO, Err_Bad_Data);

   type I2C_Bus is limited interface;

   procedure Mem_Write
     (Bus      : in out I2C_Bus;
      Reg_Addr : U8;
      Data     : Byte_Array;
      Status   : out IO_Status) is abstract;

   procedure Mem_Read
     (Bus      : in out I2C_Bus;
      Reg_Addr : U8;
      Data     : out Byte_Array;
      Status   : out IO_Status) is abstract;

   --  Read the seven time registers and decode them into Now.
   procedure Read_Time
     (Bus    : in out I2C_Bus'Class;
      Now    : out Date_Time;
      Status : out IO_Status);

   --  Write the seven time registers, then clear the OSF bit in Reg_Status
   --  while keeping A1F and A2F set in the written value.
   procedure Set_Time
     (Bus    : in out I2C_Bus'Class;
      Target : Date_Time;
      Status : out IO_Status);

   --  Read Reg_Status and report whether the oscillator stop flag is set.
   procedure Check_Oscillator_Stopped
     (Bus     : in out I2C_Bus'Class;
      Stopped : out Boolean;
      Status  : out IO_Status);

   --  Ensure 24-hour mode, converting 12-hour values, and report whether
   --  the oscillator stop flag is set.
   procedure Init
     (Bus         : in out I2C_Bus'Class;
      OSF_Tripped : out Boolean;
      Status      : out IO_Status);

end DS3231_Driver;
