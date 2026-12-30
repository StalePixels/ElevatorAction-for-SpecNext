-- Elevator Action for SpecNext
-- SPDX-License-Identifier: MPL-2.0
--
-- The game file, from the shell's download port.
--
-- A game file has its ROMs in one block, ioctl_index 0, in this order:
--   0x00000 to 0x07FFF  main program: ic69, 68, 67, 66, 65, 64, 55, 54
--   0x08000 to 0x0FFFF  graphics: ic1 to ic8
--   0x10000 to 0x11FFF  sound program: ic70, ic71
--   0x12000 to 0x127FF  microcontroller: ba3.11
--   0x12800 to 0x128FF  priority PROM: eb16.22
-- All but the PROM go to the same addresses of the SRAM. games/ has the
-- template. The shell then sends the DIP switches, three bytes with
-- ioctl_index 254: the board's switch blocks A, B and C as the program reads
-- them.
--
-- o_ready says that a whole game is there: every byte once and in order, no
-- more and no fewer, and then the DIP switches. The shell sends those only
-- when the file is good, so a load that stops half way, or is for another
-- core, leaves o_ready at 0, also after a reset of the core.
--
-- The program reads its switches when it starts, so o_restart asks for a
-- reset when a new setting differs from the old one.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity elevator_loader is
   port (
      i_clk          : in  std_logic;

      ioctl_download : in  std_logic;
      ioctl_index    : in  std_logic_vector(7 downto 0);
      ioctl_addr     : in  std_logic_vector(26 downto 0);
      ioctl_dout     : in  std_logic_vector(7 downto 0);
      ioctl_wr       : in  std_logic;

      o_addr         : out std_logic_vector(16 downto 0) := (others => '0');
      o_data         : out std_logic_vector(7 downto 0) := (others => '0');
      o_sram_we      : out std_logic := '0';
      o_prom_we      : out std_logic := '0';

      o_dip_a        : out std_logic_vector(7 downto 0);
      o_dip_b        : out std_logic_vector(7 downto 0);
      o_dip_c        : out std_logic_vector(7 downto 0);
      o_ready        : out std_logic;
      o_restart      : out std_logic
   );
end entity;

architecture rtl of elevator_loader is

   constant PROM      : natural := 16#12800#;
   constant LAST      : natural := 16#128FF#;
   constant INDEX_ROM : std_logic_vector(7 downto 0) := x"00";
   constant INDEX_DIP : std_logic_vector(7 downto 0) := x"FE";

   type dips_t is array (0 to 2) of std_logic_vector(7 downto 0);

   signal addr     : unsigned(26 downto 0);
   signal expected : unsigned(16 downto 0) := (others => '0');
   signal whole    : std_logic := '0';
   signal ready    : std_logic := '0';
   signal restart  : std_logic := '0';
   signal dips     : dips_t := (x"7F", x"00", x"FF");

begin

   addr      <= unsigned(ioctl_addr);
   o_dip_a   <= dips(0);
   o_dip_b   <= dips(1);
   o_dip_c   <= dips(2);
   o_ready   <= ready;
   o_restart <= restart;

   process (i_clk)
      variable here : std_logic;
   begin
      if rising_edge(i_clk) then
         o_sram_we <= '0';
         o_prom_we <= '0';
         o_addr    <= ioctl_addr(16 downto 0);
         o_data    <= ioctl_dout;

         if ioctl_download = '0' then
            restart <= '0';
         end if;

         if ioctl_wr = '1' and ioctl_index = INDEX_ROM then
            ready <= '0';
            whole <= '0';
            here  := '0';
            if addr = 0 or (addr = expected and expected /= 0) then
               here := '1';
            end if;
            if here = '1' and addr <= LAST then
               expected <= addr(16 downto 0) + 1;
               if addr = LAST then
                  whole <= '1';
               end if;
               if addr >= PROM then
                  o_prom_we <= '1';
               else
                  o_sram_we <= '1';
               end if;
            else
               -- not this core's file: nothing counts until address 0 again
               expected <= (others => '0');
            end if;
         end if;

         if ioctl_wr = '1' and ioctl_index = INDEX_DIP and addr < 3 then
            for i in 0 to 2 loop
               if addr(1 downto 0) = i then
                  dips(i) <= ioctl_dout;
                  if ioctl_dout /= dips(i) then
                     restart <= '1';
                  end if;
               end if;
            end loop;
            if addr = 2 then
               ready <= whole;
            end if;
         end if;
      end if;
   end process;

end architecture;
