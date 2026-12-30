-- Elevator Action for SpecNext
-- SPDX-License-Identifier: MPL-2.0
--
-- A small memory in LUTs with an address to write, on the clock, and one to
-- read, without one. It holds zeros until something writes it.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity elevator_table2 is
   generic (
      ADDR_BITS : positive;
      DATA_BITS : positive
   );
   port (
      i_clk     : in  std_logic;
      i_we      : in  std_logic;
      i_addr_w  : in  std_logic_vector(ADDR_BITS - 1 downto 0);
      i_data    : in  std_logic_vector(DATA_BITS - 1 downto 0);
      i_addr_r  : in  std_logic_vector(ADDR_BITS - 1 downto 0);
      o_data    : out std_logic_vector(DATA_BITS - 1 downto 0)
   );
end entity;

architecture rtl of elevator_table2 is

   type mem_t is array (0 to 2 ** ADDR_BITS - 1) of std_logic_vector(0 downto 0);

begin

   -- a memory for each bit: ISE packs wider ones into LUT RAMs with an output
   -- that goes nowhere, and warns about it
   bits : for i in 0 to DATA_BITS - 1 generate

      signal mem : mem_t := (others => "0");

      attribute ram_style : string;
      attribute ram_style of mem : signal is "distributed";

   begin

      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if i_we = '1' then
               mem(to_integer(unsigned(i_addr_w))) <= i_data(i downto i);
            end if;
         end if;
      end process;

      o_data(i downto i) <= mem(to_integer(unsigned(i_addr_r)));

   end generate;

end architecture;
