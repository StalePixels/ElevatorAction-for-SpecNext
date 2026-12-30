-- Elevator Action for SpecNext
-- SPDX-License-Identifier: MPL-2.0
--
-- The MC68705P5 microcontroller, which runs its own ROM from the game file.
--
-- It has the whole HMOS 6805 instruction set, the 112 bytes of RAM, ports A,
-- B and C, the timer on the internal clock, and the interrupts of the INT pin
-- and the timer. It does not have the EPROM programming, the bootstrap ROM
-- and the timer's external input, which the board does not use.
--
-- i_ce is one of the chip's cycles, a quarter of its crystal. An instruction
-- does its work as fast as the ROM allows and then waits until its cycles
-- are over, so programs take the time that they take on the chip. "owed" is
-- the number of cycles to wait for, and goes below 0 while an instruction is
-- fetched.
--
-- Port A has pull-ups, and port B has them on the board, so pins that are
-- inputs read and drive 1.
--
-- The instructions, their flags and their cycles are as in MAME's m6805 and
-- m68705 devices.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity elevator_mcu is
   port (
      i_clk      : in  std_logic;
      i_reset    : in  std_logic;
      i_ce       : in  std_logic;

      i_int      : in  std_logic;   -- 1 is the pin at its active level

      i_pa       : in  std_logic_vector(7 downto 0);
      o_pa       : out std_logic_vector(7 downto 0);
      o_pb       : out std_logic_vector(7 downto 0);
      i_pc       : in  std_logic_vector(3 downto 0);

      -- the ROM: a request holds until i_rom_ack, which comes with the data
      o_rom_req  : out std_logic := '0';
      o_rom_addr : out std_logic_vector(10 downto 0);
      i_rom_ack  : in  std_logic;
      i_rom_data : in  std_logic_vector(7 downto 0)
   );
end entity;

architecture rtl of elevator_mcu is

   function cycles (op : std_logic_vector(7 downto 0)) return natural is
      variable n : natural range 0 to 15;
   begin
      case op(7 downto 4) is
         when x"0"        => return 10;
         when x"1" | x"6" => return 7;
         when x"2" | x"4" | x"5" => return 4;
         when x"3" | x"7" => return 6;
         when x"8" =>
            case op(1 downto 0) is
               when "00"   => return 9;
               when "01"   => return 6;
               when others => return 11;
            end case;
         when x"9"        => return 2;
         when x"A" =>
            if op(3 downto 0) = x"D" then
               return 8;
            end if;
            return 2;
         when x"B" | x"F" => n := 4;
         when x"C" | x"E" => n := 5;
         when others      => n := 6;
      end case;
      case op(3 downto 0) is
         when x"7" | x"F" => return n + 1;   -- STA, STX
         when x"C"        => return n - 1;   -- JMP
         when x"D"        => return n + 3;   -- JSR
         when others      => return n;
      end case;
   end function;

   type state_t is (S_RESET, S_WAIT, S_OPCODE, S_DECODE, S_BYTE, S_BYTE_2, S_ADDRESS,
                    S_READ, S_EXECUTE, S_WRITE, S_RELATIVE, S_BRANCH,
                    S_PUSH, S_PULL, S_PULL_2, S_VECTOR, S_VECTOR_2, S_ROM);

   signal state    : state_t := S_RESET;
   signal back     : state_t := S_RESET;     -- where S_ROM goes on

   signal a        : std_logic_vector(7 downto 0) := (others => '0');
   signal x        : std_logic_vector(7 downto 0) := (others => '0');
   signal sp       : unsigned(4 downto 0) := (others => '1');
   signal pc       : unsigned(10 downto 0) := (others => '0');
   signal fh       : std_logic := '0';
   signal fi       : std_logic := '1';
   signal fn       : std_logic := '0';
   signal fz       : std_logic := '0';
   signal fc       : std_logic := '0';

   signal ir       : std_logic_vector(7 downto 0) := (others => '0');
   signal t        : std_logic_vector(7 downto 0) := (others => '0');   -- operand
   signal ea       : unsigned(10 downto 0) := (others => '0');
   signal rom_addr : unsigned(10 downto 0) := (others => '0');
   signal rom_q    : std_logic_vector(7 downto 0) := (others => '0');
   signal step     : unsigned(2 downto 0) := (others => '0');
   signal vector   : unsigned(1 downto 0) := (others => '0');
   signal trap     : std_logic := '0';       -- pushing for an interrupt or SWI, five bytes
                                             -- and not two
   signal owed     : signed(5 downto 0) := (others => '0');

   signal int_old  : std_logic := '0';
   signal int_due  : std_logic := '0';

   signal hi       : std_logic_vector(3 downto 0);
   signal lo       : std_logic_vector(3 downto 0);
   signal rmw      : std_logic;              -- 3x to 7x
   signal rmw_x    : std_logic;              -- 5x

   -- the adder and the results
   signal one      : std_logic_vector(7 downto 0);
   signal two      : std_logic_vector(7 downto 0);
   signal cin      : std_logic;
   signal cin_1    : unsigned(0 downto 0);
   signal half_1   : unsigned(0 downto 0);   -- the carry between the two halves
   signal sum      : unsigned(8 downto 0);
   signal low_sum  : unsigned(4 downto 0);
   signal subtract : std_logic;
   signal result   : std_logic_vector(7 downto 0);
   signal carry    : std_logic;
   signal mask     : std_logic_vector(7 downto 0);
   signal hit      : std_logic;

   -- the RAM, the ports and the timer
   signal ram_addr : std_logic_vector(6 downto 0);
   signal ram_we   : std_logic;
   signal ram_in   : std_logic_vector(7 downto 0);
   signal ram_q    : std_logic_vector(7 downto 0);
   signal fetch    : std_logic_vector(7 downto 0);
   signal fetched  : std_logic;
   signal push_q   : std_logic_vector(7 downto 0);
   signal io_q     : std_logic_vector(7 downto 0);
   signal pa       : std_logic_vector(7 downto 0) := (others => '1');
   signal pb       : std_logic_vector(7 downto 0) := (others => '1');
   signal pc_out   : std_logic_vector(3 downto 0) := (others => '1');
   signal ddra     : std_logic_vector(7 downto 0) := (others => '0');
   signal ddrb     : std_logic_vector(7 downto 0) := (others => '0');
   signal ddrc     : std_logic_vector(3 downto 0) := (others => '0');
   signal tdr      : unsigned(7 downto 0) := (others => '1');
   signal tcr_due  : std_logic := '0';       -- the timer's control register: bit 7,
   signal tcr_set  : std_logic_vector(6 downto 4) := "100";   -- bits 6 to 4
   signal tcr_rate : unsigned(2 downto 0) := "111";           -- and 2 to 0
   signal prescale : unsigned(6 downto 0) := (others => '1');

begin

   hi    <= ir(7 downto 4);
   lo    <= ir(3 downto 0);
   rmw   <= '1' when hi = x"3" or hi = x"4" or hi = x"5" or hi = x"6" or hi = x"7" else '0';
   rmw_x <= '1' when hi = x"5" else '0';

   o_rom_addr <= std_logic_vector(rom_addr);

   ------------------------------------------------------------------
   -- arithmetic and logic
   ------------------------------------------------------------------

   -- t is the operand, or for 4x and 5x a copy of the register
   process (rmw, lo, t, a, x, fc)
   begin
      one      <= a;
      two      <= t;
      cin      <= '0';
      subtract <= '0';
      if rmw = '1' then
         one <= t;
         two <= x"00";
         case lo is
            when x"0" =>                    -- NEG
               one      <= x"00";
               two      <= not t;
               cin      <= '1';
               subtract <= '1';
            when x"8" =>                    -- LSL
               two <= t;
            when x"9" =>                    -- ROL
               two <= t;
               cin <= fc;
            when x"A" =>                    -- DEC
               two <= x"FF";
            when x"C" =>                    -- INC
               cin <= '1';
            when others => null;
         end case;
      else
         case lo is
            when x"0" | x"1" =>             -- SUB, CMP
               two      <= not t;
               cin      <= '1';
               subtract <= '1';
            when x"2" =>                    -- SBC
               two      <= not t;
               cin      <= not fc;
               subtract <= '1';
            when x"3" =>                    -- CPX
               one      <= x;
               two      <= not t;
               cin      <= '1';
               subtract <= '1';
            when x"9" =>                    -- ADC
               cin <= fc;
            when others => null;
         end case;
      end if;
   end process;

   cin_1(0)  <= cin;
   half_1(0) <= low_sum(4);
   low_sum   <= ('0' & unsigned(one(3 downto 0))) + unsigned(two(3 downto 0)) + cin_1;
   sum       <= (('0' & unsigned(one(7 downto 4))) + unsigned(two(7 downto 4)) + half_1)
                & low_sum(3 downto 0);

   process (rmw, lo, t, a, x, fc, sum, subtract)
   begin
      result <= std_logic_vector(sum(7 downto 0));
      carry  <= sum(8) xor subtract;
      if rmw = '1' then
         case lo is
            when x"3" =>                    -- COM
               result <= not t;
               carry  <= '1';
            when x"4" =>                    -- LSR
               result <= '0' & t(7 downto 1);
               carry  <= t(0);
            when x"6" =>                    -- ROR
               result <= fc & t(7 downto 1);
               carry  <= t(0);
            when x"7" =>                    -- ASR
               result <= t(7) & t(7 downto 1);
               carry  <= t(0);
            when x"A" | x"C" | x"D" =>      -- DEC, INC, TST
               carry  <= fc;
            when x"F" =>                    -- CLR
               result <= x"00";
               carry  <= fc;
            when others => null;
         end case;
      else
         case lo is
            when x"4" | x"5" =>             -- AND, BIT
               result <= a and t;
               carry  <= fc;
            when x"6" | x"E" =>             -- LDA, LDX
               result <= t;
               carry  <= fc;
            when x"7" =>                    -- STA
               result <= a;
               carry  <= fc;
            when x"F" =>                    -- STX
               result <= x;
               carry  <= fc;
            when x"8" =>                    -- EOR
               result <= a xor t;
               carry  <= fc;
            when x"A" =>                    -- ORA
               result <= a or t;
               carry  <= fc;
            when others => null;
         end case;
      end if;
   end process;

   process (ir)
   begin
      mask                                     <= (others => '0');
      mask(to_integer(unsigned(ir(3 downto 1)))) <= '1';
   end process;

   -- branches: bit 0 of the opcode turns the condition round
   process (ir, fc, fz, fh, fn, fi, i_int)
      variable yes : std_logic;
   begin
      case ir(3 downto 1) is
         when "000"  => yes := '1';
         when "001"  => yes := not (fc or fz);
         when "010"  => yes := not fc;
         when "011"  => yes := not fz;
         when "100"  => yes := not fh;
         when "101"  => yes := not fn;
         when "110"  => yes := not fi;
         when others => yes := i_int;
      end case;
      hit <= yes xor ir(0);
   end process;

   ------------------------------------------------------------------
   -- RAM, ports and timer
   ------------------------------------------------------------------

   with step select push_q <=
      std_logic_vector(pc(7 downto 0))           when "000",
      "00000" & std_logic_vector(pc(10 downto 8)) when "001",
      x                                          when "010",
      a                                          when "011",
      "111" & fh & fi & fn & fz & fc             when others;

   ram_addr <= "11" & std_logic_vector(sp) when state = S_PUSH or state = S_PULL_2 else
               std_logic_vector(rom_addr(6 downto 0)) when state = S_ROM else
               std_logic_vector(ea(6 downto 0));
   ram_in   <= push_q when state = S_PUSH else t;
   ram_we   <= '1' when state = S_PUSH or
                        (state = S_WRITE and ea(10 downto 7) = "0000" and ea(6 downto 4) /= "000")
               else '0';

   ram : entity work.elevator_table
   generic map (ADDR_BITS => 7, DATA_BITS => 8)
   port map (i_clk => i_clk, i_we => ram_we, i_addr => ram_addr, i_data => ram_in, o_data => ram_q);

   fetch   <= ram_q when rom_addr(10 downto 7) = "0000" else i_rom_data;
   fetched <= '1' when rom_addr(10 downto 7) = "0000" else i_rom_ack;

   o_pa <= pa or not ddra;
   o_pb <= pb or not ddrb;

   process (ea, pa, ddra, i_pa, pb, ddrb, pc_out, ddrc, i_pc, tdr,
            tcr_due, tcr_set, tcr_rate)
   begin
      case ea(3 downto 0) is
         when x"0"   => io_q <= (pa and ddra) or (i_pa and not ddra);
         when x"1"   => io_q <= pb or not ddrb;
         when x"2"   => io_q <= x"F" & ((pc_out and ddrc) or (i_pc and not ddrc));
         when x"8"   => io_q <= std_logic_vector(tdr);
         when x"9"   => io_q <= tcr_due & tcr_set & '0' & std_logic_vector(tcr_rate);
         when others => io_q <= x"FF";
      end case;
   end process;

   process (i_clk)
      variable stop : unsigned(6 downto 0);
   begin
      if rising_edge(i_clk) then
         if i_ce = '1' and tcr_set(5) = '0' then
            prescale <= prescale + 1;
            stop := shift_right(to_unsigned(127, 7), 7 - to_integer(tcr_rate));
            if (prescale and stop) = stop then
               tdr <= tdr - 1;
               if tdr = 1 then
                  tcr_due <= '1';
               end if;
            end if;
         end if;

         if state = S_WRITE and ea(10 downto 4) = 0 then
            case ea(3 downto 0) is
               when x"0"   => pa     <= t;
               when x"1"   => pb     <= t;
               when x"2"   => pc_out <= t(3 downto 0);
               when x"4"   => ddra   <= t;
               when x"5"   => ddrb   <= t;
               when x"6"   => ddrc   <= t(3 downto 0);
               when x"8"   => tdr    <= unsigned(t);
               when x"9"   =>
                  tcr_set  <= t(6 downto 4);
                  tcr_rate <= unsigned(t(2 downto 0));
                  if t(7) = '0' then
                     tcr_due <= '0';
                  end if;
                  if t(3) = '1' then
                     prescale <= (others => '0');
                  end if;
               when others => null;
            end case;
         end if;

         if i_reset = '1' then
            pa       <= (others => '1');
            pb       <= (others => '1');
            pc_out   <= (others => '1');
            ddra     <= (others => '0');
            ddrb     <= (others => '0');
            ddrc     <= (others => '0');
            tdr      <= (others => '1');
            tcr_due  <= '0';
            tcr_set  <= "100";
            tcr_rate <= "111";
            prescale <= (others => '1');
         end if;
      end if;
   end process;

   ------------------------------------------------------------------
   -- the instructions
   ------------------------------------------------------------------

   process (i_clk)
      variable pay : natural range 0 to 15;

      -- the byte at an address, in rom_q when the state is "to_state". Below
      -- 080 it comes from the RAM: this game's program runs code there.
      procedure rom (address : unsigned(10 downto 0); to_state : state_t) is
      begin
         rom_addr <= address;
         if address(10 downto 7) /= "0000" then
            o_rom_req <= '1';
         end if;
         back      <= to_state;
         state     <= S_ROM;
      end procedure;
   begin
      if rising_edge(i_clk) then
         pay     := 0;
         int_old <= i_int;
         if i_int = '1' and int_old = '0' then
            int_due <= '1';
         end if;

         case state is
            when S_RESET =>
               vector <= "11";
               state  <= S_VECTOR;

            when S_WAIT =>
               if owed <= 0 then
                  if fi = '0' and (int_due = '1' or (tcr_due = '1' and tcr_set(6) = '0')) then
                     pay    := 11;
                     trap   <= '1';
                     step   <= "000";
                     state  <= S_PUSH;
                     vector <= "00";
                     if int_due = '1' then
                        vector  <= "01";
                        int_due <= '0';
                     end if;
                  else
                     rom(pc, S_OPCODE);
                  end if;
               end if;

            when S_OPCODE =>
               ir    <= rom_q;
               pay   := cycles(rom_q);
               pc    <= pc + 1;
               trap  <= '0';
               step  <= "000";
               state <= S_DECODE;

            when S_DECODE =>
               t <= a;
               case hi is
                  when x"4" =>
                     state <= S_EXECUTE;
                  when x"5" =>
                     t     <= x;
                     state <= S_EXECUTE;
                  when x"7" | x"F" =>
                     ea    <= resize(unsigned(x), 11);
                     state <= S_READ;
                  when x"8" =>
                     -- RTI pulls five bytes and RTS the last two of them
                     sp    <= sp + 1;
                     state <= S_PULL_2;
                     if lo(1 downto 0) = "01" then
                        step <= "011";
                     elsif lo(1 downto 0) = "11" then      -- SWI
                        sp     <= sp;
                        trap   <= '1';
                        vector <= "10";
                        state  <= S_PUSH;
                     end if;
                  when x"9" =>
                     case lo is
                        when x"7"   => x  <= a;
                        when x"8"   => fc <= '0';
                        when x"9"   => fc <= '1';
                        when x"A"   => fi <= '0';
                        when x"B"   => fi <= '1';
                        when x"C"   => sp <= (others => '1');
                        when x"F"   => a  <= x;
                        when others => null;
                     end case;
                     state <= S_WAIT;
                  when others =>
                     rom(pc, S_BYTE);
                     pc <= pc + 1;
               end case;

            when S_BYTE =>
               t  <= rom_q;
               ea <= resize(unsigned(rom_q), 11);
               case hi is
                  when x"2" =>
                     state <= S_BRANCH;
                  when x"A" =>
                     state <= S_EXECUTE;
                     if lo = x"D" then                     -- BSR
                        state <= S_PUSH;
                     end if;
                  when x"C" | x"D" =>
                     rom(pc, S_BYTE_2);
                     pc <= pc + 1;
                  when x"6" | x"E" =>
                     state <= S_ADDRESS;
                  when others =>
                     state <= S_READ;
               end case;

            when S_BYTE_2 =>
               ea    <= unsigned(t(2 downto 0)) & unsigned(rom_q);
               state <= S_READ;
               if hi = x"D" then
                  state <= S_ADDRESS;
               end if;

            when S_ADDRESS =>
               ea    <= ea + unsigned(x);
               state <= S_READ;

            when S_READ =>
               state <= S_EXECUTE;
               if hi(3) = '1' and lo = x"C" then           -- JMP
                  pc    <= ea;
                  state <= S_WAIT;
               elsif hi(3) = '1' and lo = x"D" then        -- JSR
                  state <= S_PUSH;
               elsif ea(10 downto 7) /= "0000" then
                  rom(ea, S_EXECUTE);
               elsif ea(6 downto 4) = "000" then
                  t <= io_q;
               else
                  t <= ram_q;
               end if;

            when S_EXECUTE =>
               state <= S_WAIT;
               if hi = x"0" then
                  -- BRSET and BRCLR leave the bit in the carry
                  fc <= '0';
                  if (t and mask) /= x"00" then
                     fc <= '1';
                  end if;
                  rom(pc, S_RELATIVE);
                  pc <= pc + 1;
               elsif hi = x"1" then
                  t <= t or mask;
                  if ir(0) = '1' then
                     t <= t and not mask;
                  end if;
                  state <= S_WRITE;
               else
                  t  <= result;
                  fn <= result(7);
                  fz <= '0';
                  if result = x"00" then
                     fz <= '1';
                  end if;
                  fc <= carry;
                  if rmw = '1' then
                     if hi = x"4" then
                        a <= result;
                     elsif rmw_x = '1' then
                        x <= result;
                     elsif lo /= x"D" then
                        state <= S_WRITE;
                     end if;
                  else
                     case lo is
                        when x"1" | x"3" | x"5" => null;   -- CMP, CPX, BIT
                        when x"7" | x"F"        => state <= S_WRITE;
                        when x"E"               => x <= result;
                        when others             => a <= result;
                     end case;
                     if lo = x"9" or lo = x"B" then        -- ADC, ADD
                        fh <= low_sum(4);
                     end if;
                  end if;
               end if;

            when S_WRITE =>
               state <= S_WAIT;

            when S_RELATIVE =>
               t     <= rom_q;
               state <= S_WAIT;
               if fc = not ir(0) then
                  state <= S_BRANCH;
               end if;

            when S_BRANCH =>
               if hi /= x"2" or hit = '1' then
                  pc <= pc + unsigned(resize(signed(t), 11));
               end if;
               state <= S_WAIT;

            when S_PUSH =>
               sp   <= sp - 1;
               step <= step + 1;
               if (trap = '1' and step = 4) or (trap = '0' and step = 1) then
                  if trap = '1' then
                     fi    <= '1';
                     state <= S_VECTOR;
                  elsif hi = x"A" then
                     state <= S_BRANCH;
                  else
                     pc    <= ea;
                     state <= S_WAIT;
                  end if;
               end if;

            when S_PULL =>
               sp    <= sp + 1;
               state <= S_PULL_2;

            when S_PULL_2 =>
               step  <= step + 1;
               state <= S_PULL;
               case step is
                  when "000" =>
                     fh <= ram_q(4);
                     fi <= ram_q(3);
                     fn <= ram_q(2);
                     fz <= ram_q(1);
                     fc <= ram_q(0);
                  when "001"  => a <= ram_q;
                  when "010"  => x <= ram_q;
                  when "011"  => pc(10 downto 8) <= unsigned(ram_q(2 downto 0));
                  when others =>
                     pc(7 downto 0) <= unsigned(ram_q);
                     state          <= S_WAIT;
               end case;

            when S_VECTOR =>
               -- 7F8 timer, 7FA INT, 7FC SWI, 7FE reset
               rom("11111111" & vector & '0', S_VECTOR_2);

            when S_VECTOR_2 =>
               if rom_addr(0) = '0' then
                  pc(10 downto 8) <= unsigned(rom_q(2 downto 0));
                  rom(rom_addr(10 downto 1) & '1', S_VECTOR_2);
               else
                  pc(7 downto 0) <= unsigned(rom_q);
                  state          <= S_WAIT;
               end if;

            when S_ROM =>
               if fetched = '1' then
                  o_rom_req <= '0';
                  rom_q     <= fetch;
                  if back /= S_BYTE_2 then
                     t <= fetch;
                  end if;
                  state <= back;
               end if;
         end case;

         if i_ce = '1' and owed /= -32 then
            owed <= owed + pay - 1;
         else
            owed <= owed + pay;
         end if;

         if i_reset = '1' then
            state     <= S_RESET;
            o_rom_req <= '0';
            fi        <= '1';
            sp        <= (others => '1');
            a         <= (others => '0');
            x         <= (others => '0');
            int_due   <= '0';
            owed      <= (others => '0');
         end if;
      end if;
   end process;

end architecture;
