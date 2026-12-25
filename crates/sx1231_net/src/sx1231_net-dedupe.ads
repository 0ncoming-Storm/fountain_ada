pragma SPARK_Mode (On);
--  'Old appears inside a conditional postcondition; this legality pragma
--  does not affect the proof.
pragma Unevaluated_Use_Of_Old (Allow);

with SX1231_Codec; use SX1231_Codec;

package SX1231_Net.Dedupe is

   --  A frame is a duplicate when its Seq is at most Duplicate_Window - 1
   --  slots behind Last_Seq in modular 256 arithmetic: distance 0 .. 15.
   Duplicate_Window : constant := 16;

   type Dedupe_Result is (New_Frame, Duplicate);

   function Is_Duplicate (Last_Seq : U8; Seq : U8) return Boolean is
     (Last_Seq - Seq < U8 (Duplicate_Window));

   --  Record a received (Src, Seq) pair and report whether it is new.
   --  A duplicate leaves the table unchanged. A new pair updates an
   --  existing peer, fills the first unused slot, or (when full)
   --  replaces the Next_Evict slot and advances Next_Evict cyclically.
   procedure Check_And_Update
     (T   : in out SX1231_Net.Peer_Table;
      Src : U8;
      Seq : U8;
      Res : out Dedupe_Result)
   with Pre => SX1231_Net.Peer_Table_Invariant (T),
        Post =>
          SX1231_Net.Peer_Table_Invariant (T)
          and then
            (if Res = Duplicate then
                T = T'Old
             else
                (for some I in SX1231_Net.Peer_Array'Range =>
                   T.Entries (I).Used
                   and then T.Entries (I).Src = Src
                   and then T.Entries (I).Last_Seq = Seq));

end SX1231_Net.Dedupe;
