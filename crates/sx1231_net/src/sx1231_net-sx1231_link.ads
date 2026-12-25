pragma SPARK_Mode (On);

with Ada.Unchecked_Conversion;
with System;
with SX1231_Driver;

package SX1231_Net.SX1231_Link is
   pragma Elaborate_Body;

   --  Raw pointer conversion stays in this SPARK_Mode Off subpackage so
   --  the adapter body has no generic instantiation before its primitive
   --  bodies (GNAT early call region check, E0003).
   package Conv_Pkg with SPARK_Mode => Off is
      type Bus_Ptr is access all SX1231_Driver.Radio_Bus'Class;
      function Conv is new Ada.Unchecked_Conversion
        (System.Address, Bus_Ptr);
   end Conv_Pkg;

   --  Adapter from Link_Radio to SX1231_Driver.Radio. This is the only
   --  unit of sx1231_net that depends on the sx1231 driver package.
   --  The full view is public because a private extension of a limited
   --  interface also triggers the E0003 early call region check.
   type Adapter is limited new Link_Radio with record
      Bus_Addr : System.Address := System.Null_Address;
      Radio    : SX1231_Driver.Radio;
   end record;

   --  Bind the adapter to a radio bus. Must be called before Initialize.
   --  The bus object must outlive the adapter; detach is not supported.
   procedure Attach
     (L   : in out Adapter;
      Bus : in out SX1231_Driver.Radio_Bus'Class)
   with Global => null;

   procedure Initialize
     (L      : in out Adapter;
      Config : SX1231_Driver.Radio_Config;
      Status : out SX1231_Driver.Status_Code)
   with Global => null;

   overriding procedure Send_Frame
     (L     : in out Adapter;
      Dest  : U8;
      Frame : Byte_Array;
      St    : out Tx_Result)
   with Global => null;

   overriding procedure Recv_Frame
     (L        : in out Adapter;
      Dest     : out U8;
      Frame    : out Frame_Buffer;
      Len      : out Natural;
      Rssi_dBm : out Integer;
      St       : out Rx_Result)
   with Global => null;

   overriding function Now_Ms (L : Adapter) return U64
   with Global => null;

end SX1231_Net.SX1231_Link;
