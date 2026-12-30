-- Elevator Action for SpecNext
-- SPDX-License-Identifier: MPL-2.0
--
-- The timing of the picture, and nothing of the game.
--
-- A frame is 264 lines of 420 pixels, with a pixel every eighth clock: 64 us
-- a line and 16.896 ms a frame, as on the board. The visible part is 360 x
-- 240, so each of its pixels is exactly two by two in HDMI's 720 x 480. The
-- game's 256 x 224 pixels are in the middle and the rest is black.
-- core/core.ini has the same numbers for the shell.
--
-- The game is drawn a line ahead: o_draw starts line o_draw_y, and that line
-- shows during the next line of the raster. The game counts its lines from 0,
-- and lines 16 to 239 are its picture. o_vblank_start is the start of line
-- 240, where the board interrupts its CPU.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity elevator_raster is
   port (
      i_clk          : in  std_logic;
      o_ce_pix       : out std_logic;

      -- one clock at the start of a raster line
      o_draw         : out std_logic := '0';
      o_draw_y       : out unsigned(7 downto 0) := (others => '0');
      o_vblank_start : out std_logic := '0';

      -- the pixel that shows, changing with o_ce_pix
      o_game         : out std_logic;               -- inside the game's picture
      o_game_x       : out unsigned(7 downto 0);    -- 0 to 255
      o_game_y0      : out std_logic;               -- bit 0 of its line
      o_hsync        : out std_logic;
      o_vsync        : out std_logic;
      o_hblank       : out std_logic;
      o_vblank       : out std_logic
   );
end entity;

architecture rtl of elevator_raster is

   constant H_TOTAL   : natural := 420;
   constant H_VISIBLE : natural := 360;
   constant H_SYNC    : natural := 362;
   constant H_SYNC_TO : natural := 396;
   constant V_TOTAL   : natural := 264;
   constant V_VISIBLE : natural := 240;
   constant V_SYNC    : natural := 245;
   constant V_SYNC_TO : natural := 248;
   constant GAME_X    : natural := (H_VISIBLE - 256) / 2;
   constant GAME_V    : natural := (V_VISIBLE - 224) / 2;
   constant GAME_Y    : natural := 16;     -- the game's number for its first line

   signal phase : unsigned(2 downto 0) := (others => '0');
   signal ce    : std_logic := '0';
   signal h     : unsigned(8 downto 0) := (others => '0');
   signal v     : unsigned(8 downto 0) := to_unsigned(V_VISIBLE, 9);

begin

   o_ce_pix <= ce;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         phase          <= phase + 1;
         ce             <= '0';
         o_draw         <= '0';
         o_vblank_start <= '0';
         if phase = 7 then
            ce <= '1';
         end if;
         if ce = '1' then
            if h /= H_TOTAL - 1 then
               h <= h + 1;
            else
               h <= (others => '0');
               if v = V_TOTAL - 1 then
                  v <= (others => '0');
               else
                  v <= v + 1;
               end if;
            end if;
            if h = 0 then
               if v >= GAME_V - 1 and v < GAME_V + 223 then
                  o_draw   <= '1';
                  o_draw_y <= resize(v + (GAME_Y - GAME_V + 1), 8);
               end if;
               if v = GAME_V + 224 then
                  o_vblank_start <= '1';
               end if;
            end if;
         end if;
      end if;
   end process;

   o_game    <= '1' when h >= GAME_X and h < GAME_X + 256
                    and v >= GAME_V and v < GAME_V + 224 else '0';
   o_game_x  <= resize(h - GAME_X, 8);
   o_game_y0 <= v(0);
   o_hsync   <= '1' when h >= H_SYNC and h < H_SYNC_TO else '0';
   o_vsync   <= '1' when v >= V_SYNC and v < V_SYNC_TO else '0';
   o_hblank  <= '1' when h >= H_VISIBLE else '0';
   o_vblank  <= '1' when v >= V_VISIBLE else '0';

end architecture;
