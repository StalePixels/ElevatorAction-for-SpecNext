-- Elevator Action for SpecNext
-- SPDX-License-Identifier: MPL-2.0
--
-- The Elevator Action board: the main Z80 at 4 MHz with its memory map, the
-- microcontroller at its side, the watchdog, and the video and sound parts.
--
--   0000 to 7FFF  program ROM
--   8000 to 87FF  RAM
--   8800          the microcontroller: read its byte, write one for it
--   8801          read: bit 0 it has not sent, bit 1 it has not taken (as 0)
--   9000 to BFFF  the pictures of the characters and sprites, in RAM
--   C000 to CFFF  RAM, the maps of layers 1 to 3 from C400 on
--   D000 to D0FF  RAM, the column scrolls of the three layers to D05F
--   D100 to D1FF  sprites
--   D200 to D27F  palette
--   D300          write: priority
--   D404          read: the next byte of the graphics ROM
--   D408 to D40D  read: controls, switches, the sound half's status
--   D40E, D40F    sound chip 0: its register number and its data. Its ports
--                 read DIP switch blocks B and C, and the program reads no
--                 other register.
--   D500 to D505  write: scroll registers
--   D506, D507    write: colours
--   D509, D50A    write: address in the graphics ROM
--   D50B, D50C    write: command and second signal to the sound half
--   D50D          write: the watchdog
--   D50E          write: bit 1 sound on. Its ROM bank and coin lock bits do
--                 nothing for this game.
--   D600          write: bits 4 to 7 layers 1 to 3 and sprites on, bit 2 which
--                 half of the sprite RAM. The turns for a cocktail table
--                 are not here.
--
-- The registers from D300 on repeat through their 256 bytes.
--
-- The microcontroller can ask for the main CPU's bus and then read and write
-- the same memory map through a counter of its own. It drives the bus with
-- port B: bit 1 reads the main CPU's byte, 2 sends one, 3 asks for the bus,
-- 4 writes, 5 reads, 6 and 7 load the address. All are active at 0. Its port
-- A is the data for all of that.
--
-- The end of the picture interrupts the main CPU, which takes it once. 128
-- pictures without a write to the watchdog reset the board.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity elevator_board is
   port (
      i_clk       : in  std_logic;   -- 52.5 MHz
      i_reset     : in  std_logic;
      i_show      : in  std_logic;

      -- the ports at D408, D409 and D40B, and the DIP switch blocks
      i_in0       : in  std_logic_vector(7 downto 0);
      i_in1       : in  std_logic_vector(7 downto 0);
      i_in2       : in  std_logic_vector(7 downto 0);
      i_dip_a     : in  std_logic_vector(7 downto 0);
      i_dip_b     : in  std_logic_vector(7 downto 0);
      i_dip_c     : in  std_logic_vector(7 downto 0);

      i_prom_we   : in  std_logic;
      i_load_addr : in  std_logic_vector(7 downto 0);
      i_load_data : in  std_logic_vector(3 downto 0);

      -- the ROMs in the SRAM: main CPU, sound CPU, graphics, microcontroller
      o_rom_req   : out std_logic_vector(3 downto 0);
      o_main_addr : out std_logic_vector(14 downto 0);
      i_main_data : in  std_logic_vector(7 downto 0);
      o_snd_addr  : out std_logic_vector(12 downto 0);
      i_snd_data  : in  std_logic_vector(7 downto 0);
      o_gfx_addr  : out std_logic_vector(14 downto 0);
      i_gfx_data  : in  std_logic_vector(7 downto 0);
      o_mcu_addr  : out std_logic_vector(10 downto 0);
      i_mcu_data  : in  std_logic_vector(7 downto 0);
      i_mcu_ack   : in  std_logic;

      o_ce_pix    : out std_logic;
      o_r         : out std_logic_vector(7 downto 0);
      o_g         : out std_logic_vector(7 downto 0);
      o_b         : out std_logic_vector(7 downto 0);
      o_hsync     : out std_logic;
      o_vsync     : out std_logic;
      o_hblank    : out std_logic;
      o_vblank    : out std_logic;

      o_audio     : out std_logic_vector(15 downto 0)
   );
end entity;

architecture rtl of elevator_board is

   -- 52.5 MHz x 8 / 105 is 4 MHz, x 6 / 105 is 3 MHz. The microcontroller
   -- has 3 MHz / 4, one in 70.
   signal acc_main     : natural range 0 to 104 := 0;
   signal acc_snd      : natural range 0 to 104 := 0;
   signal acc_mcu      : natural range 0 to 69 := 0;
   signal ce_main      : std_logic := '0';
   signal ce_main_d    : std_logic_vector(1 downto 0) := "00";
   signal ce_snd       : std_logic := '0';
   signal ce_mcu       : std_logic := '0';

   signal watchdog     : unsigned(6 downto 0) := (others => '0');
   signal bite         : unsigned(7 downto 0) := (others => '0');   -- clocks of reset to go
   signal reset        : std_logic := '1';
   signal reset_n      : std_logic := '0';

   -- the CPU's own bus
   signal m1_n         : std_logic;
   signal mreq_n       : std_logic;
   signal iorq_n       : std_logic;
   signal rd_n         : std_logic;
   signal wr_n         : std_logic;
   signal cpu_a        : std_logic_vector(15 downto 0);
   signal cpu_do       : std_logic_vector(7 downto 0);
   signal int_n        : std_logic := '1';
   signal busrq_n      : std_logic;
   signal busak_n      : std_logic;

   -- the bus of the board, with the CPU or the microcontroller on it
   signal a            : std_logic_vector(15 downto 0) := (others => '0');
   signal a_d          : std_logic_vector(15 downto 0) := (others => '0');
   signal do           : std_logic_vector(7 downto 0) := (others => '0');
   signal di           : std_logic_vector(7 downto 0) := (others => '0');
   signal wr           : std_logic := '0';
   signal wr_d         : std_logic := '0';
   signal rd           : std_logic := '0';
   signal rd_d         : std_logic := '0';
   signal wr_start     : std_logic;
   signal rd_end       : std_logic;
   signal reg_we       : std_logic_vector(15 downto 0);

   signal at_ram       : std_logic;
   signal at_mcu       : std_logic;
   signal at_char      : std_logic;
   signal at_map       : std_logic;
   signal at_obj       : std_logic;
   signal at_char_d    : std_logic := '0';
   signal at_obj_d     : std_logic := '0';
   signal ram_we       : std_logic;
   signal map_we       : std_logic;
   signal obj_we       : std_logic;
   signal pal_we       : std_logic;
   signal char_we      : std_logic_vector(2 downto 0);
   signal char_place   : unsigned(2 downto 0);
   signal char_plane   : natural range 0 to 2;
   signal char_plane_d : natural range 0 to 2 := 0;
   signal char_addr    : std_logic_vector(11 downto 0);
   signal ram_q        : std_logic_vector(7 downto 0);
   signal map_q        : std_logic_vector(7 downto 0);
   signal obj_q        : std_logic_vector(7 downto 0);
   type planes_t is array (0 to 2) of std_logic_vector(7 downto 0);
   signal char_q       : planes_t;

   -- the registers
   signal scroll       : std_logic_vector(47 downto 0) := (others => '0');
   signal colour       : std_logic_vector(13 downto 0) := (others => '0');
   signal priority     : std_logic_vector(4 downto 0) := (others => '0');
   signal layers       : std_logic_vector(3 downto 0) := (others => '0');
   signal page         : std_logic := '0';
   signal gfx_at       : unsigned(15 downto 0) := (others => '0');
   signal gfx_ask      : std_logic := '0';
   signal sound_on     : std_logic := '0';
   signal ay_reg       : std_logic_vector(3 downto 0) := (others => '0');
   signal status       : std_logic_vector(3 downto 0);
   signal chip_we      : std_logic;

   -- the microcontroller
   signal pa_in        : std_logic_vector(7 downto 0);
   signal pa           : std_logic_vector(7 downto 0);
   signal pb           : std_logic_vector(7 downto 0);
   signal pb_d         : std_logic_vector(5 downto 1) := (others => '1');
   signal pc_in        : std_logic_vector(3 downto 0);
   signal bus_a        : unsigned(15 downto 0) := (others => '1');
   signal to_mcu       : std_logic_vector(7 downto 0) := (others => '1');
   signal from_mcu     : std_logic_vector(7 downto 0) := (others => '1');
   signal sent         : std_logic := '0';   -- the main CPU has sent a byte
   signal taken        : std_logic := '1';   -- the main CPU has taken the last one
   signal mcu_req      : std_logic;
   signal mcu_req_d    : std_logic := '0';

   -- the video part
   signal ce_pix       : std_logic;
   signal draw         : std_logic;
   signal draw_y       : unsigned(7 downto 0);
   signal vblank_start : std_logic;
   signal game         : std_logic;
   signal game_x       : unsigned(7 downto 0);
   signal game_y0      : std_logic;
   signal hsync        : std_logic;
   signal vsync        : std_logic;
   signal hblank       : std_logic;
   signal vblank       : std_logic;
   signal v_map_addr   : std_logic_vector(11 downto 0);
   signal v_map_q      : std_logic_vector(7 downto 0);
   signal v_obj_addr   : std_logic_vector(8 downto 0);
   signal v_obj_at     : std_logic_vector(10 downto 0);
   signal v_obj_q      : std_logic_vector(7 downto 0);
   signal v_char_addr  : std_logic_vector(11 downto 0);
   signal v_char_q     : planes_t;
   signal v_char       : std_logic_vector(23 downto 0);

begin

   ------------------------------------------------------------------
   -- clocks, reset and watchdog
   ------------------------------------------------------------------

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         ce_main   <= '0';
         ce_snd    <= '0';
         ce_mcu    <= '0';
         ce_main_d <= ce_main_d(0) & ce_main;
         if acc_main >= 97 then
            acc_main <= acc_main - 97;
            ce_main  <= '1';
         else
            acc_main <= acc_main + 8;
         end if;
         if acc_snd >= 99 then
            acc_snd <= acc_snd - 99;
            ce_snd  <= '1';
         else
            acc_snd <= acc_snd + 6;
         end if;
         if acc_mcu = 69 then
            acc_mcu <= 0;
            ce_mcu  <= '1';
         else
            acc_mcu <= acc_mcu + 1;
         end if;
      end if;
   end process;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if bite /= 0 then
            bite <= bite - 1;
         end if;
         if i_reset = '1' or reg_we(13) = '1' then
            watchdog <= (others => '0');
         elsif vblank_start = '1' then
            watchdog <= watchdog + 1;
            if watchdog = 127 then
               bite <= (others => '1');
            end if;
         end if;
         reset   <= i_reset;
         reset_n <= not i_reset;
         if bite /= 0 then
            reset   <= '1';
            reset_n <= '0';
         end if;
      end if;
   end process;

   ------------------------------------------------------------------
   -- CPU
   ------------------------------------------------------------------

   cpu : entity work.T80sed
   port map (
      RESET_n => reset_n,
      CLK_n   => i_clk,
      CLKEN   => ce_main,
      WAIT_n  => '1',
      INT_n   => int_n,
      NMI_n   => '1',
      BUSRQ_n => busrq_n,
      M1_n    => m1_n,
      MREQ_n  => mreq_n,
      IORQ_n  => iorq_n,
      RD_n    => rd_n,
      WR_n    => wr_n,
      RFSH_n  => open,
      HALT_n  => open,
      BUSAK_n => busak_n,
      A       => cpu_a,
      DI      => di,
      DO      => cpu_do
   );

   -- The T80 has an asynchronous reset, which must not reach the block RAMs, so
   -- its bus goes through registers without one.
   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if busak_n = '0' then
            a  <= std_logic_vector(bus_a);
            do <= pa_in;
            wr <= not pb(4);
            rd <= not pb(5);
         else
            a  <= cpu_a;
            do <= cpu_do;
            wr <= not mreq_n and not wr_n;
            rd <= not mreq_n and not rd_n;
         end if;
         a_d  <= a;
         wr_d <= wr;
         rd_d <= rd;
      end if;
   end process;

   -- what reading and writing does happens once, at the start of a write and
   -- at the end of a read. That end can bring the next address with it, so it
   -- goes with a_d.
   wr_start <= wr and not wr_d;
   rd_end   <= rd_d and not rd;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if vblank_start = '1' then
            int_n <= '0';
         elsif m1_n = '0' and iorq_n = '0' then
            int_n <= '1';
         end if;
         if reset = '1' then
            int_n <= '1';
         end if;
      end if;
   end process;

   ------------------------------------------------------------------
   -- the memory map
   ------------------------------------------------------------------

   at_ram  <= '1' when a(15 downto 11) = "10000" else '0';
   at_mcu  <= '1' when a(15 downto 11) = "10001" else '0';
   at_char <= '1' when a(15 downto 13) = "101" or a(15 downto 12) = "1001" else '0';
   at_map  <= '1' when a(15 downto 12) = "1100" else '0';
   at_obj  <= '1' when a(15 downto 10) = "110100" and a(9 downto 8) /= "11" else '0';

   ram_we <= wr and at_ram;
   map_we <= wr and at_map;
   obj_we <= wr and at_obj;
   pal_we <= wr and at_obj and a(9);

   -- 9000 and on: three planes of 2 KB for the first bank, then for the second
   char_place <= unsigned(a(13 downto 11)) - 2;
   char_plane <= 0 when char_place = 0 or char_place = 3 else
                 1 when char_place = 1 or char_place = 4 else 2;
   char_addr  <= '1' & a(10 downto 0) when char_place >= 3 else '0' & a(10 downto 0);

   -- the registers from D500 on, by the address's low four bits
   process (wr_start, a)
   begin
      reg_we <= (others => '0');
      if wr_start = '1' and a(15 downto 8) = x"D5" then
         reg_we(to_integer(unsigned(a(3 downto 0)))) <= '1';
      end if;
   end process;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         gfx_ask <= '0';
         for i in 0 to 5 loop
            if reg_we(i) = '1' then
               scroll(8 * i + 7 downto 8 * i) <= do;
            end if;
         end loop;
         if reg_we(6) = '1' then
            colour(7 downto 0) <= do;
         end if;
         if reg_we(7) = '1' then
            colour(13 downto 8) <= do(5 downto 0);
         end if;
         if reg_we(9) = '1' then
            gfx_at(7 downto 0) <= unsigned(do);
            gfx_ask            <= '1';
         end if;
         if reg_we(10) = '1' then
            gfx_at(15 downto 8) <= unsigned(do);
            gfx_ask             <= '1';
         end if;
         if rd_end = '1' and a_d(15 downto 8) = x"D4" and a_d(3 downto 2) = "01" then
            gfx_at  <= gfx_at + 1;
            gfx_ask <= '1';
         end if;
         if reg_we(14) = '1' then
            sound_on <= do(1);
         end if;
         if wr_start = '1' and a(15 downto 8) = x"D3" then
            priority <= do(4 downto 0);
         end if;
         if wr_start = '1' and a(15 downto 8) = x"D6" then
            layers <= do(7 downto 4);
            page   <= do(2);
         end if;
         if wr_start = '1' and a(15 downto 8) = x"D4" and a(3 downto 0) = x"E" then
            ay_reg <= do(3 downto 0);
         end if;
         if reset = '1' then
            layers   <= (others => '0');
            sound_on <= '0';
         end if;
      end if;
   end process;

   chip_we <= '1' when wr_start = '1' and a(15 downto 8) = x"D4" and a(3 downto 0) = x"F" else '0';

   -- what the CPU reads. a_d is for the address that the memories' data belongs
   -- to. With a in its place, Vivado drives the memories' enables from the T80's
   -- own address register, ahead of the registers above.
   process (i_clk)
   begin
      if rising_edge(i_clk) then
         at_char_d    <= at_char;
         char_plane_d <= char_plane;
         at_obj_d     <= at_obj;
         di           <= x"00";
         if iorq_n = '0' and busak_n = '1' then
            di <= x"FF";
         elsif a_d(15) = '0' then
            di <= i_main_data;
         elsif a_d(15 downto 11) = "10000" then
            di <= ram_q;
         elsif a_d(15 downto 11) = "10001" then
            if a_d(0) = '0' then
               di <= from_mcu;
            else
               di <= "000000" & not taken & not sent;
            end if;
         elsif at_char_d = '1' then
            di <= char_q(char_plane_d);
         elsif a_d(15 downto 12) = "1100" then
            di <= map_q;
         elsif at_obj_d = '1' then
            di <= obj_q;
         elsif a_d(15 downto 8) = x"D4" then
            case a_d(3 downto 0) is
               when x"4" | x"5" | x"6" | x"7" =>
                  if gfx_at(15) = '0' then
                     di <= i_gfx_data;
                  end if;
               when x"8"   => di <= i_in0;
               when x"9"   => di <= i_in1;
               when x"A"   => di <= i_dip_a;
               when x"B"   => di <= i_in2;
               when x"C"   => di <= x"EF";
               when x"D"   => di <= status & "1111";
               when x"F"   =>
                  if ay_reg(0) = '0' then
                     di <= i_dip_b;
                  else
                     di <= i_dip_c;
                  end if;
               when others => null;
            end case;
         end if;
      end if;
   end process;

   ------------------------------------------------------------------
   -- memories
   ------------------------------------------------------------------

   -- a request for every clock of the CPU, when its new address is in a. The
   -- CPU takes the data two of its clocks after the address.
   o_rom_req(0) <= ce_main_d(1) and not a(15);
   o_main_addr  <= a(14 downto 0);
   o_rom_req(2) <= gfx_ask;
   o_gfx_addr   <= std_logic_vector(gfx_at(14 downto 0));

   ram : entity work.elevator_ram1
   generic map (ADDR_BITS => 11, DATA_BITS => 8)
   port map (
      i_clk  => i_clk,
      i_we   => ram_we,
      i_addr => a(10 downto 0),
      i_data => do,
      o_data => ram_q
   );

   maps : entity work.elevator_ram
   generic map (ADDR_BITS => 12, DATA_BITS => 8)
   port map (
      i_clk    => i_clk,
      i_we     => map_we,
      i_addr_a => a(11 downto 0),
      i_data_a => do,
      o_data_a => map_q,
      i_addr_b => v_map_addr,
      o_data_b => v_map_q
   );

   -- column scrolls, sprites and the CPU's copy of the palette
   v_obj_at <= "00" & v_obj_addr;

   objects : entity work.elevator_ram
   generic map (ADDR_BITS => 11, DATA_BITS => 8)
   port map (
      i_clk    => i_clk,
      i_we     => obj_we,
      i_addr_a => a(10 downto 0),
      i_data_a => do,
      o_data_a => obj_q,
      i_addr_b => v_obj_at,
      o_data_b => v_obj_q
   );

   planes : for i in 0 to 2 generate
      char_we(i) <= wr and at_char when char_plane = i else '0';

      plane : entity work.elevator_ram
      generic map (ADDR_BITS => 12, DATA_BITS => 8)
      port map (
         i_clk    => i_clk,
         i_we     => char_we(i),
         i_addr_a => char_addr,
         i_data_a => do,
         o_data_a => char_q(i),
         i_addr_b => v_char_addr,
         o_data_b => v_char_q(i)
      );
   end generate;

   v_char <= v_char_q(2) & v_char_q(1) & v_char_q(0);

   ------------------------------------------------------------------
   -- the microcontroller and what joins it to the main CPU
   ------------------------------------------------------------------

   busrq_n <= pb(3);
   pc_in   <= '0' & busak_n & taken & sent;

   -- everything that pulls on port A's pins
   process (pa, pb, to_mcu, busak_n, di)
      variable v : std_logic_vector(7 downto 0);
   begin
      v := pa;
      if pb(1) = '0' then
         v := v and to_mcu;
      end if;
      if pb(5) = '0' and busak_n = '0' then
         v := v and di;
      end if;
      pa_in <= v;
   end process;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         pb_d <= pb(5 downto 1);

         if pb(6) = '0' then
            bus_a(7 downto 0) <= unsigned(pa_in);
         elsif (pb(4) = '1' and pb_d(4) = '0') or (pb(5) = '1' and pb_d(5) = '0') then
            bus_a(7 downto 0) <= bus_a(7 downto 0) + 1;
         end if;
         if pb(7) = '0' then
            bus_a(15 downto 8) <= unsigned(pa_in);
         end if;

         if pb(1) = '1' and pb_d(1) = '0' then
            sent <= '0';
         end if;
         if pb(2) = '1' and pb_d(2) = '0' then
            from_mcu <= pa_in;
            taken    <= '0';
         end if;
         if wr_start = '1' and at_mcu = '1' and a(0) = '0' then
            to_mcu <= do;
            sent   <= '1';
         end if;
         if rd_end = '1' and a_d(15 downto 11) = "10001" and a_d(0) = '0' then
            taken <= '1';
         end if;

         if reset = '1' then
            sent  <= '0';
            taken <= '1';
         end if;
      end if;
   end process;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         mcu_req_d <= mcu_req;
      end if;
   end process;

   o_rom_req(3) <= mcu_req and not mcu_req_d;

   mcu : entity work.elevator_mcu
   port map (
      i_clk      => i_clk,
      i_reset    => reset,
      i_ce       => ce_mcu,
      i_int      => sent,
      i_pa       => pa_in,
      o_pa       => pa,
      o_pb       => pb,
      i_pc       => pc_in,
      o_rom_req  => mcu_req,
      o_rom_addr => o_mcu_addr,
      i_rom_ack  => i_mcu_ack,
      i_rom_data => i_mcu_data
   );

   ------------------------------------------------------------------
   -- video and sound
   ------------------------------------------------------------------

   raster : entity work.elevator_raster
   port map (
      i_clk          => i_clk,
      o_ce_pix       => ce_pix,
      o_draw         => draw,
      o_draw_y       => draw_y,
      o_vblank_start => vblank_start,
      o_game         => game,
      o_game_x       => game_x,
      o_game_y0      => game_y0,
      o_hsync        => hsync,
      o_vsync        => vsync,
      o_hblank       => hblank,
      o_vblank       => vblank
   );

   o_ce_pix <= ce_pix;

   video : entity work.elevator_video
   port map (
      i_clk       => i_clk,
      i_ce_pix    => ce_pix,
      i_show      => i_show,
      i_draw      => draw,
      i_draw_y    => draw_y,
      i_game      => game,
      i_game_x    => game_x,
      i_game_y0   => game_y0,
      i_hsync     => hsync,
      i_vsync     => vsync,
      i_hblank    => hblank,
      i_vblank    => vblank,
      i_scroll    => scroll,
      i_colour    => colour,
      i_priority  => priority,
      i_layers    => layers,
      i_page      => page,
      o_map_addr  => v_map_addr,
      i_map_data  => v_map_q,
      o_obj_addr  => v_obj_addr,
      i_obj_data  => v_obj_q,
      o_char_addr => v_char_addr,
      i_char_data => v_char,
      i_pal_we    => pal_we,
      i_pal_addr  => a(6 downto 0),
      i_pal_data  => do,
      i_prom_we   => i_prom_we,
      i_prom_addr => i_load_addr,
      i_prom_data => i_load_data,
      o_r         => o_r,
      o_g         => o_g,
      o_b         => o_b,
      o_hsync     => o_hsync,
      o_vsync     => o_vsync,
      o_hblank    => o_hblank,
      o_vblank    => o_vblank
   );

   sound : entity work.elevator_sound
   port map (
      i_clk        => i_clk,
      i_reset      => reset,
      i_ce         => ce_snd,
      i_command_we => reg_we(11),
      i_second_we  => reg_we(12),
      i_main_we    => chip_we,
      i_main_reg   => ay_reg,
      i_main_data  => do,
      i_enable     => sound_on,
      o_status     => status,
      o_rom_req    => o_rom_req(1),
      o_rom_addr   => o_snd_addr,
      i_rom_data   => i_snd_data,
      o_audio      => o_audio
   );

end architecture;
