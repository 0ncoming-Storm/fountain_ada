pragma SPARK_Mode (On);

with SX1231_Driver; use SX1231_Driver;

package body SX1231_Net.SX1231_Link is

   use type System.Address;

   --  Raw address-to-pointer conversion and SX1231 driver calls live in
   --  this small SPARK_Mode Off glue. SPARK forbids storing an access-to-
   --  variable in a tagged extension, so the adapter stores the bus
   --  address as a scalar and hands it to the glue. The glue is part of
   --  the trusted computing base, like the RP2040 bus adapters.
   package Glue is
      procedure Addr_Of
        (Bus  : in out SX1231_Driver.Radio_Bus'Class;
         Addr : out System.Address)
      with Global => null;

      procedure Init
        (R      : in out Radio;
         Addr   : System.Address;
         Config : Radio_Config;
         Status : out Status_Code)
      with Global => null;

      procedure Tx
        (R      : in out Radio;
         Addr   : System.Address;
         Dest   : U8;
         Frame  : Byte_Array;
         Status : out Status_Code)
      with Global => null;

      procedure Rx
        (R       : in out Radio;
         Addr    : System.Address;
         Dest    : out U8;
         Payload : out FIFO_Buffer;
         Len     : out Payload_Length;
         Status  : out Status_Code)
      with Global => null;

      function Now (Addr : System.Address) return U64
      with Global => null;
   end Glue;

   procedure Attach
     (L   : in out Adapter;
      Bus : in out SX1231_Driver.Radio_Bus'Class)
   is
   begin
      Glue.Addr_Of (Bus, L.Bus_Addr);
   end Attach;

   procedure Initialize
     (L      : in out Adapter;
      Config : SX1231_Driver.Radio_Config;
      Status : out SX1231_Driver.Status_Code)
   is
   begin
      if L.Bus_Addr = System.Null_Address then
         Status := Status_Code'(Err_SPI_Fault);
      else
         Glue.Init (L.Radio, L.Bus_Addr, Config, Status);
      end if;
   end Initialize;

   overriding procedure Send_Frame
     (L     : in out Adapter;
      Dest  : U8;
      Frame : Byte_Array;
      St    : out Tx_Result)
   is
      Temp : Byte_Array (1 .. Max_Plain_Payload) := [others => 0];
      Stat : Status_Code := Status_Code'(Ok);
   begin
      St := Tx_Error;
      if L.Bus_Addr = System.Null_Address
        or else Frame'Length = 0
        or else Frame'Length > Max_Plain_Payload
      then
         return;
      end if;

      for K in 1 .. Frame'Length loop
         pragma Loop_Invariant
           (for all J in 1 .. K - 1 =>
              Temp (J) = Frame (Frame'First + (J - 1)));
         pragma Loop_Variant (Increases => K);
         Temp (K) := Frame (Frame'First + (K - 1));
      end loop;

      Glue.Tx
        (L.Radio, L.Bus_Addr, Dest, Temp (1 .. Frame'Length), Stat);

      if SX1231_Driver.Current_Mode (L.Radio) = Unknown
        or else Stat = Status_Code'(Err_SPI_Fault)
      then
         St := Tx_Fault;
      elsif Stat = Status_Code'(Ok) then
         St := Tx_Sent;
      elsif Stat = Status_Code'(Err_Channel_Busy) then
         St := Tx_Channel_Busy;
      else
         St := Tx_Error;
      end if;
   end Send_Frame;

   overriding procedure Recv_Frame
     (L        : in out Adapter;
      Dest     : out U8;
      Frame    : out Frame_Buffer;
      Len      : out Natural;
      Rssi_dBm : out Integer;
      St       : out Rx_Result)
   is
      D    : U8 := 0;
      P    : FIFO_Buffer := [others => 0];
      PL   : Payload_Length := 0;
      Stat : Status_Code := Status_Code'(Ok);
      Mode : Operating_Mode;
   begin
      Dest := 0;
      Frame := [others => 0];
      Len := 0;
      Rssi_dBm := -127;
      St := Rx_Empty;

      if L.Bus_Addr = System.Null_Address then
         St := Rx_Fault;
         return;
      end if;

      Mode := SX1231_Driver.Current_Mode (L.Radio);
      if Mode = Unknown or else Mode = TX then
         St := Rx_Fault;
         return;
      end if;

      Glue.Rx (L.Radio, L.Bus_Addr, D, P, PL, Stat);

      if Stat = Status_Code'(Ok) then
         Dest := D;
         Len := Natural (PL);
         Rssi_dBm := SX1231_Driver.Last_RSSI_dBm (L.Radio);
         for K in 1 .. Natural (PL) loop
            pragma Loop_Invariant
              (for all J in 1 .. K - 1 => Frame (J) = P (J));
            pragma Loop_Variant (Increases => K);
            Frame (K) := P (K);
         end loop;
         St := Rx_Frame;
      elsif Stat = Status_Code'(Err_SPI_Fault)
        or else SX1231_Driver.Current_Mode (L.Radio) = Unknown
      then
         St := Rx_Fault;
      else
         St := Rx_Empty;
      end if;
   end Recv_Frame;

   overriding function Now_Ms (L : Adapter) return U64 is
   begin
      if L.Bus_Addr = System.Null_Address then
         return 0;
      end if;
      return Glue.Now (L.Bus_Addr);
   end Now_Ms;

   package body Glue with SPARK_Mode => Off is

      --  The RP2040 light runtime has an Ada.Tags stub without
      --  Base_Address, which GNAT needs to expand 'Address on a
      --  class-wide object. Take the pointer from 'Unchecked_Access and
      --  convert the access value directly instead.
      type Bus_Access is access all SX1231_Driver.Radio_Bus'Class;
      function To_Address is new Ada.Unchecked_Conversion
        (Bus_Access, System.Address);

      procedure Addr_Of
        (Bus  : in out SX1231_Driver.Radio_Bus'Class;
         Addr : out System.Address)
      is
      begin
         Addr := To_Address (Bus'Unchecked_Access);
      end Addr_Of;

      procedure Init
        (R      : in out Radio;
         Addr   : System.Address;
         Config : Radio_Config;
         Status : out Status_Code)
      is
      begin
         SX1231_Driver.Initialize
           (R, Conv_Pkg.Conv (Addr).all, Config, Status);
      end Init;

      procedure Tx
        (R      : in out Radio;
         Addr   : System.Address;
         Dest   : U8;
         Frame  : Byte_Array;
         Status : out Status_Code)
      is
      begin
         SX1231_Driver.Transmit
           (R, Conv_Pkg.Conv (Addr).all, Dest, Frame, Status);
      end Tx;

      procedure Rx
        (R       : in out Radio;
         Addr    : System.Address;
         Dest    : out U8;
         Payload : out FIFO_Buffer;
         Len     : out Payload_Length;
         Status  : out Status_Code)
      is
      begin
         SX1231_Driver.Receive
           (R, Conv_Pkg.Conv (Addr).all, Dest, Payload, Len, Status);
      end Rx;

      function Now (Addr : System.Address) return U64 is
      begin
         return SX1231_Driver.Now_Ms (Conv_Pkg.Conv (Addr).all);
      end Now;

   end Glue;

end SX1231_Net.SX1231_Link;
