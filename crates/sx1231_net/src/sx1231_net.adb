pragma SPARK_Mode (On);

with SX1231_Net.Frame_Codec;

package body SX1231_Net is

   use type U64;

   function Outstanding_Sends (L : Link) return Natural is
     (if L.State in Waiting_Ack | Retry_Gap then 1 else 0);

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
         else True));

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
      L.Rx_Valid := False;
      L.Rx_Src := 0;
      L.Rx_Len := 0;
      L.Rx_Payload := [others => 0];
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
   with Pre => L.Tx_Len <= Max_Net_Payload,
        Post =>
          (if Enc_Ok then
             Len = Header_Size + L.Tx_Len
             and then Len <= Max_Frame_Size
           else Len = 0),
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

   procedure Service
     (L     : in out Link;
      Radio : in out Link_Radio'Class;
      Event : out Link_Event)
   is
      Now       : U64;
      Frame     : Frame_Buffer := [others => 0];
      Frame_Len : Natural := 0;
      Enc_Ok    : Boolean := False;
      Tx_St     : Tx_Result := Tx_Error;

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
               if Enc_Ok then
                  Radio.Send_Frame
                    (Dest  => L.Tx_Dest,
                     Frame => Frame (1 .. Frame_Len),
                     St    => Tx_St);
               else
                  Tx_St := Tx_Error;
               end if;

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
     (L       : in out Link;
      Src     : out U8;
      Payload : out Net_Buffer;
      Len     : out Net_Length;
      St      : out Fetch_Status)
   is
   begin
      Src := 0;
      Payload := [others => 0];
      Len := 0;
      if L.Rx_Valid then
         Src := L.Rx_Src;
         Len := L.Rx_Len;
         for K in 1 .. L.Rx_Len loop
            pragma Loop_Invariant
              (for all J in 1 .. K - 1 =>
                 Payload (J) = L.Rx_Payload (J));
            pragma Loop_Variant (Increases => K);
            Payload (K) := L.Rx_Payload (K);
         end loop;
         L.Rx_Valid := False;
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
