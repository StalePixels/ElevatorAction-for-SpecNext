-- Elevator Action for SpecNext
-- SPDX-License-Identifier: MPL-2.0
--
-- The sound half of the board: a Z80 at 3 MHz, the four sound chips, the
-- sample DAC and the mixer.
--
--   0000 to 1FFF  program ROM
--   4000 to 43FF  RAM
--   4800 to 4807  sound chips 1 to 3: an even address picks a register, an
--                 odd one writes it. The program does not read them.
--   5000          read: the command, which also takes it. write: clear its bit 7
--   5001          read: bit 3 a command waits, bit 2 the second signal.
--                 write: clear the second signal
--   others        read as 0; the program looks at E000 for a test ROM
--
-- A command from the main CPU gives an NMI when bit 0 of chip 3's port B is
-- 0, and the second signal gives one always. The interrupt comes 36.6 times
-- a second and stays until the CPU takes it.
--
-- Chip 0 belongs to the main CPU, which writes it through i_main_we. Chip 1's
-- port A is the sample DAC and its port B, turned round, the DAC's volume.
-- Chip 2's port A has four bits for the main CPU. Chip 3's port A can switch
-- capacitors to its output; the program leaves them off, so they are not
-- here.
--
-- The volume is a ladder of resistors that is within 2% of a plain binary
-- one, which is what this does. The levels of the parts to each other are
-- the ones in MAME's taitosj driver.
--
-- Samples go out at 46.875 kHz, the mean of four rounds of the sound chips,
-- with a high-pass filter at 7 Hz in place of the board's output capacitor.
-- While the main CPU has the sound off, the mixer gets the level of silent
-- chips, so there is no click when it turns the sound on.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity elevator_sound is
   port (
      i_clk        : in  std_logic;
      i_reset      : in  std_logic;
      i_ce         : in  std_logic;   -- 3 MHz

      -- the main CPU's side
      i_command_we : in  std_logic;   -- one clock
      i_second_we  : in  std_logic;
      i_main_we    : in  std_logic;   -- chip 0, register i_main_reg
      i_main_reg   : in  std_logic_vector(3 downto 0);
      i_main_data  : in  std_logic_vector(7 downto 0);
      i_enable     : in  std_logic;
      o_status     : out std_logic_vector(3 downto 0);

      -- the ROM in the SRAM
      o_rom_req    : out std_logic := '0';
      o_rom_addr   : out std_logic_vector(12 downto 0);
      i_rom_data   : in  std_logic_vector(7 downto 0);

      o_audio      : out std_logic_vector(15 downto 0) := (others => '0')
   );
end entity;

architecture rtl of elevator_sound is

   -- clocks of 52.5 MHz
   constant TICK_CLOCKS : natural := 280;          -- 187.5 kHz
   constant IRQ_TICKS   : natural := 5120;         -- 36.6 Hz

   -- o_level of elevator_psg with every channel off
   constant SILENT      : natural := 1517;

   signal reset_n    : std_logic := '0';
   signal ce_d       : std_logic := '0';

   signal m1_n       : std_logic;
   signal mreq_n     : std_logic;
   signal iorq_n     : std_logic;
   signal rd_n       : std_logic;
   signal wr_n       : std_logic;
   signal cpu_a      : std_logic_vector(15 downto 0);
   signal cpu_do     : std_logic_vector(7 downto 0);
   signal a          : std_logic_vector(15 downto 0) := (others => '0');
   signal a_d        : std_logic_vector(15 downto 0) := (others => '0');
   signal do         : std_logic_vector(7 downto 0) := (others => '0');
   signal di         : std_logic_vector(7 downto 0) := (others => '0');
   signal mem_wr     : std_logic := '0';
   signal mem_wr_d   : std_logic := '0';
   signal mem_rd     : std_logic := '0';
   signal mem_rd_d   : std_logic := '0';
   signal strobe     : std_logic;
   signal int_n      : std_logic := '1';
   signal nmi_n      : std_logic := '1';

   signal ram_we     : std_logic;
   signal ram_q      : std_logic_vector(7 downto 0);

   signal command    : std_logic_vector(7 downto 0) := (others => '0');
   signal waiting    : std_logic := '0';
   signal second     : std_logic := '0';

   type latch_t is array (1 to 3) of std_logic_vector(3 downto 0);
   signal latch      : latch_t := (others => (others => '0'));
   signal which      : natural range 0 to 3;
   signal chip_due   : std_logic := '0';
   signal psg_we     : std_logic := '0';
   signal psg_addr   : std_logic_vector(5 downto 0) := (others => '0');
   signal psg_data   : std_logic_vector(7 downto 0) := (others => '0');
   signal level      : unsigned(12 downto 0);

   signal dac        : std_logic_vector(7 downto 0) := (others => '1');
   signal volume     : std_logic_vector(7 downto 0) := (others => '1');
   signal status     : std_logic_vector(3 downto 0) := (others => '1');
   signal nmi_off    : std_logic := '1';
   signal out_1a     : std_logic := '0';
   signal out_1b     : std_logic := '0';
   signal out_2a     : std_logic := '0';

   signal tick_count : unsigned(8 downto 0) := (others => '0');
   signal irq_count  : unsigned(12 downto 0) := (others => '0');
   signal tick       : std_logic := '0';
   signal quarter    : unsigned(1 downto 0) := "00";

   signal wave       : signed(8 downto 0) := (others => '0');
   signal loud       : std_logic_vector(7 downto 0) := (others => '0');
   signal played     : signed(11 downto 0) := (others => '0');
   signal sample     : signed(14 downto 0) := to_signed(SILENT, 15);
   signal mean       : signed(16 downto 0) := (others => '0');
   signal whole      : signed(16 downto 0) := (others => '0');
   signal base       : signed(26 downto 0) := to_signed(SILENT * 4 * 1024, 27);
   signal swing      : signed(17 downto 0) := (others => '0');
   signal due        : std_logic_vector(1 downto 0) := "00";

begin

   ------------------------------------------------------------------
   -- CPU
   ------------------------------------------------------------------

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         reset_n   <= not i_reset;
         ce_d      <= i_ce;
         o_rom_req <= ce_d;
      end if;
   end process;

   cpu : entity work.T80sed
   port map (
      RESET_n => reset_n,
      CLK_n   => i_clk,
      CLKEN   => i_ce,
      WAIT_n  => '1',
      INT_n   => int_n,
      NMI_n   => nmi_n,
      BUSRQ_n => '1',
      M1_n    => m1_n,
      MREQ_n  => mreq_n,
      IORQ_n  => iorq_n,
      RD_n    => rd_n,
      WR_n    => wr_n,
      RFSH_n  => open,
      HALT_n  => open,
      BUSAK_n => open,
      A       => cpu_a,
      DI      => di,
      DO      => cpu_do
   );

   -- The T80 has an asynchronous reset, which must not reach the block RAMs, so
   -- its bus goes through registers without one.
   process (i_clk)
   begin
      if rising_edge(i_clk) then
         a        <= cpu_a;
         a_d      <= a;
         do       <= cpu_do;
         mem_wr   <= not mreq_n and not wr_n;
         mem_wr_d <= mem_wr;
         mem_rd   <= not mreq_n and not rd_n;
         mem_rd_d <= mem_rd;
      end if;
   end process;

   strobe     <= mem_wr and not mem_wr_d;
   o_rom_addr <= a(12 downto 0);

   ram_we <= mem_wr when a(15 downto 11) = "01000" else '0';

   -- 2 KB, of which the board has the lower half
   ram : entity work.elevator_ram1
   generic map (ADDR_BITS => 11, DATA_BITS => 8)
   port map (
      i_clk  => i_clk,
      i_we   => ram_we,
      i_addr => a(10 downto 0),
      i_data => do,
      o_data => ram_q
   );

   -- a_d is for the address that the RAM's data belongs to. With a in its
   -- place, Vivado drives the RAM's enable from the T80's own address
   -- register, ahead of the registers above.
   process (i_clk)
   begin
      if rising_edge(i_clk) then
         di <= x"00";
         if iorq_n = '0' then
            di <= x"FF";
         elsif a_d(15 downto 13) = "000" then
            di <= i_rom_data;
         elsif a_d(15 downto 11) = "01000" then
            di <= ram_q;
         elsif a_d(15 downto 11) = "01010" then
            if a_d(0) = '0' then
               di <= command;
            else
               di <= "0000" & waiting & second & "11";
            end if;
         end if;
      end if;
   end process;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if i_command_we = '1' then
            command <= i_main_data;
            waiting <= '1';
         elsif a(15 downto 11) = "01010" and a(0) = '0' then
            if mem_rd = '1' and mem_rd_d = '0' then
               waiting <= '0';
            elsif strobe = '1' then
               command(7) <= '0';
            end if;
         end if;
         if i_second_we = '1' then
            second <= i_main_data(0);
         elsif strobe = '1' and a(15 downto 11) = "01010" and a(0) = '1' then
            second <= '0';
         end if;

         nmi_n <= not ((waiting and not nmi_off) or second);

         if tick = '1' and irq_count = IRQ_TICKS - 1 then
            int_n <= '0';
         elsif m1_n = '0' and iorq_n = '0' then
            int_n <= '1';
         end if;

         if i_reset = '1' then
            waiting <= '0';
            second  <= '0';
            int_n   <= '1';
         end if;
      end if;
   end process;

   ------------------------------------------------------------------
   -- the sound chips
   ------------------------------------------------------------------

   which <= 3 when a(2) = '1' else 2 when a(1) = '1' else 1;

   -- the ports: 1 on every pin while a port is an input
   process (i_clk)
   begin
      if rising_edge(i_clk) then
         psg_we <= '0';
         if strobe = '1' and a(15 downto 11) = "01001" then
            if a(0) = '0' then
               latch(which) <= do(3 downto 0);
            else
               chip_due <= '1';
               case latch(which) is
                  when x"7" =>
                     case which is
                        when 1      => out_1a <= do(6);
                                       out_1b <= do(7);
                        when 2      => out_2a <= do(6);
                        when others => null;
                     end case;
                  when x"E" =>
                     case which is
                        when 1      => dac    <= do;
                        when 2      => status <= do(7 downto 4);
                        when others => null;
                     end case;
                  when x"F" =>
                     case which is
                        when 1      => volume  <= do;
                        when 3      => nmi_off <= do(0);
                        when others => null;
                     end case;
                  when others => null;
               end case;
            end if;
         end if;

         if i_main_we = '1' then
            psg_we   <= '1';
            psg_addr <= "00" & i_main_reg;
            psg_data <= i_main_data;
         elsif chip_due = '1' then
            chip_due <= '0';
            psg_we   <= '1';
            psg_addr <= std_logic_vector(to_unsigned(which, 2)) & latch(which);
            psg_data <= do;
         end if;

         if i_reset = '1' then
            out_1a  <= '0';
            out_1b  <= '0';
            out_2a  <= '0';
            nmi_off <= '1';
         end if;
      end if;
   end process;

   o_status <= status when out_2a = '1' else "1111";

   psg : entity work.elevator_psg
   port map (
      i_clk   => i_clk,
      i_reset => i_reset,
      i_tick  => tick,
      i_we    => psg_we,
      i_addr  => psg_addr,
      i_data  => psg_data,
      o_level => level
   );

   ------------------------------------------------------------------
   -- mixer
   ------------------------------------------------------------------

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         tick <= '0';
         if tick_count = TICK_CLOCKS - 1 then
            tick_count <= (others => '0');
            tick       <= '1';
         else
            tick_count <= tick_count + 1;
         end if;
         if tick = '1' then
            if irq_count = IRQ_TICKS - 1 then
               irq_count <= (others => '0');
            else
               irq_count <= irq_count + 1;
            end if;
         end if;

         -- the DAC swings both ways round its middle
         if out_1a = '1' then
            wave <= signed(resize(unsigned(dac), 9)) - 128;
         else
            wave <= to_signed(127, 9);
         end if;
         loud <= (others => '0');
         if out_1b = '1' then
            loud <= not volume;
         end if;
         played <= resize(shift_right(wave * signed('0' & loud), 6), 12);

         sample <= to_signed(SILENT, 15);
         if i_enable = '1' then
            sample <= signed(resize(level, 15)) + resize(played, 15)
                      + resize(shift_right(played, 2), 15);
         end if;

         due <= due(0) & '0';
         if tick = '1' then
            quarter <= quarter + 1;
            mean    <= mean + sample;
            if quarter = 3 then
               whole  <= mean + sample;
               mean   <= (others => '0');
               due(0) <= '1';
            end if;
         end if;
         if due(0) = '1' then
            swing <= resize(whole, 18) - resize(shift_right(base, 10), 18);
         end if;
         if due(1) = '1' then
            base <= base + swing;
            if swing > 8191 then
               o_audio <= x"7FFF";
            elsif swing < -8192 then
               o_audio <= x"8000";
            else
               o_audio <= std_logic_vector(swing(13 downto 0)) & "00";
            end if;
         end if;
      end if;
   end process;

end architecture;
