-- Elevator Action for SpecNext
-- SPDX-License-Identifier: MPL-2.0
--
-- The board's four AY-3-8910 sound chips, in one: a small sequencer does the
-- work of all four in turn, with their registers and counters in LUT RAM.
--
-- The chips run at 1.5 MHz and count at an eighth of it, 187.5 kHz. i_tick
-- starts a round at that rate, and a round takes 220 clocks at most. Each
-- chip has five counters: tones A, B and C, noise, and the envelope, which
-- counts in every second round.
--
-- A chip's output is a current that its volume steps let through, into a
-- 1 kilohm load. Chip 0 has a load for each channel. Chips 1 to 3 have their
-- three channels tied together on one, so loud channels push each other down.
-- With G the conductance of what is on, the voltage is G / (G + load), and a
-- serial divider works it out. The steps are the ones in MAME's ay8910
-- device, in units of 0.5 microsiemens.
--
-- o_level is the sum of the four, with chip 0's channels at 0.312 each, chips
-- 1 and 2 at 0.5, and chip 3 at 1. 4096 is a voltage of 1.
--
-- The ports of the chips are the board's business: elevator_board and
-- elevator_sound keep them. In a reset the registers clear, one a clock.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity elevator_psg is
   port (
      i_clk   : in  std_logic;
      i_reset : in  std_logic;
      i_tick  : in  std_logic;

      -- one clock for each write; chip and register
      i_we    : in  std_logic;
      i_addr  : in  std_logic_vector(5 downto 0);
      i_data  : in  std_logic_vector(7 downto 0);

      o_level : out unsigned(12 downto 0) := (others => '0')
   );
end entity;

architecture rtl of elevator_psg is

   -- what a volume step lets through
   function step (volume : std_logic_vector(3 downto 0)) return natural is
   begin
      case volume is
         when x"0"   => return 125;
         when x"1"   => return 133;
         when x"2"   => return 135;
         when x"3"   => return 138;
         when x"4"   => return 143;
         when x"5"   => return 149;
         when x"6"   => return 158;
         when x"7"   => return 178;
         when x"8"   => return 191;
         when x"9"   => return 235;
         when x"A"   => return 281;
         when x"B"   => return 337;
         when x"C"   => return 417;
         when x"D"   => return 509;
         when x"E"   => return 665;
         when others => return 855;
      end case;
   end function;

   constant LOAD : natural := 2001;

   type state_t is (S_IDLE, S_LOAD, S_SHAPE, S_LOW, S_HIGH, S_SAVE_LOW, S_SAVE_HIGH,
                    S_ENABLE, S_VOLUME, S_ADD, S_DIVIDE, S_SUM, S_SAVE);

   signal state     : state_t := S_IDLE;
   signal chip      : unsigned(1 downto 0) := "00";
   signal counter   : unsigned(2 downto 0) := "000";   -- 0 to 2 tones, 3 noise, 4 envelope
   signal voice     : unsigned(1 downto 0) := "00";
   signal odd_round : std_logic := '0';
   signal clear     : unsigned(5 downto 0) := (others => '0');

   signal reg_we    : std_logic;
   signal reg_wr    : std_logic_vector(5 downto 0);
   signal reg_in    : std_logic_vector(7 downto 0);
   signal reg_rd    : std_logic_vector(3 downto 0);
   signal reg_addr  : std_logic_vector(5 downto 0);
   signal reg_q     : std_logic_vector(7 downto 0);
   signal shaped    : std_logic_vector(3 downto 0) := (others => '1');   -- register 13 written

   signal cnt_we    : std_logic;
   signal cnt_addr  : std_logic_vector(5 downto 0);
   signal cnt_in    : std_logic_vector(7 downto 0);
   signal cnt_q     : std_logic_vector(7 downto 0);
   signal period    : unsigned(7 downto 0);
   signal next_low  : unsigned(7 downto 0) := (others => '0');
   signal next_high : unsigned(7 downto 0) := (others => '0');
   signal carry     : std_logic := '0';
   signal less      : std_logic := '0';
   signal over      : std_logic := '0';

   -- one chip's flags and shift register, which wait in a table for their turn
   signal tone      : std_logic_vector(2 downto 0) := (others => '0');
   signal divided   : std_logic := '0';
   signal noise     : std_logic_vector(16 downto 0) := (others => '0');
   signal env       : unsigned(3 downto 0) := (others => '0');
   signal attack    : std_logic := '0';
   signal hold      : std_logic := '0';
   signal alternate : std_logic := '0';
   signal holding   : std_logic := '0';
   signal kept_in   : std_logic_vector(28 downto 0);
   signal kept_q    : std_logic_vector(28 downto 0);
   signal kept_we   : std_logic;
   signal chip_slv  : std_logic_vector(1 downto 0);

   signal enable    : std_logic_vector(5 downto 0) := (others => '0');
   signal volume    : std_logic_vector(3 downto 0) := (others => '0');
   signal total     : unsigned(11 downto 0) := (others => '0');
   signal rest      : unsigned(12 downto 0) := (others => '0');
   signal divisor   : unsigned(12 downto 0);
   signal doubled   : unsigned(13 downto 0);
   signal quotient  : unsigned(11 downto 0) := (others => '0');
   signal bits      : unsigned(3 downto 0) := (others => '0');
   signal sum       : unsigned(12 downto 0) := (others => '0');

begin

   ------------------------------------------------------------------
   -- registers, counters and the rest of each chip
   ------------------------------------------------------------------

   chip_slv <= std_logic_vector(chip);
   reg_we   <= i_we or i_reset;
   reg_wr   <= std_logic_vector(clear) when i_reset = '1' else i_addr;
   reg_in   <= x"00" when i_reset = '1' else i_data;

   process (state, counter, voice)
   begin
      reg_rd <= x"7";
      case state is
         when S_SHAPE => reg_rd <= x"D";
         when S_LOW =>
            case counter is
               when "011"  => reg_rd <= x"6";
               when "100"  => reg_rd <= x"B";
               when others => reg_rd <= '0' & std_logic_vector(counter(1 downto 0)) & '0';
            end case;
         when S_HIGH =>
            case counter is
               when "011"  => reg_rd <= x"6";
               when "100"  => reg_rd <= x"C";
               when others => reg_rd <= '0' & std_logic_vector(counter(1 downto 0)) & '1';
            end case;
         when S_VOLUME => reg_rd <= "10" & std_logic_vector(voice);
         when others   => null;
      end case;
   end process;

   reg_addr <= chip_slv & reg_rd;

   regs : entity work.elevator_table2
   generic map (ADDR_BITS => 6, DATA_BITS => 8)
   port map (i_clk => i_clk, i_we => reg_we, i_addr_w => reg_wr, i_data => reg_in,
             i_addr_r => reg_addr, o_data => reg_q);

   cnt_we   <= '1' when state = S_SAVE_LOW or state = S_SAVE_HIGH else '0';
   cnt_addr <= chip_slv & std_logic_vector(counter) & '1' when state = S_HIGH or state = S_SAVE_HIGH else
               chip_slv & std_logic_vector(counter) & '0';
   cnt_in   <= x"00" when over = '1' else
               std_logic_vector(next_low) when state = S_SAVE_LOW else std_logic_vector(next_high);

   counters : entity work.elevator_table
   generic map (ADDR_BITS => 6, DATA_BITS => 8)
   port map (i_clk => i_clk, i_we => cnt_we, i_addr => cnt_addr, i_data => cnt_in, o_data => cnt_q);

   -- the bits of each period register that the chip has
   process (state, counter, reg_q)
   begin
      period <= unsigned(reg_q);
      if state = S_HIGH then
         if counter = 3 then
            period <= (others => '0');
         elsif counter /= 4 then
            period(7 downto 4) <= "0000";
         end if;
      elsif counter = 3 then
         period(7 downto 5) <= "000";
      end if;
   end process;

   kept_we <= '1' when state = S_SAVE else '0';
   kept_in <= tone & divided & noise & std_logic_vector(env) & attack & hold & alternate & holding;

   kept : entity work.elevator_table
   generic map (ADDR_BITS => 2, DATA_BITS => 29)
   port map (i_clk => i_clk, i_we => kept_we, i_addr => chip_slv, i_data => kept_in, o_data => kept_q);

   ------------------------------------------------------------------
   -- a round
   ------------------------------------------------------------------

   divisor <= resize(total, 13) + LOAD;
   doubled <= rest & '0';

   process (i_clk)
      variable sum_low  : unsigned(8 downto 0);
      variable sum_high : unsigned(7 downto 0);
      variable on_1     : std_logic;
      variable now      : std_logic_vector(3 downto 0);
   begin
      if rising_edge(i_clk) then
         case state is
            when S_IDLE =>
               chip <= "00";
               sum  <= (others => '0');
               if i_tick = '1' then
                  odd_round <= not odd_round;
                  state     <= S_LOAD;
               end if;

            when S_LOAD =>
               tone      <= kept_q(28 downto 26);
               divided   <= kept_q(25);
               noise     <= kept_q(24 downto 8);
               env       <= unsigned(kept_q(7 downto 4));
               attack    <= kept_q(3);
               hold      <= kept_q(2);
               alternate <= kept_q(1);
               holding   <= kept_q(0);
               counter   <= "000";
               state     <= S_SHAPE;

            when S_SHAPE =>
               if shaped(to_integer(chip)) = '1' then
                  shaped(to_integer(chip)) <= '0';
                  env     <= (others => '1');
                  holding <= '0';
                  attack  <= reg_q(2);
                  if reg_q(3) = '1' then
                     hold      <= reg_q(0);
                     alternate <= reg_q(1);
                  else
                     hold      <= '1';
                     alternate <= reg_q(2);
                  end if;
               end if;
               -- the shift register never leaves 0, so it starts from 1
               if noise = (16 downto 0 => '0') then
                  noise(0) <= '1';
               end if;
               state <= S_LOW;

            -- count, and compare with the period, low byte first
            when S_LOW =>
               sum_low  := ('0' & unsigned(cnt_q)) + 1;
               next_low <= sum_low(7 downto 0);
               carry    <= sum_low(8);
               less     <= '0';
               if sum_low(7 downto 0) < period then
                  less <= '1';
               end if;
               state <= S_HIGH;

            when S_HIGH =>
               sum_high := unsigned(cnt_q);
               if carry = '1' then
                  sum_high := sum_high + 1;
               end if;
               next_high <= sum_high;
               over      <= '1';
               if sum_high < period or (sum_high = period and less = '1') then
                  over <= '0';
               end if;
               state <= S_SAVE_LOW;

            when S_SAVE_LOW =>
               state <= S_SAVE_HIGH;

            when S_SAVE_HIGH =>
               counter <= counter + 1;
               state   <= S_LOW;
               case counter is
                  when "000" | "001" | "010" =>
                     tone(to_integer(counter(1 downto 0))) <= tone(to_integer(counter(1 downto 0))) xor over;
                  when "011" =>
                     divided <= divided xor over;
                     if over = '1' and divided = '1' then
                        noise <= (noise(0) xor noise(3)) & noise(16 downto 1);
                     end if;
                     if odd_round = '1' then
                        state <= S_ENABLE;
                     end if;
                  when others =>
                     if over = '1' and holding = '0' then
                        env <= env - 1;
                        if env = 0 then
                           attack  <= attack xor alternate;
                           holding <= hold;
                           if hold = '1' then
                              env <= (others => '0');
                           end if;
                        end if;
                     end if;
                     state <= S_ENABLE;
               end case;

            when S_ENABLE =>
               enable <= reg_q(5 downto 0);
               voice  <= "00";
               total  <= (others => '0');
               state  <= S_VOLUME;

            when S_VOLUME =>
               on_1 := (tone(0) or enable(0)) and (noise(0) or enable(3));
               now  := reg_q(3 downto 0);
               if reg_q(4) = '1' then
                  now := std_logic_vector(env) xor (3 downto 0 => attack);
               end if;
               if on_1 = '0' then
                  now := "0000";
               end if;
               volume <= now;
               -- the next voice's bits come to place 0
               tone   <= tone(0) & tone(2 downto 1);
               enable <= enable(3) & enable(5 downto 4) & enable(0) & enable(2 downto 1);
               state  <= S_ADD;

            when S_ADD =>
               total    <= total + step(volume);
               voice    <= voice + 1;
               quotient <= (others => '0');
               bits     <= (others => '0');
               state    <= S_DIVIDE;
               if chip /= 0 and voice /= 2 then
                  state <= S_VOLUME;
               end if;

            when S_DIVIDE =>
               bits <= bits + 1;
               if bits = 0 then
                  rest <= resize(total, 13);
               else
                  if doubled >= divisor then
                     rest     <= resize(doubled - divisor, 13);
                     quotient <= quotient(10 downto 0) & '1';
                  else
                     rest     <= doubled(12 downto 0);
                     quotient <= quotient(10 downto 0) & '0';
                  end if;
               end if;
               if bits = 12 then
                  state <= S_SUM;
               end if;

            when S_SUM =>
               total <= (others => '0');
               state <= S_SAVE;
               case chip is
                  when "00" =>
                     sum <= sum + quotient(11 downto 2) + quotient(11 downto 4);
                     if voice /= 3 then
                        state <= S_VOLUME;
                     end if;
                  when "11"   => sum <= sum + quotient;
                  when others => sum <= sum + quotient(11 downto 1);
               end case;

            when S_SAVE =>
               chip  <= chip + 1;
               state <= S_LOAD;
               if chip = 3 then
                  o_level <= sum;
                  state   <= S_IDLE;
               end if;
         end case;

         clear <= clear + 1;
         if i_we = '1' and i_addr(3 downto 0) = x"D" then
            shaped(to_integer(unsigned(i_addr(5 downto 4)))) <= '1';
         end if;
         if i_reset = '1' then
            shaped <= (others => '1');
         end if;
      end if;
   end process;

end architecture;
