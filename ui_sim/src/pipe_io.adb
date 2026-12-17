with Interfaces.C;

package body Pipe_IO is

   function Read_Blocking return Integer is
   begin
      return Integer (C_Read_Blocking);
   end Read_Blocking;

   procedure Write (S : String) is
   begin
      if S'Length > 0 then
         C_Write (S'Address, Interfaces.C.int (S'Length));
      end if;
   end Write;

end Pipe_IO;
