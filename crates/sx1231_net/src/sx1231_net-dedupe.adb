pragma SPARK_Mode (On);

package body SX1231_Net.Dedupe is

   function Is_Duplicate
     (T   : SX1231_Net.Peer_Table;
      Src : U8;
      Seq : U8) return Boolean
   is
      Found : Boolean := False;
      Last  : U8 := 0;
   begin
      for I in SX1231_Net.Peer_Array'Range loop
         pragma Loop_Invariant
           (Found =
              (for some J in SX1231_Net.Peer_Array'First .. I - 1 =>
                 T.Entries (J).Used and then T.Entries (J).Src = Src));
         pragma Loop_Invariant
           (if Found then
              (for some J in SX1231_Net.Peer_Array'First .. I - 1 =>
                 T.Entries (J).Used and then T.Entries (J).Src = Src
                 and then T.Entries (J).Last_Seq = Last));
         pragma Loop_Invariant
           (if Found then
              (for all J in SX1231_Net.Peer_Array'First .. I - 1 =>
                 (if T.Entries (J).Used and then T.Entries (J).Src = Src
                  then T.Entries (J).Last_Seq = Last)));
         pragma Loop_Variant (Increases => I);
         if not Found
           and then T.Entries (I).Used
           and then T.Entries (I).Src = Src
         then
            Found := True;
            Last := T.Entries (I).Last_Seq;
         end if;
      end loop;
      return Found
        and then SX1231_Net.Dedupe.Is_Duplicate (Last, Seq);
   end Is_Duplicate;

   procedure Record_Peer
     (T   : in out SX1231_Net.Peer_Table;
      Src : U8;
      Seq : U8)
   is
      Found      : Boolean := False;
      Found_Idx  : Natural range 0 .. SX1231_Net.Max_Peers := 0;
      Free_Found : Boolean := False;
      Free_Idx   : Natural range 0 .. SX1231_Net.Max_Peers := 0;
   begin
      for I in SX1231_Net.Peer_Array'Range loop
         pragma Loop_Invariant
           (Found =
              (for some J in SX1231_Net.Peer_Array'First .. I - 1 =>
                 T.Entries (J).Used and then T.Entries (J).Src = Src));
         pragma Loop_Invariant
           (if Found then
              Found_Idx in 1 .. I - 1
              and then T.Entries (Found_Idx).Used
              and then T.Entries (Found_Idx).Src = Src);
         pragma Loop_Invariant
           ((not Free_Found
             and then
               (for all J in SX1231_Net.Peer_Array'First .. I - 1 =>
                  T.Entries (J).Used))
            or else
              (Free_Found
               and then Free_Idx in 1 .. I - 1
               and then not T.Entries (Free_Idx).Used
               and then
                 (for all J in SX1231_Net.Peer_Array'First
                               .. Free_Idx - 1 =>
                    T.Entries (J).Used)));
         pragma Loop_Variant (Increases => I);
         if T.Entries (I).Used and then T.Entries (I).Src = Src then
            if not Found then
               Found := True;
               Found_Idx := I;
            end if;
         elsif not T.Entries (I).Used then
            if not Free_Found then
               Free_Found := True;
               Free_Idx := I;
            end if;
         end if;
      end loop;

      if Found then
         T.Entries (Found_Idx).Last_Seq := Seq;
      elsif Free_Found then
         T.Entries (Free_Idx) :=
           (Used => True, Src => Src, Last_Seq => Seq);
      else
         T.Entries (T.Next_Evict) :=
           (Used => True, Src => Src, Last_Seq => Seq);
         if T.Next_Evict = SX1231_Net.Max_Peers then
            T.Next_Evict := 1;
         else
            T.Next_Evict := T.Next_Evict + 1;
         end if;
      end if;
   end Record_Peer;

   procedure Check_And_Update
     (T   : in out SX1231_Net.Peer_Table;
      Src : U8;
      Seq : U8;
      Res : out Dedupe_Result)
   is
   begin
      if Is_Duplicate (T, Src, Seq) then
         Res := Duplicate;
      else
         Record_Peer (T, Src, Seq);
         Res := New_Frame;
      end if;
   end Check_And_Update;

end SX1231_Net.Dedupe;
