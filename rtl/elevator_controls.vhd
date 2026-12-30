-- Elevator Action for SpecNext
-- SPDX-License-Identifier: MPL-2.0
--
-- The board's three control ports, from the pads and the keyboard.
--
-- The players take turns on one joystick with two buttons, as on an upright
-- cabinet. The second player's joystick is for a cocktail table only, and
-- nothing here moves it. The second coin slot, the service credit and the
-- tilt switch stay off too.
--
-- The ports read 0 for what is pressed.

library ieee;
use ieee.std_logic_1164.all;

entity elevator_controls is
   port (
      i_clk      : in  std_logic;

      -- the shell's pads, with the arrow keys and Space in joystick_0, and
      -- its key events. The right pad has a coin and a start button only.
      joystick_0 : in  std_logic_vector(7 downto 0);
      joystick_1 : in  std_logic_vector(7 downto 6);
      ps2_key    : in  std_logic_vector(10 downto 0);

      o_in0      : out std_logic_vector(7 downto 0);
      o_in1      : out std_logic_vector(7 downto 0);
      o_in2      : out std_logic_vector(7 downto 0)
   );
end entity;

architecture rtl of elevator_controls is

   -- bits of joystick_0 and joystick_1
   constant RIGHT  : natural := 0;
   constant LEFT   : natural := 1;
   constant DOWN   : natural := 2;
   constant UP     : natural := 3;
   constant FIRE_B : natural := 4;
   constant FIRE_C : natural := 5;
   constant PAD_A  : natural := 6;
   constant START  : natural := 7;

   signal event_d : std_logic := '0';
   signal key_1   : std_logic := '0';   -- 1 player start
   signal key_2   : std_logic := '0';   -- 2 players start
   signal key_5   : std_logic := '0';   -- coin
   signal key_m   : std_logic := '0';   -- jump

   signal in0     : std_logic_vector(5 downto 0) := (others => '1');
   signal in2     : std_logic_vector(7 downto 5) := (others => '1');

begin

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         event_d <= ps2_key(10);
         if ps2_key(10) /= event_d then
            case ps2_key(8 downto 0) is
               when '0' & x"16" => key_1 <= ps2_key(9);
               when '0' & x"1E" => key_2 <= ps2_key(9);
               when '0' & x"2E" => key_5 <= ps2_key(9);
               when '0' & x"3A" => key_m <= ps2_key(9);
               when others      => null;
            end case;
         end if;
      end if;
   end process;

   o_in0 <= "11" & in0;
   o_in1 <= x"FF";
   o_in2 <= in2 & "11111";

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         in0(0) <= not joystick_0(LEFT);
         in0(1) <= not joystick_0(RIGHT);
         in0(2) <= not joystick_0(DOWN);
         in0(3) <= not joystick_0(UP);
         in0(4) <= not joystick_0(FIRE_B);
         in0(5) <= not (joystick_0(FIRE_C) or key_m);
         in2(5) <= not (key_5 or joystick_0(PAD_A) or joystick_1(PAD_A));
         in2(6) <= not (key_1 or joystick_0(START));
         in2(7) <= not (key_2 or joystick_1(START));
      end if;
   end process;

end architecture;
