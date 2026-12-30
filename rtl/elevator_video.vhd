-- Elevator Action for SpecNext
-- SPDX-License-Identifier: MPL-2.0
--
-- The board's picture: three layers of characters and 24 sprites, with a
-- palette in RAM and the order of the four in a PROM.
--
-- i_draw starts a line. First the three layers go into a line buffer each,
-- then the sprites into a fourth, and then a pass over the 256 pixels picks
-- the one that shows and writes its colour number to one of two line buffers,
-- while the display reads the other. All of it takes 2110 clocks at most, of
-- the 3360 in a line.
--
-- Layers. A layer is 32 x 32 characters and wraps round. It has a scroll
-- register for each direction, and each of its 32 columns has one more for up
-- and down. The low three bits of the horizontal scroll move the layer right,
-- the others left, with an offset of its own for each layer.
--
-- Sprites. Each is 16 x 16, with four bytes: x, y, turns and colour, picture.
-- Number 31 is on top, then 0 to 15, and then 24 to 30. The board has no
-- sprites 16 to 23. Sprites do not show in the three leftmost pixels of the
-- picture and in the rightmost one.
--
-- Characters and sprites have their pictures in the same RAM, which the CPU
-- fills. It is three planes of two banks of 2 KB, and the three are read
-- together here. The lowest bit of a byte is the leftmost pixel.
--
-- Priority. The PROM's address is the priority register's low four bits and
-- which of the four are transparent here: sprites, layers 1, 2 and 3. Bit 4 of
-- the register picks one of the two halves of its data. With nothing but
-- transparent pixels it picks layer 3, and that layer's colour 0 is the
-- background.
--
-- The board can turn its picture half round for the second player of a
-- cocktail table. This core is always an upright cabinet and leaves that out.
-- The program never reads the board's collision registers, so they are not
-- here either.
--
-- The formats, offsets and order are as in MAME's taitosj driver.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity elevator_video is
   port (
      i_clk        : in  std_logic;
      i_ce_pix     : in  std_logic;
      i_show       : in  std_logic;   -- 0 gives a black picture

      -- the raster (elevator_raster)
      i_draw       : in  std_logic;
      i_draw_y     : in  unsigned(7 downto 0);
      i_game       : in  std_logic;
      i_game_x     : in  unsigned(7 downto 0);
      i_game_y0    : in  std_logic;
      i_hsync      : in  std_logic;
      i_vsync      : in  std_logic;
      i_hblank     : in  std_logic;
      i_vblank     : in  std_logic;

      -- the registers: horizontal and vertical scroll of layers 1, 2 and 3
      -- from the low byte up, the two colour bytes, and priority
      i_scroll     : in  std_logic_vector(47 downto 0);
      i_colour     : in  std_logic_vector(13 downto 0);
      i_priority   : in  std_logic_vector(4 downto 0);
      i_layers     : in  std_logic_vector(3 downto 0);    -- layers 1 to 3 and sprites on
      i_page       : in  std_logic;                       -- which half of the sprite RAM

      -- the memories; the data comes a clock after the address
      o_map_addr   : out std_logic_vector(11 downto 0);   -- C000 to CFFF
      i_map_data   : in  std_logic_vector(7 downto 0);
      o_obj_addr   : out std_logic_vector(8 downto 0);    -- D000 to D1FF
      i_obj_data   : in  std_logic_vector(7 downto 0);
      o_char_addr  : out std_logic_vector(11 downto 0);
      i_char_data  : in  std_logic_vector(23 downto 0);   -- plane 2, 1, 0

      -- the palette, as the CPU writes it at D200
      i_pal_we     : in  std_logic;
      i_pal_addr   : in  std_logic_vector(6 downto 0);
      i_pal_data   : in  std_logic_vector(7 downto 0);

      -- the priority PROM, from the loader
      i_prom_we    : in  std_logic;
      i_prom_addr  : in  std_logic_vector(7 downto 0);
      i_prom_data  : in  std_logic_vector(3 downto 0);

      o_r          : out std_logic_vector(7 downto 0) := (others => '0');
      o_g          : out std_logic_vector(7 downto 0) := (others => '0');
      o_b          : out std_logic_vector(7 downto 0) := (others => '0');
      o_hsync      : out std_logic := '0';
      o_vsync      : out std_logic := '0';
      o_hblank     : out std_logic := '1';
      o_vblank     : out std_logic := '1'
   );
end entity;

architecture rtl of elevator_video is

   -- three bits through 270, 470 and 1000 ohm resistors
   function level (bits : std_logic_vector(2 downto 0)) return std_logic_vector is
   begin
      case bits is
         when "000"  => return x"00";
         when "001"  => return x"25";
         when "010"  => return x"4F";
         when "011"  => return x"75";
         when "100"  => return x"8A";
         when "101"  => return x"B0";
         when "110"  => return x"DA";
         when others => return x"FF";
      end case;
   end function;

   type state_t is (S_IDLE, S_LAYER, S_SCROLL, S_ROW, S_MAP,
                    S_CHAR, S_LOAD, S_PIXELS,
                    S_SPRITE, S_LINE, S_TURNS, S_PICTURE, S_X,
                    S_MIX);

   signal state     : state_t := S_IDLE;
   signal y         : unsigned(7 downto 0) := (others => '0');
   signal layer     : unsigned(1 downto 0) := "00";       -- 1 to 3; 0 for sprites
   signal column    : unsigned(4 downto 0) := (others => '0');
   signal row       : unsigned(7 downto 0) := (others => '0');
   signal x         : unsigned(7 downto 0) := (others => '0');
   signal count     : unsigned(2 downto 0) := (others => '0');
   signal shift     : std_logic_vector(23 downto 0) := (others => '0');
   signal backwards : std_logic := '0';

   -- the registers of the layer in hand
   signal scroll_y  : unsigned(7 downto 0);
   signal bank      : std_logic;
   signal start_x   : unsigned(7 downto 0);

   signal sprite    : unsigned(4 downto 0) := (others => '0');
   signal spr_byte  : std_logic_vector(1 downto 0);
   signal spr_line  : unsigned(7 downto 0);
   signal spr_flip  : std_logic := '0';
   signal spr_col   : std_logic := '0';
   signal spr_code  : std_logic_vector(5 downto 0) := (others => '0');
   signal spr_bank  : std_logic := '0';
   signal half      : std_logic := '0';

   signal pixel     : std_logic_vector(2 downto 0);
   signal mixing    : std_logic;
   signal drawing   : std_logic;
   signal we_1      : std_logic;
   signal we_2      : std_logic;
   signal we_3      : std_logic;
   signal we_s      : std_logic;
   signal new_s     : std_logic_vector(3 downto 0);
   signal pix_1     : std_logic_vector(2 downto 0);
   signal pix_2     : std_logic_vector(2 downto 0);
   signal pix_3     : std_logic_vector(2 downto 0);
   signal pix_s     : std_logic_vector(3 downto 0);
   signal clear     : std_logic_vector(3 downto 0);
   signal in_reach  : std_logic;
   signal prom_addr : std_logic_vector(7 downto 0);
   signal prom_q    : std_logic_vector(3 downto 0);
   signal pick      : std_logic_vector(1 downto 0);

   signal mix_we    : std_logic := '0';
   signal mix_x     : unsigned(7 downto 0) := (others => '0');
   signal mix       : std_logic_vector(5 downto 0) := (others => '0');
   signal line_we   : std_logic_vector(10 downto 0);
   signal line_in   : std_logic_vector(5 downto 0);
   signal line_rd   : std_logic_vector(10 downto 0);
   signal line_q    : std_logic_vector(5 downto 0);

   signal pal_lo_we : std_logic;
   signal pal_hi_we : std_logic;
   signal pal_q     : std_logic_vector(8 downto 0);
   signal rgb       : std_logic_vector(8 downto 0);

begin

   ------------------------------------------------------------------
   -- drawing a line
   ------------------------------------------------------------------

   process (layer, i_scroll, i_colour)
      variable fine : unsigned(2 downto 0);
      variable sx   : unsigned(7 downto 0);
   begin
      case layer is
         when "01" =>
            sx       := unsigned(i_scroll(7 downto 0));
            scroll_y <= unsigned(i_scroll(15 downto 8));
            bank     <= i_colour(3);
            fine     := sx(2 downto 0) + 3;
            start_x  <= resize(fine, 8) + 8 - (sx(7 downto 3) & "000");
         when "10" =>
            sx       := unsigned(i_scroll(23 downto 16));
            scroll_y <= unsigned(i_scroll(31 downto 24));
            bank     <= i_colour(7);
            fine     := sx(2 downto 0) + 1;
            start_x  <= resize(fine, 8) + 10 - (sx(7 downto 3) & "000");
         when others =>
            sx       := unsigned(i_scroll(39 downto 32));
            scroll_y <= unsigned(i_scroll(47 downto 40));
            bank     <= i_colour(11);
            fine     := sx(2 downto 0) - 1;
            start_x  <= resize(fine, 8) + 12 - (sx(7 downto 3) & "000");
      end case;
   end process;

   -- column scroll at 000 to 05F, sprites at 100 to 17F or 180 to 1FF
   o_obj_addr <= "00" & std_logic_vector(layer - 1) & std_logic_vector(column) when layer /= 0 else
                 '1' & i_page & std_logic_vector(sprite) & spr_byte;
   with state select spr_byte <=
      "01" when S_SPRITE,
      "10" when S_LINE,
      "11" when S_TURNS,
      "00" when others;

   o_map_addr  <= std_logic_vector(layer) & std_logic_vector(row(7 downto 3)) & std_logic_vector(column);
   o_char_addr <= bank & i_map_data & std_logic_vector(row(2 downto 0)) when layer /= 0 else
                  spr_bank & spr_code & row(3) & half & std_logic_vector(row(2 downto 0));

   -- the sprite's line in hand, 0 to 15 when it is on this line
   spr_line <= y + unsigned(i_obj_data) + 16;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         case state is
            when S_IDLE =>
               layer  <= "01";
               column <= (others => '0');
               if i_draw = '1' then
                  y     <= i_draw_y;
                  state <= S_LAYER;
               end if;

            when S_LAYER =>
               x         <= start_x;
               backwards <= '0';
               state     <= S_SCROLL;

            when S_SCROLL =>
               state <= S_ROW;

            when S_ROW =>
               row   <= y + unsigned(i_obj_data) + scroll_y;
               state <= S_MAP;

            when S_MAP =>
               state <= S_CHAR;

            when S_CHAR =>
               state <= S_LOAD;

            when S_LOAD =>
               shift <= i_char_data;
               count <= (others => '0');
               state <= S_PIXELS;

            when S_PIXELS =>
               x     <= x + 1;
               count <= count + 1;
               if backwards = '0' then
                  shift <= '0' & shift(23 downto 1);
               else
                  shift <= shift(22 downto 0) & '0';
               end if;
               if count = 7 then
                  if layer /= 0 then
                     column <= column + 1;
                     state  <= S_SCROLL;
                     if column = 31 then
                        layer  <= layer + 1;
                        state  <= S_LAYER;
                        if layer = 3 then
                           sprite <= (others => '1');
                           state  <= S_SPRITE;
                        end if;
                     end if;
                  else
                     half  <= not half;
                     state <= S_CHAR;
                     if half = not spr_flip then
                        if sprite = 30 then
                           x     <= (others => '0');
                           state <= S_MIX;
                        else
                           if sprite = 15 then
                              sprite <= "11000";
                           else
                              sprite <= sprite + 1;
                           end if;
                           state <= S_SPRITE;
                        end if;
                     end if;
                  end if;
               end if;

            when S_SPRITE =>
               state <= S_LINE;

            when S_LINE =>
               row <= spr_line;
               if spr_line < 16 then
                  state <= S_TURNS;
               elsif sprite = 30 then
                  x     <= (others => '0');
                  state <= S_MIX;
               else
                  if sprite = 15 then
                     sprite <= "11000";
                  else
                     sprite <= sprite + 1;
                  end if;
                  state <= S_SPRITE;
               end if;

            when S_TURNS =>
               spr_flip <= i_obj_data(0);
               half     <= i_obj_data(0);
               spr_col  <= i_obj_data(2);
               if i_obj_data(1) = '1' then
                  row(3 downto 0) <= not row(3 downto 0);
               end if;
               state <= S_PICTURE;

            when S_PICTURE =>
               spr_code <= i_obj_data(5 downto 0);
               spr_bank <= i_obj_data(6);
               state    <= S_X;

            when S_X =>
               x         <= unsigned(i_obj_data) - 1;
               backwards <= spr_flip;
               state     <= S_CHAR;

            when S_MIX =>
               x <= x + 1;
               if x = 255 then
                  state <= S_IDLE;
               end if;
         end case;
      end if;
   end process;

   ------------------------------------------------------------------
   -- the four line buffers
   ------------------------------------------------------------------

   pixel   <= shift(16) & shift(8) & shift(0) when backwards = '0' else
              shift(23) & shift(15) & shift(7);
   mixing  <= '1' when state = S_MIX else '0';
   drawing <= '1' when state = S_PIXELS else '0';
   we_1    <= drawing when layer = 1 else '0';
   we_2    <= drawing when layer = 2 else '0';
   we_3    <= drawing when layer = 3 else '0';

   -- the first sprite on a pixel keeps it. The pass at the end clears the
   -- buffer behind it.
   we_s  <= '1' when mixing = '1' or
                     (drawing = '1' and layer = 0 and pixel /= "000" and pix_s(2 downto 0) = "000")
            else '0';
   new_s <= "0000" when mixing = '1' else spr_col & pixel;

   line_1 : entity work.elevator_table
   generic map (ADDR_BITS => 8, DATA_BITS => 3)
   port map (i_clk => i_clk, i_we => we_1, i_addr => std_logic_vector(x), i_data => pixel, o_data => pix_1);

   line_2 : entity work.elevator_table
   generic map (ADDR_BITS => 8, DATA_BITS => 3)
   port map (i_clk => i_clk, i_we => we_2, i_addr => std_logic_vector(x), i_data => pixel, o_data => pix_2);

   line_3 : entity work.elevator_table
   generic map (ADDR_BITS => 8, DATA_BITS => 3)
   port map (i_clk => i_clk, i_we => we_3, i_addr => std_logic_vector(x), i_data => pixel, o_data => pix_3);

   line_s : entity work.elevator_table
   generic map (ADDR_BITS => 8, DATA_BITS => 4)
   port map (i_clk => i_clk, i_we => we_s, i_addr => std_logic_vector(x), i_data => new_s, o_data => pix_s);

   ------------------------------------------------------------------
   -- which of the four shows
   ------------------------------------------------------------------

   in_reach <= '1' when x >= 3 and x /= 255 else '0';
   clear(0) <= '1' when pix_s(2 downto 0) = "000" or i_layers(3) = '0' or in_reach = '0' else '0';
   clear(1) <= '1' when pix_1 = "000" or i_layers(0) = '0' else '0';
   clear(2) <= '1' when pix_2 = "000" or i_layers(1) = '0' else '0';
   clear(3) <= '1' when pix_3 = "000" or i_layers(2) = '0' else '0';

   prom_addr <= i_prom_addr when i_prom_we = '1' else i_priority(3 downto 0) & clear;

   prom : entity work.elevator_table
   generic map (ADDR_BITS => 8, DATA_BITS => 4)
   port map (i_clk => i_clk, i_we => i_prom_we, i_addr => prom_addr, i_data => i_prom_data, o_data => prom_q);

   pick <= prom_q(1 downto 0) when i_priority(4) = '0' else prom_q(3 downto 2);

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         mix_we <= mixing;
         mix_x  <= x;
         case pick is
            when "00" =>
               mix <= i_colour(13 downto 12) & pix_s;
            when "01" =>
               mix <= i_colour(2 downto 0) & pix_1;
            when "10" =>
               mix <= i_colour(6 downto 4) & pix_2;
            when others =>
               mix <= i_colour(10 downto 8) & pix_3;
               if clear(3) = '1' then
                  mix(2 downto 0) <= "000";
               end if;
         end case;
      end if;
   end process;

   line_we <= "00" & y(0) & std_logic_vector(mix_x);
   line_in <= mix;
   line_rd <= "00" & i_game_y0 & std_logic_vector(i_game_x);

   lines : entity work.elevator_ram
   generic map (ADDR_BITS => 11, DATA_BITS => 6)
   port map (
      i_clk    => i_clk,
      i_we     => mix_we,
      i_addr_a => line_we,
      i_data_a => line_in,
      o_data_a => open,
      i_addr_b => line_rd,
      o_data_b => line_q
   );

   ------------------------------------------------------------------
   -- palette and output
   ------------------------------------------------------------------

   -- each colour has two bytes: bit 0 of the first is red's highest bit, and
   -- the second has the rest. 0 is on.
   pal_hi_we <= i_pal_we and not i_pal_addr(0);
   pal_lo_we <= i_pal_we and i_pal_addr(0);

   palette_hi : entity work.elevator_table2
   generic map (ADDR_BITS => 6, DATA_BITS => 1)
   port map (i_clk => i_clk, i_we => pal_hi_we, i_addr_w => i_pal_addr(6 downto 1),
             i_data => i_pal_data(0 downto 0), i_addr_r => line_q, o_data => pal_q(8 downto 8));

   palette_lo : entity work.elevator_table2
   generic map (ADDR_BITS => 6, DATA_BITS => 8)
   port map (i_clk => i_clk, i_we => pal_lo_we, i_addr_w => i_pal_addr(6 downto 1),
             i_data => i_pal_data, i_addr_r => line_q, o_data => pal_q(7 downto 0));

   rgb <= not pal_q;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if i_ce_pix = '1' then
            o_hsync  <= i_hsync;
            o_vsync  <= i_vsync;
            o_hblank <= i_hblank;
            o_vblank <= i_vblank;
            if i_game = '1' and i_show = '1' then
               o_r <= level(rgb(8 downto 6));
               o_g <= level(rgb(5 downto 3));
               o_b <= level(rgb(2 downto 0));
            else
               o_r <= (others => '0');
               o_g <= (others => '0');
               o_b <= (others => '0');
            end if;
         end if;
      end if;
   end process;

end architecture;
