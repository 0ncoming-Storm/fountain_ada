with Interfaces.C;
with System;

package Pipe_IO is

   --  Blocks until one byte arrives (0 .. 255), or -2 on EOF / -1 on error.
   function Read_Blocking return Integer;

   --  Writes raw bytes to stdout, without text-encoding conversion.
   procedure Write (S : String);

private

   procedure C_Write (Ptr : System.Address; Len : Interfaces.C.int)
   with Import => True, Convention => C, External_Name => "pipe_write";

   function C_Read_Blocking return Interfaces.C.int
   with Import => True, Convention => C,
        External_Name => "pipe_read_blocking";

end Pipe_IO;
