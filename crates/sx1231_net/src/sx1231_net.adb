pragma SPARK_Mode (On);

with SX1231_Net.Dedupe;
with SX1231_Net.Frame_Codec;

package body SX1231_Net is

   use type U64;
   use type Frame_Codec.Frame_Kind;

   Max_Drain_Per_Service : constant := 8;

   function Outstanding_Sends (L : Link) return Natural is
     (if L.State in Waiting_Ack | Retry_Gap then 1 else 0);

   function Rx_Ring_Invariant (L : Link) return Boolean is
     (L.Rx_Count <= Max_Rx_Buffered
      and then L.Rx_Head in Rx_Slot_Index'Range
      and then L.Rx_Tail in Rx_Slot_Index'Range
      and then L.Rx_Tail =
        Rx_Slot_Of (L.Rx_Head, Rx_Count_Offset (L.Rx_Count))
      and then
        (if L.Rx_Count > 0
         then L.Rx_Slots (Rx_Slot_Of (L.Rx_Head, 0)).Valid
         else not L.Rx_Slots (Rx_Slot_Of (L.Rx_Head, 0)).Valid)
      and then
        (if L.Rx_Count > 1
         then L.Rx_Slots (Rx_Slot_Of (L.Rx_Head, 1)).Valid
         else not L.Rx_Slots (Rx_Slot_Of (L.Rx_Head, 1)).Valid)
      and then
        (if L.Rx_Count > 2
         then L.Rx_Slots (Rx_Slot_Of (L.Rx_Head, 2)).Valid
         else not L.Rx_Slots (Rx_Slot_Of (L.Rx_Head, 2)).Valid)
      and then
        (if L.Rx_Count > 3
         then L.Rx_Slots (Rx_Slot_Of (L.Rx_Head, 3)).Valid
         else not L.Rx_Slots (Rx_Slot_Of (L.Rx_Head, 3)).Valid));

   function Link_Invariant (L : Link) return Boolean is
     (Outstanding_Sends (L) <= 1
      and then L.Attempts <= L.Cfg.Max_Attempts
      and then L.Busy_Count <= L.Attempts
      and then
        (if L.Attempt_Pending then
           L.Attempts < L.Cfg.Max_Attempts
           and then L.State in Waiting_Ack | Retry_Gap
         else True)
      and then
        (if L.Faulted then
           not L.Attempt_Pending
           and then L.State in Idle | Delivered | Failed
         else True)
      and then Peer_Table_Invariant (L.Peers)
      and then Rx_Ring_Invariant (L));

   procedure Configure (L : in out Link; Config : Net_Config) is
   begin
      L.Cfg := Config;
      L.State := Idle;
      L.Result := Pending;
      L.Tx_Dest := 0;
      L.Tx_Seq := 0;
      L.Next_Seq := 0;
      L.Tx_Payload := [others => 0];
      L.Tx_Len := 0;
      L.Attempts := 0;
      L.Busy_Count := 0;
      L.Attempt_Pending := False;
      L.Sent_At := 0;
      L.Gap_Started := 0;
      L.Faulted := False;
      L.Peers := (others => <>);
      L.Rx_Head := 1;
      L.Rx_Tail := 1;
      L.Rx_Count := 0;
      L.Rx_Slots :=
        [others => (Valid => False, Src => 0, Len => 0,
                    Rssi_dBm => -127, Payload => [others => 0])];
      L.Data_Pending := False;
      L.Dup_Pending := False;
      L.Complete_Pending := False;
   end Configure;

   procedure Start_Send
     (L       : in out Link;
      Dest    : U8;
      Payload : Byte_Array;
      St      : out Submit_Status)
   is
   begin
      if L.Faulted then
         St := Err_Radio_Fault;
      elsif L.State in Waiting_Ack | Retry_Gap then
         St := Err_Busy;
      elsif Payload'Length > Max_Net_Payload then
         St := Err_Too_Long;
      else
         St := Submitted;
         L.Tx_Payload := [others => 0];
         for K in 1 .. Payload'Length loop
            pragma Loop_Invariant
              (for all J in 1 .. K - 1 =>
                 L.Tx_Payload (J) = Payload (Payload'First + (J - 1)));
            pragma Loop_Variant (Increases => K);
            L.Tx_Payload (K) := Payload (Payload'First + (K - 1));
         end loop;
         L.Tx_Len := Payload'Length;
         L.Tx_Dest := Dest;
         L.Tx_Seq := L.Next_Seq;
         L.Next_Seq := L.Next_Seq + 1;
         L.Attempts := 0;
         L.Busy_Count := 0;
         L.Attempt_Pending := True;
         L.State := Waiting_Ack;
         L.Result := Pending;
         L.Complete_Pending := False;
      end if;
      pragma Assert (L.Attempts <= L.Cfg.Max_Attempts);
      pragma Assert (L.Busy_Count <= L.Attempts);
   end Start_Send;

   procedure Enter_Fault (L : in out Link)
   with Pre => Link_Invariant (L),
        Post =>
          Link_Invariant (L)
          and then L.Faulted
          and then L.Result = Err_Radio
          and then Outstanding_Sends (L) = 0
          and then not L.Attempt_Pending
   is
   begin
      L.Faulted := True;
      if L.State in Waiting_Ack | Retry_Gap then
         L.State := Failed;
         L.Complete_Pending := True;
      end if;
      L.Attempt_Pending := False;
      L.Result := Err_Radio;
   end Enter_Fault;

   procedure Encode_Data
     (L      : Link;
      Frame  : out Frame_Buffer;
      Len    : out Natural;
      Enc_Ok : out Boolean)
   with Post =>
          Enc_Ok
          and then Len = Header_Size + L.Tx_Len
          and then Len <= Max_Frame_Size,
        Global => null
   is
   begin
      Frame_Codec.Encode_Frame
        (Kind    => Frame_Codec.Data_Frame,
         Src     => L.Cfg.Node_Addr,
         Seq     => L.Tx_Seq,
         Payload => L.Tx_Payload (1 .. L.Tx_Len),
         Frame   => Frame,
         Len     => Len,
         Enc_Ok  => Enc_Ok);
   end Encode_Data;

   procedure Encode_Ack
     (Node_Addr : U8;
      Seq       : U8;
      Frame     : out Frame_Buffer;
      Len       : out Natural)
   with Post => Len = Header_Size,
        Global => null
   is
      Empty  : constant Byte_Array (1 .. 0) := [others => 0];
      Enc_Ok : Boolean := False;
   begin
      Frame_Codec.Encode_Frame
        (Kind    => Frame_Codec.Ack_Frame,
         Src     => Node_Addr,
         Seq     => Seq,
         Payload => Empty,
         Frame   => Frame,
         Len     => Len,
         Enc_Ok  => Enc_Ok);
      pragma Assert (Enc_Ok);
   end Encode_Ack;

   procedure Decode_Incoming
     (Raw         : Frame_Buffer;
      Raw_Len     : Natural;
      Kind        : out Frame_Codec.Frame_Kind;
      Src         : out U8;
      Seq         : out U8;
      Payload     : out Net_Buffer;
      Payload_Len : out Net_Length;
      Decode_Ok   : out Boolean)
   with Pre => Raw_Len <= Max_Frame_Size,
        Global => null
   is
   begin
      Frame_Codec.Decode_Frame
        (Raw         => Raw,
         Raw_Len     => Raw_Len,
         Kind        => Kind,
         Src         => Src,
         Seq         => Seq,
         Payload     => Payload,
         Payload_Len => Payload_Len,
         Decode_Ok   => Decode_Ok);
   end Decode_Incoming;

   procedure Append_Rx
     (L        : in out Link;
      Src      : U8;
      Len      : Net_Length;
      Payload  : Net_Buffer;
      Rssi_dBm : Integer)
   with Pre => Link_Invariant (L)
     and then L.Rx_Count < Max_Rx_Buffered,
        Post =>
          Link_Invariant (L)
          and then L.Rx_Slots (L.Rx_Head).Rssi_dBm
                     = (if L.Rx_Count = 1
                        then Rssi_dBm
                        else L.Rx_Slots (L.Rx_Head).Rssi_dBm)
   is
      Idx : constant Rx_Slot_Index := L.Rx_Tail;
   begin
      L.Rx_Slots (Idx) :=
        (Valid => True, Src => Src, Len => Len,
         Rssi_dBm => Rssi_dBm, Payload => Payload);
      L.Rx_Count := L.Rx_Count + 1;
      L.Rx_Tail := Next_Rx_Slot (L.Rx_Tail);
   end Append_Rx;

   procedure Dequeue_Rx
     (L        : in out Link;
      Src      : out U8;
      Payload  : out Net_Buffer;
      Len      : out Net_Length;
      Rssi_dBm : out Integer)
   with Pre => Link_Invariant (L) and then L.Rx_Count > 0,
        Post =>
          Link_Invariant (L)
          and then L.Rx_Count = L.Rx_Count'Old - 1
   is
      Idx : constant Rx_Slot_Index := L.Rx_Head;
   begin
      Src := L.Rx_Slots (Idx).Src;
      Len := L.Rx_Slots (Idx).Len;
      Rssi_dBm := L.Rx_Slots (Idx).Rssi_dBm;
      Payload := [others => 0];
      for K in 1 .. L.Rx_Slots (Idx).Len loop
         pragma Loop_Invariant
           (for all J in 1 .. K - 1 =>
              Payload (J) = L.Rx_Slots (Idx).Payload (J));
         pragma Loop_Variant (Increases => K);
         Payload (K) := L.Rx_Slots (Idx).Payload (K);
      end loop;
      L.Rx_Slots (Idx) :=
        (Valid => False, Src => 0, Len => 0,
         Rssi_dBm => -127, Payload => [others => 0]);
      L.Rx_Count := L.Rx_Count - 1;
      L.Rx_Head := Next_Rx_Slot (L.Rx_Head);
   end Dequeue_Rx;

   procedure Service
     (L     : in out Link;
      Radio : in out Link_Radio'Class;
      Event : out Link_Event)
   is
      Now          : U64 := 0;
      Frame        : Frame_Buffer := [others => 0];
      Frame_Len    : Natural := 0;
      Enc_Ok       : Boolean := False;
      Tx_St        : Tx_Result := Tx_Error;
      Dest         : U8 := 0;
      Rx_Len       : Natural := 0;
      Rx_Rssi      : Integer := -127;
      Rx_St        : Rx_Result := Rx_Empty;
      Kind         : Frame_Codec.Frame_Kind := Frame_Codec.Data_Frame;
      Src          : U8 := 0;
      Seq          : U8 := 0;
      Payload      : Net_Buffer := [others => 0];
      Payload_Len  : Net_Length := 0;
      Decode_Ok    : Boolean := False;
      Received_New : Boolean := False;
      Ack_Frame    : Frame_Buffer := [others => 0];
      Ack_Len      : Natural := 0;
      Ack_St       : Tx_Result := Tx_Error;

      procedure Finish_Send (Status : Delivery_Status)
      with Pre => Link_Invariant (L)
        and then L.State in Waiting_Ack | Retry_Gap
        and then not L.Attempt_Pending,
           Post =>
             Link_Invariant (L)
             and then L.State = Failed
             and then L.Result = Status
             and then not L.Attempt_Pending
             and then L.Complete_Pending
      is
      begin
         L.State := Failed;
         L.Result := Status;
         L.Attempt_Pending := False;
         L.Complete_Pending := True;
      end Finish_Send;
   begin
      Event := Nothing;
      Received_New := False;

      if not L.Faulted then
         --  Receiver path: drain frames and process them.
         for Drain in 1 .. Max_Drain_Per_Service loop
            pragma Loop_Invariant (Link_Invariant (L));
            pragma Loop_Variant
              (Decreases => Max_Drain_Per_Service - Drain + 1);
            exit when L.Faulted or else Received_New;
            Rx_Rssi := -127;
            Radio.Recv_Frame (Dest, Frame, Rx_Len, Rx_Rssi, Rx_St);
            if Rx_St = Rx_Fault then
               Enter_Fault (L);
               exit;
            elsif Rx_St = Rx_Empty then
               exit;
            elsif Rx_Len <= Max_Frame_Size then
               Decode_Incoming
                 (Frame, Rx_Len, Kind, Src, Seq, Payload, Payload_Len,
                  Decode_Ok);
               if Decode_Ok then
                  if Kind = Frame_Codec.Data_Frame then
                     if Dest = L.Cfg.Node_Addr
                       or else Dest = L.Cfg.Broadcast_Addr
                     then
                        if Dedupe.Is_Duplicate (L.Peers, Src, Seq) then
                           L.Dup_Pending := True;
                           if Dest /= L.Cfg.Broadcast_Addr then
                              Encode_Ack
                                (L.Cfg.Node_Addr, Seq, Ack_Frame, Ack_Len);
                              Radio.Send_Frame
                                (Src, Ack_Frame (1 .. Ack_Len), Ack_St);
                              if Ack_St = Tx_Fault then
                                 Enter_Fault (L);
                                 exit;
                              end if;
                           end if;
                        elsif L.Rx_Count < Max_Rx_Buffered then
                           Dedupe.Record_Peer (L.Peers, Src, Seq);
                           Append_Rx
                             (L, Src, Payload_Len, Payload, Rx_Rssi);
                           L.Data_Pending := True;
                           Received_New := True;
                           if Dest /= L.Cfg.Broadcast_Addr then
                              Encode_Ack
                                (L.Cfg.Node_Addr, Seq, Ack_Frame, Ack_Len);
                              Radio.Send_Frame
                                (Src, Ack_Frame (1 .. Ack_Len), Ack_St);
                              if Ack_St = Tx_Fault then
                                 Enter_Fault (L);
                                 exit;
                              end if;
                           end if;
                        end if;
                     end if;
                  elsif Kind = Frame_Codec.Ack_Frame then
                     if Dest = L.Cfg.Node_Addr
                       and then L.State in Waiting_Ack | Retry_Gap
                       and then L.Attempts >= 1
                       and then Src = L.Tx_Dest
                       and then Seq = L.Tx_Seq
                     then
                        L.State := Delivered;
                        L.Result := Delivered;
                        L.Attempt_Pending := False;
                        L.Complete_Pending := True;
                     end if;
                  end if;
               end if;
            end if;
         end loop;

         --  Sender path: timers and retransmission.
         if not L.Faulted then
            Now := Radio.Now_Ms;

            if L.State = Retry_Gap
              and then Now - L.Gap_Started >= U64 (L.Cfg.Retry_Gap_Ms)
            then
               L.State := Waiting_Ack;
            end if;

            if L.State = Waiting_Ack then
               if L.Attempt_Pending then
                  Encode_Data (L, Frame, Frame_Len, Enc_Ok);
                  Radio.Send_Frame
                    (L.Tx_Dest, Frame (1 .. Frame_Len), Tx_St);

                  case Tx_St is
                     when Tx_Sent | Tx_Error =>
                        L.Attempts := L.Attempts + 1;
                        L.Attempt_Pending := False;
                        L.Sent_At := Now;
                     when Tx_Channel_Busy =>
                        L.Attempts := L.Attempts + 1;
                        L.Busy_Count := L.Busy_Count + 1;
                        if L.Attempts >= L.Cfg.Max_Attempts then
                           if L.Busy_Count = L.Attempts then
                              L.Result := Channel_Busy;
                           else
                              L.Result := No_Ack;
                           end if;
                           L.State := Failed;
                           L.Attempt_Pending := False;
                           L.Complete_Pending := True;
                        else
                           L.State := Retry_Gap;
                           L.Gap_Started := Now;
                        end if;
                     when Tx_Fault =>
                        Enter_Fault (L);
                  end case;
               elsif Now - L.Sent_At >= U64 (L.Cfg.Ack_Window_Ms) then
                  if L.Attempts >= L.Cfg.Max_Attempts then
                     Finish_Send
                       ((if L.Busy_Count = L.Attempts
                         then Channel_Busy else No_Ack));
                  else
                     L.State := Retry_Gap;
                     L.Gap_Started := Now;
                     L.Attempt_Pending := True;
                  end if;
               end if;
            end if;
         end if;
      end if;

      pragma Assert (L.Attempts <= L.Cfg.Max_Attempts);
      pragma Assert (L.Busy_Count <= L.Attempts);
      pragma Assert
        (if L.Attempt_Pending then
           L.Attempts < L.Cfg.Max_Attempts
           and then L.State in Waiting_Ack | Retry_Gap
         else True);
      pragma Assert
        (if L.Faulted then
           not L.Attempt_Pending
           and then L.State in Idle | Delivered | Failed
         else True);
      pragma Assert (Peer_Table_Invariant (L.Peers));

      if L.Data_Pending then
         L.Data_Pending := False;
         Event := Data_Received;
      elsif L.Dup_Pending then
         L.Dup_Pending := False;
         Event := Duplicate_Dropped;
      elsif L.Complete_Pending then
         L.Complete_Pending := False;
         Event := Send_Completed;
      else
         Event := Nothing;
      end if;
   end Service;

   function Send_Result (L : Link) return Delivery_Status is
     (L.Result);

   procedure Get_Received
     (L        : in out Link;
      Src      : out U8;
      Payload  : out Net_Buffer;
      Len      : out Net_Length;
      Rssi_dBm : out Integer;
      St       : out Fetch_Status)
   is
   begin
      Src := 0;
      Payload := [others => 0];
      Len := 0;
      Rssi_dBm := -127;
      if L.Rx_Count > 0 then
         Dequeue_Rx (L, Src, Payload, Len, Rssi_dBm);
         St := Fetched;
      else
         St := No_Data;
      end if;
   end Get_Received;

   procedure Reinitialize (L : in out Link) is
   begin
      L.Faulted := False;
      L.State := Idle;
      L.Attempt_Pending := False;
      L.Attempts := 0;
      L.Busy_Count := 0;
      L.Result := Pending;
      L.Complete_Pending := False;
   end Reinitialize;

end SX1231_Net;
