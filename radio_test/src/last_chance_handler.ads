with RP2040_I2C_Writer;
with SH1107_Driver;
with System;

package Last_Chance_Handler is

   type Display_Access is access all SH1107_Driver.Display;
   type Port_Access is access all RP2040_I2C_Writer.RP2040_Writer;

   procedure Set_Display
     (Display : Display_Access;
      Port    : Port_Access);

   procedure Last_Chance_Handler
     (Source_Location : System.Address;
      Line            : Integer)
   with Export,
        Convention    => C,
        External_Name => "__gnat_last_chance_handler",
        No_Return;

end Last_Chance_Handler;
