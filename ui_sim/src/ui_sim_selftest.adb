with Ada.Text_IO; use Ada.Text_IO;
with Interfaces; use Interfaces;
with Gfx_1bit;
with SH1107_Codec; use SH1107_Codec;
with SH1107_Driver; use SH1107_Driver;
with Virtual_Panel; use Virtual_Panel;

package body Ui_Sim_Selftest is

   procedure Check (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         Put_Line ("FAIL: " & Message);
         raise Program_Error with Message;
      end if;
   end Check;

   procedure Test_Codec is
      L : U8;
      H : U8;
   begin
      for P in Page_Index loop
         Check (Page_Address (P) = Page_Base + U8 (P),
                "page address");
      end loop;
      for X in Column_Index loop
         L := Column_Low (X);
         H := Column_High (X);
         Check (Natural (L) = X mod 16, "column low");
         Check (Natural (H) = 16#10# + X / 16, "column high");
      end loop;
      Put_Line ("PASS codec");
   end Test_Codec;

   procedure Test_Init_Golden is
      D  : Display;
      P  : Panel;
      St : Write_Status;
   begin
      Init (D, P, St);
      Check (St = Ok, "init status");
      Check (Initialized (D), "init flag");
      Check (Log_Length (P) = 1 + Init_Length, "init log length");
      Check (Log_At (P, 0) = Control_Command, "init control byte");
      for I in 1 .. Init_Length loop
         Check (Log_At (P, I) = Init_Sequence (I), "init byte");
      end loop;
      Check (Dirty_Count (D) = Pages, "init dirty all pages");
      Check (P.Display_On and then P.Charge_Pump, "panel on after init");
      Put_Line ("PASS init golden");
   end Test_Init_Golden;

   procedure Test_Flush_Partial is
      D  : Display;
      P  : Panel;
      St : Write_Status;
   begin
      Init (D, P, St);
      Reset_Log (P);
      Flush (D, P, St);
      Check (St = Ok, "full flush status");
      Check (Dirty_Count (D) = 0, "dirty cleared after flush");
      Check (Log_Length (P) = Pages * (4 + 1 + Height),
             "full flush byte count");
      Check (Log_At (P, 0) = Control_Command, "cmd control");
      Check (Log_At (P, 1) = Page_Address (0), "page 0 command");
      Check (Log_At (P, 2) = Column_Low (0), "low col 0");
      Check (Log_At (P, 3) = Column_High (0), "high col 0");
      Check (Log_At (P, 4) = Control_Data, "data control");

      Reset_Log (P);
      Set_Pixel (D, 5, 11, True);
      Check (Dirty_Count (D) = 1, "one dirty page");
      Check (Dirty (D, 0), "page 0 dirty");
      Flush (D, P, St);
      Check (St = Ok, "partial flush status");
      Check (Log_Length (P) = 4 + 1 + Height, "partial flush bytes");
      Check (Log_At (P, 1) = Page_Address (0), "page 0 command");
      Check (Log_At (P, 5 + Column_Of (11)) = 16#20#,
             "pixel bit 5 at x=5, y=11");
      Check (Displayed_Pixel (P, 5, 11), "panel pixel set");
      Check (Dirty_Count (D) = 0, "dirty cleared after partial");

      Set_Pixel (D, 5, 11, True);
      Check (Dirty_Count (D) = 0, "same pixel not dirty");
      Set_Pixel (D, 5, 11, False);
      Check (Dirty_Count (D) = 1, "clearing pixel marks dirty");
      Flush (D, P, St);
      Check (not Displayed_Pixel (P, 5, 11), "panel pixel cleared");
      Put_Line ("PASS flush and dirty pages");
   end Test_Flush_Partial;

   procedure Test_Flip is
      D  : Display;
      P  : Panel;
      St : Write_Status;
   begin
      Init (D, P, St);
      Set_Pixel (D, 0, 0, True);
      Flush (D, P, St);
      Check (Displayed_Pixel (P, 0, 0), "pixel before flip");
      Reset_Log (P);
      Set_Flip (D, P, True, St);
      Check (St = Ok, "flip on status");
      Check (Log_Length (P) = 0, "flip on sends no commands");
      Check (Flipped (D), "driver flip flag");
      Check (Dirty_Count (D) = Pages, "flip marks all pages dirty");
      Check (not Displayed_Pixel (P, 127, 0),
             "panel unchanged before flush");
      Flush (D, P, St);
      Check (St = Ok, "flip on flush status");
      Check (Log_Length (P) = Pages * (4 + 1 + Height),
             "flip on flush bytes");
      Check (Displayed_Pixel (P, 127, 0), "flipped pixel");
      Check (not Displayed_Pixel (P, 0, 0), "flipped original clear");
      Reset_Log (P);
      Set_Flip (D, P, False, St);
      Check (St = Ok, "flip off status");
      Check (Log_Length (P) = 0, "flip off sends no commands");
      Check (not Flipped (D), "driver flip cleared");
      Check (Dirty_Count (D) = Pages, "flip off marks all dirty");
      Flush (D, P, St);
      Check (St = Ok, "flip off flush status");
      Check (Displayed_Pixel (P, 0, 0), "unflipped pixel");
      Check (not Displayed_Pixel (P, 127, 0), "unflipped clear");
      Put_Line ("PASS flip");
   end Test_Flip;

   procedure Test_Blank is
      D  : Display;
      P  : Panel;
      St : Write_Status;
   begin
      Init (D, P, St);
      Set_Pixel (D, 10, 20, True);
      Flush (D, P, St);
      Check (Displayed_Pixel (P, 10, 20), "pixel before blank");
      Reset_Log (P);
      Set_Blank (D, P, True, St);
      Check (St = Ok, "blank status");
      Check (Log_Length (P) = 4, "blank bytes");
      Check (Log_At (P, 0) = Control_Command, "blank control");
      Check (Log_At (P, 1) = Cmd_Display_Off, "blank AE");
      Check (Log_At (P, 2) = Cmd_Display_Off, "blank AE repeat");
      Check (Log_At (P, 3) = Cmd_Display_Off, "blank AE repeat");
      Check (Blank (D), "driver blank flag");
      Check (not Displayed_Pixel (P, 10, 20), "blank hides pixel");
      Reset_Log (P);
      Set_Blank (D, P, False, St);
      Check (St = Ok, "wake status");
      Check (Log_Length (P) = 4, "wake bytes");
      Check (Log_At (P, 1) = Cmd_DCDC, "wake AD");
      Check (Log_At (P, 2) = Cmd_DCDC_On, "wake 8A");
      Check (Log_At (P, 3) = Cmd_Display_On, "wake AF");
      Check (Displayed_Pixel (P, 10, 20), "wake keeps pixel");
      Put_Line ("PASS blank and wake");
   end Test_Blank;

   procedure Test_Failure is
      D  : Display;
      P  : Panel;
      St : Write_Status;
   begin
      Init (D, P, St);
      Flush (D, P, St);
      Reset_Log (P);
      Set_Pixel (D, 0, 63, True);
      Set_Pixel (D, 127, 63, True);
      Check (Dirty_Count (D) = 2, "two dirty pages");
      Fail_After (P, 4 + 10);
      Flush (D, P, St);
      Check (St = Err_IO, "flush fails");
      Check (Dirty_Count (D) = 2, "dirty kept on failure");
      Check (Displayed_Pixel (P, 0, 63), "partial write applied");
      Check (not Displayed_Pixel (P, 127, 63), "later page not sent");
      Clear_Failure (P);
      Reset_Log (P);
      Flush (D, P, St);
      Check (St = Ok, "retry flush succeeds");
      Check (Dirty_Count (D) = 0, "dirty cleared after retry");
      Check (Log_Length (P) = 2 * (4 + 1 + Height), "retry both pages");
      Check (Displayed_Pixel (P, 0, 63), "pixel 0,63 restored");
      Check (Displayed_Pixel (P, 127, 63), "pixel 127,63 restored");
      for Pg in Page_Index loop
         for X in Column_Index loop
            Check (P.RAM (Pg, X) = Shadow_Byte (D, Pg, X),
                   "panel matches shadow");
         end loop;
      end loop;
      Put_Line ("PASS failure and retry");
   end Test_Failure;

   procedure Test_Gfx_Clip is
      Buf : array (0 .. 127, 0 .. 63) of Boolean :=
        [others => [others => False]];
      Lit : Natural := 0;

      procedure SetPx (X : Natural; Y : Natural; On : Boolean) is
      begin
         Buf (X, Y) := On;
      end SetPx;

      package Test_Gfx is new Gfx_1bit
        (Width => 128, Height => 64, Set_Pixel => SetPx);

   begin
      Test_Gfx.Clear (False);
      Test_Gfx.Draw_HLine (-10, 5, 20);
      for X in 0 .. 127 loop
         if Buf (X, 5) then
            Lit := Lit + 1;
         end if;
      end loop;
      Check (Lit = 10, "hline clipped count");
      Check (Buf (0, 5) and then Buf (9, 5), "hline visible span");
      Check (not Buf (10, 5), "hline right clip");

      Test_Gfx.Draw_HLine (Integer'First, 5, Natural'Last);
      Test_Gfx.Draw_HLine (Integer'Last, 5, Natural'Last);
      Test_Gfx.Draw_VLine (5, Integer'First, Natural'Last);
      Test_Gfx.Draw_VLine (5, Integer'Last, Natural'Last);
      Test_Gfx.Fill_Rect
        (Integer'Last - 1, Integer'Last - 1, Natural'Last, Natural'Last);
      Test_Gfx.Fill_Rect
        (Integer'First, Integer'First, Natural'Last, Natural'Last);
      Test_Gfx.Draw_String (Integer'First, 0, "hello");
      Test_Gfx.Draw_String (Integer'Last, 0, "hello");
      Test_Gfx.Draw_Char (0, 0, Character'Val (1));
      Put_Line ("PASS gfx clipping");
   end Test_Gfx_Clip;

   procedure Run is
   begin
      Test_Codec;
      Test_Init_Golden;
      Test_Flush_Partial;
      Test_Flip;
      Test_Blank;
      Test_Failure;
      Test_Gfx_Clip;
      Put_Line ("SELFTEST OK");
   end Run;

end Ui_Sim_Selftest;
