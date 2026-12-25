with Ada.Text_IO; use Ada.Text_IO;
with Interfaces;
with SX1231_Codec; use SX1231_Codec;
with SX1231_Net; use SX1231_Net;
with SX1231_Net.Dedupe; use SX1231_Net.Dedupe;
with SX1231_Net.Frame_Codec; use SX1231_Net.Frame_Codec;

procedure SX1231_Net_Selftest is

   use type Interfaces.Unsigned_8;
   use type SX1231_Codec.U64;
   Broadcast_Addr : constant U8 := 16#FF#;

   procedure Check (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         Put_Line ("FAIL: " & Message);
         raise Program_Error with Message;
      end if;
   end Check;

   procedure Test_Frame_Codec is
      Empty   : constant Byte_Array (1 .. 0) := [others => 0];
      P59     : Byte_Array (1 .. Max_Net_Payload);
      Frame   : Frame_Buffer := [others => 0];
      Len     : Natural := 999;
      Enc_Ok  : Boolean := False;
      Kind    : Frame_Kind := Ack_Frame;
      Src     : U8 := 99;
      Seq     : U8 := 99;
      Out_Buf : Net_Buffer := [others => 0];
      Out_Len : Net_Length := 59;
      Dec_Ok  : Boolean := False;
      Raw     : Byte_Array (1 .. Max_Frame_Size) := [others => 0];
   begin
      --  0-byte DATA payload round-trip.
      Encode_Frame (Data_Frame, 16#02#, 16#07#, Empty, Frame, Len, Enc_Ok);
      Check (Enc_Ok, "encode empty ok");
      Check (Len = Header_Size, "encode empty len");
      Check (Frame (1) = 16#00#, "encode empty ctrl");
      Check (Frame (2) = 16#02#, "encode empty src");
      Check (Frame (3) = 16#07#, "encode empty seq");
      Check ((for all I in 4 .. Max_Frame_Size => Frame (I) = 0),
             "encode empty tail zero");

      Decode_Frame
        (Raw         => Frame (1 .. Len),
         Raw_Len     => Len,
         Kind        => Kind,
         Src         => Src,
         Seq         => Seq,
         Payload     => Out_Buf,
         Payload_Len => Out_Len,
         Decode_Ok   => Dec_Ok);
      Check (Dec_Ok, "decode empty ok");
      Check (Kind = Data_Frame and then Src = 16#02# and then Seq = 16#07#,
             "decode empty fields");
      Check (Out_Len = 0, "decode empty len");
      Check ((for all I in Out_Buf'Range => Out_Buf (I) = 0),
             "decode empty payload zero");

      --  0-byte ACK round-trip.
      Encode_Frame (Ack_Frame, 16#05#, 16#FE#, Empty, Frame, Len, Enc_Ok);
      Check (Enc_Ok, "encode ack ok");
      Check (Len = Header_Size, "encode ack len");
      Check (Frame (1) = 16#80#, "encode ack ctrl");
      Decode_Frame
        (Raw         => Frame (1 .. Len),
         Raw_Len     => Len,
         Kind        => Kind,
         Src         => Src,
         Seq         => Seq,
         Payload     => Out_Buf,
         Payload_Len => Out_Len,
         Decode_Ok   => Dec_Ok);
      Check (Dec_Ok and then Kind = Ack_Frame, "decode ack kind");
      Check (Src = 16#05# and then Seq = 16#FE#, "decode ack fields");

      --  59-byte maximum payload round-trip.
      for I in P59'Range loop
         P59 (I) := U8 (I + 16);
      end loop;
      Encode_Frame (Data_Frame, 16#11#, 16#22#, P59, Frame, Len, Enc_Ok);
      Check (Enc_Ok, "encode 59 ok");
      Check (Len = Max_Frame_Size, "encode 59 len");
      Check ((for all I in 1 .. Max_Net_Payload =>
                Frame (Header_Size + I) = P59 (I)),
             "encode 59 payload");
      Decode_Frame
        (Raw         => Frame (1 .. Len),
         Raw_Len     => Len,
         Kind        => Kind,
         Src         => Src,
         Seq         => Seq,
         Payload     => Out_Buf,
         Payload_Len => Out_Len,
         Decode_Ok   => Dec_Ok);
      Check (Dec_Ok, "decode 59 ok");
      Check (Out_Len = Max_Net_Payload, "decode 59 len");
      Check ((for all I in P59'Range => Out_Buf (I) = P59 (I)),
             "decode 59 payload");
      Check (Src = 16#11# and then Seq = 16#22#, "decode 59 fields");

      --  Rejections: too long, ACK with payload, truncated, length
      --  mismatch, and every reserved-bit class.
      declare
         P60 : Byte_Array (1 .. 60) := [others => 16#33#];
      begin
         Encode_Frame
           (Data_Frame, 1, 1, P60, Frame, Len, Enc_Ok);
         Check (not Enc_Ok and Len = 0, "encode 60 rejected");
         Check ((for all I in Frame'Range => Frame (I) = 0),
                "encode 60 frame zero");
      end;

      declare
         P1 : constant Byte_Array (1 .. 1) := [16#44#];
      begin
         Encode_Frame (Ack_Frame, 1, 1, P1, Frame, Len, Enc_Ok);
         Check (not Enc_Ok and Len = 0, "encode ACK with payload");
         Check ((for all I in Frame'Range => Frame (I) = 0),
                "encode ACK failure frame zero");
      end;

      --  Truncated lengths: 0, 1, 2 and past the arriving data.
      for Bad_Len in 0 .. Header_Size - 1 loop
         Kind := Ack_Frame;
         Src := 77;
         Seq := 77;
         Out_Buf := [others => 16#55#];
         Out_Len := 5;
         Decode_Frame
           (Raw => Raw, Raw_Len => Bad_Len,
            Kind => Kind, Src => Src, Seq => Seq,
            Payload => Out_Buf, Payload_Len => Out_Len,
            Decode_Ok => Dec_Ok);
         Check (not Dec_Ok, "decode truncated rejected");
         Check (Kind = Data_Frame and then Src = 0 and then Seq = 0
                and then Out_Len = 0, "decode truncated zero fields");
         Check ((for all I in Out_Buf'Range => Out_Buf (I) = 0),
                "decode truncated zero payload");
      end loop;

      Raw := [others => 0];
      Decode_Frame
        (Raw => Raw (1 .. 10), Raw_Len => 11,
         Kind => Kind, Src => Src, Seq => Seq,
         Payload => Out_Buf, Payload_Len => Out_Len,
         Decode_Ok => Dec_Ok);
      Check (not Dec_Ok, "decode length mismatch rejected");

      Raw := [others => 0];
      Decode_Frame
        (Raw => Raw, Raw_Len => Max_Frame_Size + 1,
         Kind => Kind, Src => Src, Seq => Seq,
         Payload => Out_Buf, Payload_Len => Out_Len,
         Decode_Ok => Dec_Ok);
      Check (not Dec_Ok, "decode over max length rejected");

      --  Reserved bit classes: every ctrl byte with bits 0 .. 6 set.
      for Ctrl in 1 .. 127 loop
         Raw := [others => 0];
         Raw (1) := U8 (Ctrl);
         Raw (2) := 16#05#;
         Raw (3) := 16#07#;
         Decode_Frame
           (Raw => Raw, Raw_Len => Header_Size,
            Kind => Kind, Src => Src, Seq => Seq,
            Payload => Out_Buf, Payload_Len => Out_Len,
            Decode_Ok => Dec_Ok);
         Check (not Dec_Ok, "decode reserved bits rejected");
         Check (Src = 0 and then Seq = 0 and then Out_Len = 0,
                "decode reserved bits zero fields");
      end loop;

      --  Kind bit plus a reserved bit must also be rejected.
      Raw := [others => 0];
      Raw (1) := 16#81#;
      Decode_Frame
        (Raw => Raw, Raw_Len => Header_Size,
         Kind => Kind, Src => Src, Seq => Seq,
         Payload => Out_Buf, Payload_Len => Out_Len,
         Decode_Ok => Dec_Ok);
      Check (not Dec_Ok, "decode kind plus reserved rejected");

      --  ACK header plus one payload byte must be rejected and zeroed.
      Raw := [others => 0];
      Raw (1) := 16#80#;
      Raw (2) := 16#05#;
      Raw (3) := 16#07#;
      Raw (4) := 16#44#;
      Kind := Ack_Frame;
      Src := 77;
      Seq := 77;
      Out_Buf := [others => 16#55#];
      Out_Len := 5;
      Decode_Frame
        (Raw => Raw, Raw_Len => Header_Size + 1,
         Kind => Kind, Src => Src, Seq => Seq,
         Payload => Out_Buf, Payload_Len => Out_Len,
         Decode_Ok => Dec_Ok);
      Check (not Dec_Ok, "decode ACK with payload rejected");
      Check (Kind = Data_Frame and then Src = 0 and then Seq = 0
             and then Out_Len = 0, "decode ACK with payload zero fields");
      Check ((for all I in Out_Buf'Range => Out_Buf (I) = 0),
             "decode ACK with payload zero payload");

      Put_Line ("PASS frame codec");
   end Test_Frame_Codec;

   procedure Test_Dedupe is
      T   : Peer_Table;
      Res : Dedupe_Result := Duplicate;

      procedure Expect
        (Src  : U8;
         Seq  : U8;
         Want : Dedupe_Result;
         Msg  : String)
      is
      begin
         Check_And_Update (T, Src, Seq, Res);
         Check (Res = Want, Msg);
         Check (Peer_Table_Invariant (T), Msg & " invariant");
      end Expect;
   begin
      Expect (1, 20, New_Frame, "dedupe first frame");
      Expect (1, 20, Duplicate, "dedupe same seq");
      Expect (1, 10, Duplicate, "dedupe inside window");
      Expect (1, 4, New_Frame, "dedupe outside window new");
      Expect (1, 200, New_Frame, "dedupe forward new");

      Expect (2, 250, New_Frame, "dedupe wrap first");
      Expect (2, 5, New_Frame, "dedupe wrap forward");
      Expect (2, 250, Duplicate, "dedupe wrap backward dup");
      Expect (2, 240, New_Frame, "dedupe wrap outside window");
      Expect (2, 230, Duplicate, "dedupe wrap inside window");

      for Peer in 3 .. 8 loop
         Expect (U8 (Peer), 1, New_Frame, "dedupe fill table");
      end loop;
      Expect (9, 1, New_Frame, "dedupe ninth peer");
      Check (T.Entries (1).Used and then T.Entries (1).Src = 9,
             "dedupe round robin evicts slot 1");
      Check (T.Next_Evict = 2, "dedupe next evict advances");
      Check (Peer_Table_Invariant (T), "dedupe full invariant");
      Expect (2, 230, Duplicate, "dedupe surviving peer still tracked");

      --  Peek and record are separate operations.
      declare
         Q : Peer_Table;
      begin
         Check (not Is_Duplicate (Q, 42, 7), "dedupe query unknown false");
         Record_Peer (Q, 42, 7);
         Check (Is_Duplicate (Q, 42, 7), "dedupe query recorded duplicate");
         Check (not Is_Duplicate (Q, 42, 20),
                "dedupe query outside window false");
         Check (Peer_Table_Invariant (Q), "dedupe query record invariant");
      end;
      Put_Line ("PASS dedupe");
   end Test_Dedupe;

   --  Deterministic fake radio medium for the link-layer scenarios.

   Max_Wire : constant := 64;

   type Wire_Frame is record
      Dest     : U8 := 0;
      Buf      : Frame_Buffer := [others => 0];
      Len      : Natural := 0;
      Rssi_dBm : Integer := -60;
   end record;

   type Wire_Array is array (1 .. Max_Wire) of Wire_Frame;

   type Medium_Type is record
      Clock         : U64 := 0;
      Queue         : Wire_Array :=
        [others => (Dest => 0, Buf => [others => 0], Len => 0,
                    Rssi_dBm => -60)];
      Queue_Count   : Natural := 0;
      Data_Attempts : Natural := 0;
      Data_On_Air   : Natural := 0;
      Ack_Attempts  : Natural := 0;
      Ack_On_Air    : Natural := 0;
      Drop_Data     : Natural := 0;
      Drop_Ack      : Natural := 0;
      Fault_Data    : Natural := 0;
      Fault_Ack     : Natural := 0;
      All_Busy      : Boolean := False;
      Last_Data     : Frame_Buffer := [others => 0];
      Last_Data_Len : Natural := 0;
   end record;

   type Medium_Access is access all Medium_Type;

   type Fake_Radio is limited new Link_Radio with record
      M    : Medium_Access := null;
      Addr : U8 := 0;
   end record;

   overriding procedure Send_Frame
     (L     : in out Fake_Radio;
      Dest  : U8;
      Frame : Byte_Array;
      St    : out Tx_Result);

   overriding procedure Recv_Frame
     (L        : in out Fake_Radio;
      Dest     : out U8;
      Frame    : out Frame_Buffer;
      Len      : out Natural;
      Rssi_dBm : out Integer;
      St       : out Rx_Result);

   overriding function Now_Ms (L : Fake_Radio) return U64;

   Shared_M : aliased Medium_Type;
   Shared_A : aliased Fake_Radio;
   Shared_B : aliased Fake_Radio;

   procedure Reset_Medium is
   begin
      Shared_M := (others => <>);
      Shared_A.M := Shared_M'Access;
      Shared_A.Addr := 1;
      Shared_B.M := Shared_M'Access;
      Shared_B.Addr := 2;
   end Reset_Medium;

   procedure Enqueue
     (M        : in out Medium_Type;
      Dest     : U8;
      Frame    : Frame_Buffer;
      Len      : Natural;
      Rssi_dBm : Integer := -60)
   is
   begin
      Check (Len <= Max_Frame_Size and then M.Queue_Count < Max_Wire,
             "medium enqueue bounds");
      M.Queue_Count := M.Queue_Count + 1;
      M.Queue (M.Queue_Count).Dest := Dest;
      M.Queue (M.Queue_Count).Buf := Frame;
      M.Queue (M.Queue_Count).Len := Len;
      M.Queue (M.Queue_Count).Rssi_dBm := Rssi_dBm;
   end Enqueue;

   procedure Pop
     (M        : in out Medium_Type;
      Addr     : U8;
      Dest     : out U8;
      Frame    : out Frame_Buffer;
      Len      : out Natural;
      Rssi_dBm : out Integer;
      Found    : out Boolean)
   is
      Index : Natural := 0;
   begin
      Dest := 0;
      Frame := [others => 0];
      Len := 0;
      Rssi_dBm := -127;
      for I in 1 .. M.Queue_Count loop
         if Index = 0
           and then (M.Queue (I).Dest = Addr
                     or else M.Queue (I).Dest = Broadcast_Addr)
         then
            Index := I;
         end if;
      end loop;
      if Index = 0 then
         Found := False;
         return;
      end if;
      Dest := M.Queue (Index).Dest;
      Frame := M.Queue (Index).Buf;
      Len := M.Queue (Index).Len;
      Rssi_dBm := M.Queue (Index).Rssi_dBm;
      if Index < M.Queue_Count then
         for J in Index .. M.Queue_Count - 1 loop
            M.Queue (J) := M.Queue (J + 1);
         end loop;
      end if;
      M.Queue_Count := M.Queue_Count - 1;
      Found := True;
   end Pop;

   procedure Medium_Send
     (M     : in out Medium_Type;
      Dest  : U8;
      Frame : Byte_Array;
      St    : out Tx_Result)
   is
      Buf    : Frame_Buffer := [others => 0];
      Len    : constant Natural := Frame'Length;
      Is_Ack : Boolean := False;
   begin
      St := Tx_Error;
      if Len = 0 or else Len > Max_Frame_Size then
         return;
      end if;
      for I in 1 .. Len loop
         Buf (I) := Frame (Frame'First + (I - 1));
      end loop;
      Is_Ack := (Buf (Header_Ctrl_Index) and Ctrl_Kind_Mask) /= 0;
      if Is_Ack then
         M.Ack_Attempts := M.Ack_Attempts + 1;
         if M.All_Busy then
            St := Tx_Channel_Busy;
            return;
         elsif M.Fault_Ack > 0 then
            M.Fault_Ack := M.Fault_Ack - 1;
            St := Tx_Fault;
            return;
         elsif M.Drop_Ack > 0 then
            M.Drop_Ack := M.Drop_Ack - 1;
            St := Tx_Sent;
            return;
         else
            Enqueue (M, Dest, Buf, Len);
            M.Ack_On_Air := M.Ack_On_Air + 1;
            St := Tx_Sent;
         end if;
      else
         M.Data_Attempts := M.Data_Attempts + 1;
         if M.All_Busy then
            St := Tx_Channel_Busy;
            return;
         elsif M.Fault_Data > 0 then
            M.Fault_Data := M.Fault_Data - 1;
            St := Tx_Fault;
            return;
         elsif M.Drop_Data > 0 then
            M.Drop_Data := M.Drop_Data - 1;
            St := Tx_Sent;
            return;
         else
            Enqueue (M, Dest, Buf, Len);
            M.Data_On_Air := M.Data_On_Air + 1;
            M.Last_Data := Buf;
            M.Last_Data_Len := Len;
            St := Tx_Sent;
         end if;
      end if;
   end Medium_Send;

   overriding procedure Send_Frame
     (L     : in out Fake_Radio;
      Dest  : U8;
      Frame : Byte_Array;
      St    : out Tx_Result)
   is
   begin
      Medium_Send (L.M.all, Dest, Frame, St);
   end Send_Frame;

   overriding procedure Recv_Frame
     (L        : in out Fake_Radio;
      Dest     : out U8;
      Frame    : out Frame_Buffer;
      Len      : out Natural;
      Rssi_dBm : out Integer;
      St       : out Rx_Result)
   is
      Found : Boolean := False;
   begin
      Pop (L.M.all, L.Addr, Dest, Frame, Len, Rssi_dBm, Found);
      if Found then
         St := Rx_Frame;
      else
         Rssi_dBm := -127;
         St := Rx_Empty;
      end if;
   end Recv_Frame;

   overriding function Now_Ms (L : Fake_Radio) return U64 is
   begin
      return L.M.all.Clock;
   end Now_Ms;

   procedure Inject
     (M        : in out Medium_Type;
      Dest     : U8;
      Kind     : Frame_Kind;
      Src      : U8;
      Seq      : U8;
      Payload  : Byte_Array;
      Rssi_dBm : Integer)
   is
      Frame  : Frame_Buffer := [others => 0];
      Len    : Natural := 0;
      Enc_Ok : Boolean := False;
   begin
      Encode_Frame (Kind, Src, Seq, Payload, Frame, Len, Enc_Ok);
      Check (Enc_Ok, "inject encode");
      Enqueue (M, Dest, Frame, Len, Rssi_dBm);
   end Inject;

   procedure Inject
     (M       : in out Medium_Type;
      Dest    : U8;
      Kind    : Frame_Kind;
      Src     : U8;
      Seq     : U8;
      Payload : Byte_Array)
   is
   begin
      Inject (M, Dest, Kind, Src, Seq, Payload, -60);
   end Inject;

   procedure Configure_Link
     (L     : in out Link;
      Node  : U8;
      Max_A : Natural := 3;
      Window : Natural := 30;
      Gap   : Natural := 5)
   is
      Cfg : constant Net_Config :=
        (Node_Addr      => Node,
         Broadcast_Addr => 16#FF#,
         Ack_Window_Ms  => Window,
         Max_Attempts   => Max_A,
         Retry_Gap_Ms   => Gap);
   begin
      L.Configure (Cfg);
   end Configure_Link;

   procedure Fetch_Expect
     (L       : in out Link;
      Src     : U8;
      Payload : Byte_Array;
      Msg     : String)
   is
      GSrc : U8 := 0;
      Buf  : Net_Buffer := [others => 0];
      GLen : Net_Length := 0;
      GRssi : Integer := 0;
      FSt  : Fetch_Status := No_Data;
   begin
      Get_Received (L, GSrc, Buf, GLen, GRssi, FSt);
      Check (FSt = Fetched, Msg & " fetched");
      Check (GSrc = Src and then GLen = Payload'Length, Msg & " header");
      Check ((for all I in 1 .. Payload'Length =>
                Buf (I) = Payload (Payload'First + (I - 1))),
             Msg & " payload");
   end Fetch_Expect;

   procedure Fetch_Empty (L : in out Link; Msg : String) is
      GSrc  : U8 := 0;
      Buf   : Net_Buffer := [others => 0];
      GLen  : Net_Length := 0;
      GRssi : Integer := 0;
      FSt   : Fetch_Status := Fetched;
   begin
      Get_Received (L, GSrc, Buf, GLen, GRssi, FSt);
      Check (FSt = No_Data, Msg & " no second payload");
      Check (GRssi = -127, Msg & " no data rssi sentinel");
   end Fetch_Empty;

   procedure Test_Clean_Delivery is
      LA    : Link;
      LB    : Link;
      Ev    : Link_Event := Nothing;
      St    : Submit_Status := Submitted;
      P     : constant Byte_Array (1 .. 5) := [65, 66, 67, 68, 69];
   begin
      Reset_Medium;
      Configure_Link (LA, 1);
      Configure_Link (LB, 2);

      Start_Send (LA, 2, P, St);
      Check (St = Submitted, "clean submitted");
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Send_Result (LA) = Pending,
             "clean send pending");
      Check (Shared_M.Data_Attempts = 1 and then Shared_M.Data_On_Air = 1
             and then Shared_M.Ack_Attempts = 0, "clean one data frame sent");

      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "clean data received");
      Check (Shared_M.Ack_Attempts = 1 and then Shared_M.Ack_On_Air = 1,
             "clean receiver one ack");
      Fetch_Expect (LB, 1, P, "clean");
      Fetch_Empty (LB, "clean");

      LA.Service (Shared_A, Ev);
      Check (Ev = Send_Completed and then Send_Result (LA) = Delivered,
             "clean delivered");
      Check (Shared_M.Data_Attempts = 1 and then Shared_M.Data_On_Air = 1
             and then Shared_M.Ack_On_Air = 1, "clean exact frame count");
      Put_Line ("PASS clean delivery");
   end Test_Clean_Delivery;

   procedure Test_Data_Drop_Once is
      LA    : Link;
      LB    : Link;
      Ev    : Link_Event := Nothing;
      St    : Submit_Status := Submitted;
      P     : constant Byte_Array (1 .. 3) := [16#11#, 16#22#, 16#33#];
   begin
      Reset_Medium;
      Configure_Link (LA, 1);
      Configure_Link (LB, 2);
      Shared_M.Drop_Data := 1;

      Start_Send (LA, 2, P, St);
      Check (St = Submitted, "drop submitted");
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Send_Result (LA) = Pending,
             "drop attempt one pending");
      Check (Shared_M.Data_Attempts = 1 and then Shared_M.Data_On_Air = 0,
             "drop attempt one lost");
      LB.Service (Shared_B, Ev);
      Check (Ev = Nothing, "drop receiver sees nothing");
      Fetch_Empty (LB, "drop");

      Shared_M.Clock := Shared_M.Clock + 31;
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Shared_M.Data_Attempts = 1,
             "drop timeout enters retry gap");
      Shared_M.Clock := Shared_M.Clock + 5;
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Shared_M.Data_Attempts = 2
             and then Shared_M.Data_On_Air = 1, "drop retry sent");

      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "drop receiver receives retry");
      Fetch_Expect (LB, 1, P, "drop");
      LA.Service (Shared_A, Ev);
      Check (Ev = Send_Completed and then Send_Result (LA) = Delivered,
             "drop delivered after two attempts");
      Check (Shared_M.Data_Attempts = 2 and then Shared_M.Data_On_Air = 1
             and then Shared_M.Ack_On_Air = 1, "drop exact counts");
      Put_Line ("PASS data drop retry");
   end Test_Data_Drop_Once;

   procedure Test_Ack_Drop_Once is
      LA    : Link;
      LB    : Link;
      Ev    : Link_Event := Nothing;
      St    : Submit_Status := Submitted;
      P     : constant Byte_Array (1 .. 2) := [16#AA#, 16#BB#];
   begin
      Reset_Medium;
      Configure_Link (LA, 1);
      Configure_Link (LB, 2);
      Shared_M.Drop_Ack := 1;

      Start_Send (LA, 2, P, St);
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Shared_M.Data_On_Air = 1, "ack drop data sent");
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "ack drop data received");
      Check (Shared_M.Ack_Attempts = 1 and then Shared_M.Ack_On_Air = 0,
             "ack drop first ack lost");
      Fetch_Expect (LB, 1, P, "ack drop");

      Shared_M.Clock := Shared_M.Clock + 31;
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing, "ack drop sender waits retry gap");
      Shared_M.Clock := Shared_M.Clock + 5;
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Shared_M.Data_On_Air = 2,
             "ack drop sender retransmits");

      LB.Service (Shared_B, Ev);
      Check (Ev = Duplicate_Dropped, "ack drop receiver duplicate");
      Check (Shared_M.Ack_Attempts = 2 and then Shared_M.Ack_On_Air = 1,
             "ack drop receiver re-acks");
      Fetch_Empty (LB, "ack drop");

      LA.Service (Shared_A, Ev);
      Check (Ev = Send_Completed and then Send_Result (LA) = Delivered,
             "ack drop sender delivered");
      Check (Shared_M.Data_Attempts = 2 and then Shared_M.Data_On_Air = 2,
             "ack drop exact data counts");
      Put_Line ("PASS ack drop duplicate");
   end Test_Ack_Drop_Once;

   procedure Test_All_Dropped is
      LA    : Link;
      Ev    : Link_Event := Nothing;
      St    : Submit_Status := Submitted;
      P     : constant Byte_Array (1 .. 1) := [16#55#];
   begin
      Reset_Medium;
      Configure_Link (LA, 1, Max_A => 3);
      Shared_M.Drop_Data := 3;

      Start_Send (LA, 2, P, St);
      Check (St = Submitted, "all dropped submitted");
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Shared_M.Data_Attempts = 1,
             "all dropped attempt one");

      for Attempt in 2 .. 3 loop
         Shared_M.Clock := Shared_M.Clock + 31;
         LA.Service (Shared_A, Ev);
         Check (Ev = Nothing, "all dropped timeout");
         Shared_M.Clock := Shared_M.Clock + 5;
         LA.Service (Shared_A, Ev);
         Check (Ev = Nothing and then Shared_M.Data_Attempts = Attempt,
                "all dropped retry attempt");
      end loop;

      Shared_M.Clock := Shared_M.Clock + 31;
      LA.Service (Shared_A, Ev);
      Check (Ev = Send_Completed and then Send_Result (LA) = No_Ack,
             "all dropped no ack result");
      Check (Shared_M.Data_Attempts = 3 and then Shared_M.Data_On_Air = 0,
             "all dropped exact max attempts");
      Put_Line ("PASS all attempts dropped");
   end Test_All_Dropped;

   procedure Test_Channel_Busy is
      LA    : Link;
      Ev    : Link_Event := Nothing;
      St    : Submit_Status := Submitted;
      P     : constant Byte_Array (1 .. 1) := [16#77#];
   begin
      Reset_Medium;
      Configure_Link (LA, 1, Max_A => 3);
      Shared_M.All_Busy := True;

      Start_Send (LA, 2, P, St);
      Check (St = Submitted, "busy submitted");
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Send_Result (LA) = Pending
             and then Shared_M.Data_Attempts = 1, "busy first attempt");
      Shared_M.Clock := Shared_M.Clock + 5;
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Shared_M.Data_Attempts = 2,
             "busy second attempt");
      Shared_M.Clock := Shared_M.Clock + 5;
      LA.Service (Shared_A, Ev);
      Check (Ev = Send_Completed and then Send_Result (LA) = Channel_Busy,
             "busy result");
      Check (Shared_M.Data_Attempts = 3 and then Shared_M.Data_On_Air = 0
             and then Shared_M.Ack_On_Air = 0, "busy zero frames on air");
      Put_Line ("PASS channel busy");
   end Test_Channel_Busy;

   procedure Test_Radio_Fault is
      LA    : Link;
      LB    : Link;
      Ev    : Link_Event := Nothing;
      St    : Submit_Status := Submitted;
      P1    : constant Byte_Array (1 .. 2) := [16#01#, 16#02#];
      P2    : constant Byte_Array (1 .. 2) := [16#03#, 16#04#];
   begin
      Reset_Medium;
      Configure_Link (LA, 1);
      Configure_Link (LB, 2);

      Start_Send (LA, 2, P1, St);
      Check (St = Submitted, "fault submitted");
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Shared_M.Data_On_Air = 1, "fault first send");
      Shared_M.Drop_Ack := 1;
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "fault receiver got data");
      Fetch_Expect (LB, 1, P1, "fault");
      Check (Shared_M.Ack_On_Air = 0, "fault ack dropped");

      Shared_M.Clock := Shared_M.Clock + 31;
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing, "fault retry gap");
      Shared_M.Clock := Shared_M.Clock + 5;
      Shared_M.Fault_Data := 1;
      LA.Service (Shared_A, Ev);
      Check (Ev = Send_Completed and then Send_Result (LA) = Err_Radio,
             "fault mid exchange error");
      Check (Shared_M.Data_Attempts = 2 and then Shared_M.Data_On_Air = 1,
             "fault second send failed");

      Start_Send (LA, 2, P2, St);
      Check (St = Err_Radio_Fault, "fault refuses send");
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Send_Result (LA) = Err_Radio,
             "fault stays in radio error");

      Reinitialize (LA);
      Check (Send_Result (LA) = Pending, "fault reinitialize clears");
      Start_Send (LA, 2, P2, St);
      Check (St = Submitted, "fault send accepted after reinitialize");
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Shared_M.Data_On_Air = 2,
             "fault recovery data sent");
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "fault recovery data received");
      Fetch_Expect (LB, 1, P2, "fault recovery");
      LA.Service (Shared_A, Ev);
      Check (Ev = Send_Completed and then Send_Result (LA) = Delivered,
             "fault recovery delivered");
      Put_Line ("PASS radio fault recover");
   end Test_Radio_Fault;

   procedure Test_Broadcast is
      LB    : Link;
      Ev    : Link_Event := Nothing;
      P     : constant Byte_Array (1 .. 4) := [16#DE#, 16#AD#, 16#BE#, 16#EF#];
      Empty : constant Byte_Array (1 .. 0) := [others => 0];
   begin
      Reset_Medium;
      Configure_Link (LB, 2);
      Inject (Shared_M, Broadcast_Addr, Data_Frame, 1, 0, P);

      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "broadcast delivered");
      Check (Shared_M.Ack_Attempts = 0 and then Shared_M.Ack_On_Air = 0
             and then Shared_M.Data_On_Air = 0, "broadcast zero ack emitted");
      Fetch_Expect (LB, 1, P, "broadcast");
      Fetch_Empty (LB, "broadcast");
      LB.Service (Shared_B, Ev);
      Check (Ev = Nothing, "broadcast idle after delivery");
      Inject (Shared_M, Broadcast_Addr, Data_Frame, 1, 0, Empty);
      LB.Service (Shared_B, Ev);
      Check (Ev = Duplicate_Dropped and then Shared_M.Ack_Attempts = 0,
             "broadcast duplicate dropped without ack");
      Fetch_Empty (LB, "broadcast duplicate");
      Put_Line ("PASS broadcast data");
   end Test_Broadcast;

   procedure Test_Wraparound is
      LA    : Link;
      LB    : Link;
      Ev    : Link_Event := Nothing;
      St    : Submit_Status := Submitted;
      P     : Byte_Array (1 .. 1) := [0];
   begin
      Reset_Medium;
      Configure_Link (LA, 1);
      Configure_Link (LB, 2);

      for Seq in 0 .. 255 loop
         P (1) := U8 (Seq);
         Start_Send (LA, 2, P, St);
         Check (St = Submitted, "wrap submitted");
         LA.Service (Shared_A, Ev);
         Check (Ev = Nothing, "wrap sent");
         Check (Shared_M.Last_Data (Header_Seq_Index) = U8 (Seq), "wrap seq");
         LB.Service (Shared_B, Ev);
         Check (Ev = Data_Received, "wrap delivered at receiver");
         Fetch_Expect (LB, 1, P, "wrap");
         LA.Service (Shared_A, Ev);
         Check (Ev = Send_Completed and then Send_Result (LA) = Delivered,
                "wrap acknowledged");
      end loop;

      --  Next sequence number wraps 255 -> 0.
      P (1) := 16#A5#;
      Start_Send (LA, 2, P, St);
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Shared_M.Last_Data (Header_Seq_Index) = 0,
             "wrap sender 255 to 0");
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "wrap frame 0 delivered");
      Fetch_Expect (LB, 1, P, "wrap");
      LA.Service (Shared_A, Ev);
      Check (Ev = Send_Completed and then Send_Result (LA) = Delivered,
             "wrap frame 0 acknowledged");

      --  A straggler with Seq 255 is now 1 behind Last_Seq 0 and must be
      --  dropped as a duplicate.
      Inject (Shared_M, 2, Data_Frame, 1, 255, P);
      LB.Service (Shared_B, Ev);
      Check (Ev = Duplicate_Dropped, "wrap duplicate 255 after 0");
      Fetch_Empty (LB, "wrap duplicate");
      Put_Line ("PASS sequence wraparound");
   end Test_Wraparound;

   procedure Test_Dedupe_Window is
      LB    : Link;
      Ev    : Link_Event := Nothing;
      P     : Byte_Array (1 .. 1) := [0];
   begin
      Reset_Medium;
      Configure_Link (LB, 2);

      P (1) := 100;
      Inject (Shared_M, 2, Data_Frame, 1, 100, P);
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "window first delivered");
      Fetch_Expect (LB, 1, P, "window");

      P (1) := 90;
      Inject (Shared_M, 2, Data_Frame, 1, 90, P);
      LB.Service (Shared_B, Ev);
      Check (Ev = Duplicate_Dropped, "window inside straggler duplicate");
      Fetch_Empty (LB, "window inside");

      P (1) := 80;
      Inject (Shared_M, 2, Data_Frame, 1, 80, P);
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "window outside old frame new");
      Fetch_Expect (LB, 1, P, "window outside");
      Put_Line ("PASS dedupe window");
   end Test_Dedupe_Window;

   procedure Test_Peer_Eviction is
      LB    : Link;
      Ev    : Link_Event := Nothing;
      P     : Byte_Array (1 .. 1) := [0];
   begin
      Reset_Medium;
      Configure_Link (LB, 2);

      for Peer in 1 .. 8 loop
         P (1) := U8 (Peer);
         Inject (Shared_M, 2, Data_Frame, U8 (Peer), 0, P);
         LB.Service (Shared_B, Ev);
         Check (Ev = Data_Received, "evict fill peer");
         Fetch_Expect (LB, U8 (Peer), P, "evict fill");
      end loop;

      P (1) := 9;
      Inject (Shared_M, 2, Data_Frame, 9, 0, P);
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "evict ninth peer");
      Fetch_Expect (LB, 9, P, "evict ninth");

      --  Peer 2 is still tracked after peer 1 was evicted.
      P (1) := 2;
      Inject (Shared_M, 2, Data_Frame, 2, 0, P);
      LB.Service (Shared_B, Ev);
      Check (Ev = Duplicate_Dropped, "evict peer 2 still duplicate");
      Fetch_Empty (LB, "evict peer 2");

      --  Peer 1 was evicted, so its old frame is new again.
      P (1) := 1;
      Inject (Shared_M, 2, Data_Frame, 1, 0, P);
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "evict peer 1 evicted is new");
      Fetch_Expect (LB, 1, P, "evict peer 1");
      Put_Line ("PASS peer eviction");
   end Test_Peer_Eviction;

   procedure Test_Late_Ack is
      LA      : Link;
      LB      : Link;
      Ev      : Link_Event := Nothing;
      St      : Submit_Status := Submitted;
      P       : constant Byte_Array (1 .. 1) := [16#42#];
      Empty   : constant Byte_Array (1 .. 0) := [others => 0];
      D_Bef   : Natural := 0;
      A_Bef   : Natural := 0;
   begin
      Reset_Medium;
      Configure_Link (LA, 1);
      Configure_Link (LB, 2);

      Start_Send (LA, 2, P, St);
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing, "late ack send");
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "late ack receive");
      Fetch_Expect (LB, 1, P, "late ack");
      LA.Service (Shared_A, Ev);
      Check (Ev = Send_Completed and then Send_Result (LA) = Delivered,
             "late ack delivered first");
      D_Bef := Shared_M.Data_Attempts;
      A_Bef := Shared_M.Ack_Attempts;

      Inject (Shared_M, 1, Ack_Frame, 2, 0, Empty);
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Send_Result (LA) = Delivered,
             "late ack ignored");
      Check (Shared_M.Data_Attempts = D_Bef and then Shared_M.Ack_Attempts = A_Bef,
             "late ack causes no sends");
      Put_Line ("PASS late ack ignored");
   end Test_Late_Ack;

   procedure Test_Rx_Ring_Fifo is
      LB : Link;
      Ev : Link_Event := Nothing;
      P1 : constant Byte_Array (1 .. 2) := [16#A1#, 16#A2#];
      P2 : constant Byte_Array (1 .. 2) := [16#B1#, 16#B2#];
      P3 : constant Byte_Array (1 .. 2) := [16#C1#, 16#C2#];
   begin
      Reset_Medium;
      Configure_Link (LB, 2);
      Inject (Shared_M, 2, Data_Frame, 1, 0, P1);
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "ring fifo recv one");
      Inject (Shared_M, 2, Data_Frame, 1, 1, P2);
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "ring fifo recv two");
      Inject (Shared_M, 2, Data_Frame, 1, 2, P3);
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "ring fifo recv three");
      Check (Shared_M.Ack_Attempts = 3, "ring fifo three acks");
      Fetch_Expect (LB, 1, P1, "ring fifo first");
      Fetch_Expect (LB, 1, P2, "ring fifo second");
      Fetch_Expect (LB, 1, P3, "ring fifo third");
      Fetch_Empty (LB, "ring fifo fourth");
      Put_Line ("PASS rx ring fifo");
   end Test_Rx_Ring_Fifo;

   procedure Test_Rx_Ring_Full is
      LB    : Link;
      Ev    : Link_Event := Nothing;
      P0    : constant Byte_Array (1 .. 1) := [16#10#];
      P1    : constant Byte_Array (1 .. 1) := [16#11#];
      P2    : constant Byte_Array (1 .. 1) := [16#12#];
      P3    : constant Byte_Array (1 .. 1) := [16#13#];
      P4    : constant Byte_Array (1 .. 1) := [16#14#];
      A_Bef : Natural := 0;
   begin
      Reset_Medium;
      Configure_Link (LB, 2);
      Inject (Shared_M, 2, Data_Frame, 1, 0, P0);
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "ring full fill zero");
      Inject (Shared_M, 2, Data_Frame, 1, 1, P1);
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "ring full fill one");
      Inject (Shared_M, 2, Data_Frame, 1, 2, P2);
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "ring full fill two");
      Inject (Shared_M, 2, Data_Frame, 1, 3, P3);
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "ring full fill three");
      Check (Shared_M.Ack_Attempts = 4, "ring full four acks");

      --  Fifth new DATA while full: no ACK, not stored, no dedupe update.
      A_Bef := Shared_M.Ack_Attempts;
      Inject (Shared_M, 2, Data_Frame, 1, 4, P4);
      LB.Service (Shared_B, Ev);
      Check (Ev = Nothing, "ring full fifth ignored event");
      Check (Shared_M.Ack_Attempts = A_Bef, "ring full fifth no ack");

      --  Duplicate of a buffered Seq still re-ACKs while full.
      Inject (Shared_M, 2, Data_Frame, 1, 1, P1);
      LB.Service (Shared_B, Ev);
      Check (Ev = Duplicate_Dropped, "ring full duplicate event");
      Check (Shared_M.Ack_Attempts = A_Bef + 1, "ring full duplicate re-acks");

      --  Free one slot, then the sender's retransmission of Seq 4 is
      --  accepted exactly once.
      Fetch_Expect (LB, 1, P0, "ring full free oldest");
      Inject (Shared_M, 2, Data_Frame, 1, 4, P4);
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "ring full retransmit accepted");
      Check (Shared_M.Ack_Attempts = A_Bef + 2, "ring full retransmit acked");
      Fetch_Expect (LB, 1, P1, "ring full keep second");
      Fetch_Expect (LB, 1, P2, "ring full keep third");
      Fetch_Expect (LB, 1, P3, "ring full keep fourth");
      Fetch_Expect (LB, 1, P4, "ring full retransmit stored");
      Fetch_Empty (LB, "ring full empty");

      --  A further duplicate of Seq 4 is dropped, not stored again.
      Inject (Shared_M, 2, Data_Frame, 1, 4, P4);
      LB.Service (Shared_B, Ev);
      Check (Ev = Duplicate_Dropped, "ring full late duplicate dropped");
      Fetch_Empty (LB, "ring full late duplicate");
      Put_Line ("PASS rx ring full");
   end Test_Rx_Ring_Full;

   procedure Test_Busy_Submit is
      LA : Link;
      Ev : Link_Event := Nothing;
      St : Submit_Status := Submitted;
      P  : constant Byte_Array (1 .. 1) := [16#21#];
   begin
      Reset_Medium;
      Configure_Link (LA, 1);
      Start_Send (LA, 2, P, St);
      Check (St = Submitted, "busy submit first");
      Start_Send (LA, 2, P, St);
      Check (St = Err_Busy, "busy submit second busy");
      LA.Service (Shared_A, Ev);
      Check (Shared_M.Data_Attempts = 1, "busy submit one in flight");
      Put_Line ("PASS busy submit");
   end Test_Busy_Submit;

   procedure Test_Too_Long is
      LA  : Link;
      Ev  : Link_Event := Nothing;
      St  : Submit_Status := Submitted;
      P60 : Byte_Array (1 .. 60) := [others => 16#5A#];
      P   : constant Byte_Array (1 .. 1) := [16#2A#];
   begin
      Reset_Medium;
      Configure_Link (LA, 1);
      Start_Send (LA, 2, P60, St);
      Check (St = Err_Too_Long, "too long rejected");
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Shared_M.Data_Attempts = 0,
             "too long nothing queued");
      Start_Send (LA, 2, P, St);
      Check (St = Submitted, "too long valid accepted");
      Put_Line ("PASS too long");
   end Test_Too_Long;

   procedure Test_Wrong_Dest is
      LB : Link;
      Ev : Link_Event := Nothing;
      P  : constant Byte_Array (1 .. 2) := [16#31#, 16#32#];
   begin
      Reset_Medium;
      Configure_Link (LB, 2);
      Inject (Shared_M, 3, Data_Frame, 1, 0, P);
      LB.Service (Shared_B, Ev);
      Check (Ev = Nothing, "wrong dest ignored event");
      Check (Shared_M.Ack_Attempts = 0 and then Shared_M.Ack_On_Air = 0,
             "wrong dest no ack");
      Fetch_Empty (LB, "wrong dest");
      Put_Line ("PASS wrong dest");
   end Test_Wrong_Dest;

   procedure Test_Wrong_Ack is
      LA    : Link;
      LB    : Link;
      Ev    : Link_Event := Nothing;
      St    : Submit_Status := Submitted;
      P     : constant Byte_Array (1 .. 1) := [16#41#];
      Empty : constant Byte_Array (1 .. 0) := [others => 0];
      D_Bef : Natural := 0;
   begin
      Reset_Medium;
      Configure_Link (LA, 1);
      Configure_Link (LB, 2);
      Start_Send (LA, 2, P, St);
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Shared_M.Data_On_Air = 1,
             "wrong ack data sent");
      D_Bef := Shared_M.Data_Attempts;

      --  ACK addressed to us but with wrong Src is ignored.
      Inject (Shared_M, 1, Ack_Frame, 3, 0, Empty);
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Send_Result (LA) = Pending,
             "wrong ack src ignored");

      --  ACK from the right peer with wrong Seq is ignored.
      Inject (Shared_M, 1, Ack_Frame, 2, 1, Empty);
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Send_Result (LA) = Pending,
             "wrong ack seq ignored");
      Check (Shared_M.Data_Attempts = D_Bef and then Shared_M.Data_On_Air = 1,
             "wrong ack no retransmit");

      --  The correct ACK completes the send normally.
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "wrong ack peer received data");
      LA.Service (Shared_A, Ev);
      Check (Ev = Send_Completed and then Send_Result (LA) = Delivered,
             "wrong ack correct ack delivers");
      Fetch_Expect (LB, 1, P, "wrong ack");
      Put_Line ("PASS wrong ack src and seq");
   end Test_Wrong_Ack;

   procedure Test_Rssi_Association is
      LB    : Link;
      Ev    : Link_Event := Nothing;
      P0    : constant Byte_Array (1 .. 2) := [16#50#, 16#00#];
      P1    : constant Byte_Array (1 .. 2) := [16#51#, 16#01#];
      Src   : U8 := 0;
      Buf   : Net_Buffer := [others => 0];
      Len   : Net_Length := 0;
      Rssi  : Integer := 0;
      FSt   : Fetch_Status := No_Data;
   begin
      Reset_Medium;
      Configure_Link (LB, 2);
      Inject (Shared_M, 2, Data_Frame, 1, 0, P0, Rssi_dBm => -52);
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "rssi recv zero");
      Inject (Shared_M, 2, Data_Frame, 1, 1, P1, Rssi_dBm => -71);
      LB.Service (Shared_B, Ev);
      Check (Ev = Data_Received, "rssi recv one");

      Get_Received (LB, Src, Buf, Len, Rssi, FSt);
      Check (FSt = Fetched, "rssi fetch zero");
      Check (Len = 2 and then Buf (1) = 16#50# and then Buf (2) = 16#00#,
             "rssi zero payload");
      Check (Rssi = -52, "rssi zero matches own frame");

      Get_Received (LB, Src, Buf, Len, Rssi, FSt);
      Check (FSt = Fetched, "rssi fetch one");
      Check (Len = 2 and then Buf (1) = 16#51# and then Buf (2) = 16#01#,
             "rssi one payload");
      Check (Rssi = -71, "rssi one matches own frame");

      Get_Received (LB, Src, Buf, Len, Rssi, FSt);
      Check (FSt = No_Data, "rssi fetch empty");
      Check (Rssi = -127, "rssi no data sentinel");
      Check (Src = 0 and then Len = 0, "rssi no data zero fields");
      Check ((for all I in Buf'Range => Buf (I) = 0),
             "rssi no data zero payload");
      Put_Line ("PASS rssi association");
   end Test_Rssi_Association;

   procedure Test_Mixed_Busy is
      LA : Link;
      Ev : Link_Event := Nothing;
      St : Submit_Status := Submitted;
      P  : constant Byte_Array (1 .. 1) := [16#51#];
   begin
      Reset_Medium;
      Configure_Link (LA, 1, Max_A => 3);
      Shared_M.All_Busy := True;
      Start_Send (LA, 2, P, St);
      Check (St = Submitted, "mixed busy submitted");
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Send_Result (LA) = Pending
             and then Shared_M.Data_Attempts = 1
             and then Shared_M.Data_On_Air = 0, "mixed first attempt busy");
      Shared_M.All_Busy := False;
      Shared_M.Clock := Shared_M.Clock + 5;
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Shared_M.Data_Attempts = 2
             and then Shared_M.Data_On_Air = 1, "mixed second attempt sent");
      Shared_M.Clock := Shared_M.Clock + 31;
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing, "mixed timeout enters retry gap");
      Shared_M.Clock := Shared_M.Clock + 5;
      LA.Service (Shared_A, Ev);
      Check (Ev = Nothing and then Shared_M.Data_Attempts = 3
             and then Shared_M.Data_On_Air = 2, "mixed third attempt sent");
      Shared_M.Clock := Shared_M.Clock + 31;
      LA.Service (Shared_A, Ev);
      Check (Ev = Send_Completed and then Send_Result (LA) = No_Ack,
             "mixed result no ack");
      Check (Shared_M.Data_Attempts = 3 and then Shared_M.Data_On_Air = 2,
             "mixed exact attempts");
      Put_Line ("PASS mixed busy and sent");
   end Test_Mixed_Busy;

begin
   Test_Frame_Codec;
   Test_Dedupe;
   Test_Clean_Delivery;
   Test_Data_Drop_Once;
   Test_Ack_Drop_Once;
   Test_All_Dropped;
   Test_Channel_Busy;
   Test_Radio_Fault;
   Test_Broadcast;
   Test_Wraparound;
   Test_Dedupe_Window;
   Test_Peer_Eviction;
   Test_Late_Ack;
   Test_Rx_Ring_Fifo;
   Test_Rx_Ring_Full;
   Test_Busy_Submit;
   Test_Too_Long;
   Test_Wrong_Dest;
   Test_Wrong_Ack;
   Test_Mixed_Busy;
   Test_Rssi_Association;
   Put_Line ("SELFTEST OK");
end SX1231_Net_Selftest;
