-- Elevator Action for SpecNext
-- SPDX-License-Identifier: MPL-2.0
--
-- The game's ROMs in the board's SRAM, a byte at a time, for four readers and
-- the loader. They are in the first 76 KB, at the addresses of the game file
-- (elevator_loader).
--
-- A reader sets its request for one clock, with its address steady from then
-- on. Its data then stays until its next request. Reader 0
-- goes first, then 1, 2 and 3. An access takes 6 clocks at most, so reader 0
-- waits 12 at most.

library ieee;
use ieee.std_logic_1164.all;

entity elevator_sram is
   port (
      i_clk       : in  std_logic;

      i_load      : in  std_logic;                        -- one clock for each byte
      i_load_addr : in  std_logic_vector(16 downto 0);
      i_load_data : in  std_logic_vector(7 downto 0);
      o_load_wait : out std_logic;

      i_req       : in  std_logic_vector(3 downto 0);
      i_addr_0    : in  std_logic_vector(16 downto 0);
      i_addr_1    : in  std_logic_vector(16 downto 0);
      i_addr_2    : in  std_logic_vector(16 downto 0);
      i_addr_3    : in  std_logic_vector(16 downto 0);
      o_ack_3     : out std_logic := '0';                 -- with reader 3's data
      o_data_0    : out std_logic_vector(7 downto 0) := (others => '0');
      o_data_1    : out std_logic_vector(7 downto 0) := (others => '0');
      o_data_2    : out std_logic_vector(7 downto 0) := (others => '0');
      o_data_3    : out std_logic_vector(7 downto 0) := (others => '0');

      -- the shell's port
      sram_ready  : in  std_logic;
      sram_req    : out std_logic;
      sram_we     : out std_logic;
      sram_addr   : out std_logic_vector(20 downto 0);
      sram_be     : out std_logic_vector(1 downto 0);
      sram_din    : out std_logic_vector(15 downto 0);
      sram_done   : in  std_logic;
      sram_dout   : in  std_logic_vector(15 downto 0)
   );
end entity;

architecture rtl of elevator_sram is

   type state_t is (S_IDLE, S_ASK, S_WAIT);

   signal state     : state_t := S_IDLE;
   signal due       : std_logic_vector(3 downto 0) := (others => '0');
   signal who       : std_logic_vector(3 downto 0) := (others => '0');
   signal load_due  : std_logic := '0';
   signal load_addr : std_logic_vector(16 downto 0) := (others => '0');
   signal load_data : std_logic_vector(7 downto 0) := (others => '0');
   signal write     : std_logic := '0';
   signal addr      : std_logic_vector(16 downto 0) := (others => '0');
   signal byte      : std_logic_vector(7 downto 0);

begin

   sram_req    <= '1' when state = S_ASK else '0';
   sram_we     <= write;
   sram_addr   <= "00000" & addr(16 downto 1);
   sram_be     <= addr(0) & not addr(0);
   sram_din    <= load_data & load_data;
   o_load_wait <= load_due;

   byte <= sram_dout(7 downto 0) when addr(0) = '0' else sram_dout(15 downto 8);

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         o_ack_3 <= '0';

         case state is
            when S_IDLE =>
               who   <= "0000";
               write <= '0';
               if due /= "0000" or load_due = '1' then
                  state <= S_ASK;
               end if;
               if due(0) = '1' then
                  who    <= "0001";
                  due(0) <= '0';
                  addr   <= i_addr_0;
               elsif due(1) = '1' then
                  who    <= "0010";
                  due(1) <= '0';
                  addr   <= i_addr_1;
               elsif due(2) = '1' then
                  who    <= "0100";
                  due(2) <= '0';
                  addr   <= i_addr_2;
               elsif due(3) = '1' then
                  who    <= "1000";
                  due(3) <= '0';
                  addr   <= i_addr_3;
               else
                  write <= load_due;
                  addr  <= load_addr;
               end if;

            when S_ASK =>
               if sram_ready = '1' then
                  state <= S_WAIT;
               end if;

            when S_WAIT =>
               if sram_done = '1' then
                  state <= S_IDLE;
                  if write = '1' then
                     load_due <= '0';
                  end if;
                  if who(0) = '1' then
                     o_data_0 <= byte;
                  end if;
                  if who(1) = '1' then
                     o_data_1 <= byte;
                  end if;
                  if who(2) = '1' then
                     o_data_2 <= byte;
                  end if;
                  if who(3) = '1' then
                     o_ack_3  <= '1';
                     o_data_3 <= byte;
                  end if;
               end if;
         end case;

         for i in 0 to 3 loop
            if i_req(i) = '1' then
               due(i) <= '1';
            end if;
         end loop;
         if i_load = '1' then
            load_due  <= '1';
            load_addr <= i_load_addr;
            load_data <= i_load_data;
         end if;
      end if;
   end process;

end architecture;
