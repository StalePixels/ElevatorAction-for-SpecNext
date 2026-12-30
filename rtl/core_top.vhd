-- Elevator Action for SpecNext
-- SPDX-License-Identifier: MPL-2.0
--
-- The core, as the shell sees it: the loader, the ROMs in the SRAM, the
-- controls and the board.
--
-- Until a whole game is there the board stays in reset and the picture is
-- black. The raster never stops, so the menu shows and HDMI keeps its signal
-- while a game loads.
--
-- keyb_col, nmi_press, settings and some bits of the pads are the shell's to
-- give and not read here, so the tools warn about them.

library ieee;
use ieee.std_logic_1164.all;

use work.core_build_pkg.all;

entity core_top is
   port (
      clk            : in  std_logic_vector(CORE_CLOCKS - 1 downto 0);
      reset          : in  std_logic;

      ce_pix         : out std_logic;
      R              : out std_logic_vector(7 downto 0);
      G              : out std_logic_vector(7 downto 0);
      B              : out std_logic_vector(7 downto 0);
      HSync          : out std_logic;
      VSync          : out std_logic;
      HBlank         : out std_logic;
      VBlank         : out std_logic;

      AUDIO_L        : out std_logic_vector(15 downto 0);
      AUDIO_R        : out std_logic_vector(15 downto 0);
      AUDIO_S        : out std_logic;

      joystick_0     : in  std_logic_vector(31 downto 0);
      joystick_1     : in  std_logic_vector(31 downto 0);
      ps2_key        : in  std_logic_vector(10 downto 0);
      keyb_row       : out std_logic_vector(7 downto 0);
      keyb_col       : in  std_logic_vector(6 downto 0);
      nmi_press      : in  std_logic;
      settings       : in  std_logic_vector(4 downto 0);

      ioctl_download : in  std_logic;
      ioctl_index    : in  std_logic_vector(7 downto 0);
      ioctl_addr     : in  std_logic_vector(26 downto 0);
      ioctl_dout     : in  std_logic_vector(7 downto 0);
      ioctl_wr       : in  std_logic;
      ioctl_wait     : out std_logic;

      sram_ready     : in  std_logic;
      sram_req       : out std_logic;
      sram_we        : out std_logic;
      sram_addr      : out std_logic_vector(20 downto 0);
      sram_be        : out std_logic_vector(1 downto 0);
      sram_din       : out std_logic_vector(15 downto 0);
      sram_done      : in  std_logic;
      sram_dout      : in  std_logic_vector(15 downto 0)
   );
end entity;

architecture rtl of core_top is

   signal load_addr   : std_logic_vector(16 downto 0);
   signal load_data   : std_logic_vector(7 downto 0);
   signal rom_we      : std_logic;
   signal prom_we     : std_logic;
   signal dip_a       : std_logic_vector(7 downto 0);
   signal dip_b       : std_logic_vector(7 downto 0);
   signal dip_c       : std_logic_vector(7 downto 0);
   signal ready       : std_logic;
   signal restart     : std_logic;

   signal in0         : std_logic_vector(7 downto 0);
   signal in1         : std_logic_vector(7 downto 0);
   signal in2         : std_logic_vector(7 downto 0);
   signal board_reset : std_logic := '1';
   signal audio       : std_logic_vector(15 downto 0);

   signal rom_req     : std_logic_vector(3 downto 0);
   signal mcu_ack     : std_logic;
   signal main_at     : std_logic_vector(16 downto 0);
   signal snd_at      : std_logic_vector(16 downto 0);
   signal gfx_at      : std_logic_vector(16 downto 0);
   signal mcu_at      : std_logic_vector(16 downto 0);
   signal main_q      : std_logic_vector(7 downto 0);
   signal snd_q       : std_logic_vector(7 downto 0);
   signal gfx_q       : std_logic_vector(7 downto 0);
   signal mcu_q       : std_logic_vector(7 downto 0);

begin

   loader : entity work.elevator_loader
   port map (
      i_clk          => clk(0),
      ioctl_download => ioctl_download,
      ioctl_index    => ioctl_index,
      ioctl_addr     => ioctl_addr,
      ioctl_dout     => ioctl_dout,
      ioctl_wr       => ioctl_wr,
      o_addr         => load_addr,
      o_data         => load_data,
      o_sram_we      => rom_we,
      o_prom_we      => prom_we,
      o_dip_a        => dip_a,
      o_dip_b        => dip_b,
      o_dip_c        => dip_c,
      o_ready        => ready,
      o_restart      => restart
   );

   -- the upper address bits, as elevator_loader lays the ROMs out
   main_at(16 downto 15) <= "00";
   gfx_at(16 downto 15)  <= "01";
   snd_at(16 downto 13)  <= "1000";
   mcu_at(16 downto 11)  <= "100100";

   roms : entity work.elevator_sram
   port map (
      i_clk       => clk(0),
      i_load      => rom_we,
      i_load_addr => load_addr,
      i_load_data => load_data,
      o_load_wait => ioctl_wait,
      i_req       => rom_req,
      i_addr_0    => main_at,
      i_addr_1    => snd_at,
      i_addr_2    => gfx_at,
      i_addr_3    => mcu_at,
      o_ack_3     => mcu_ack,
      o_data_0    => main_q,
      o_data_1    => snd_q,
      o_data_2    => gfx_q,
      o_data_3    => mcu_q,
      sram_ready  => sram_ready,
      sram_req    => sram_req,
      sram_we     => sram_we,
      sram_addr   => sram_addr,
      sram_be     => sram_be,
      sram_din    => sram_din,
      sram_done   => sram_done,
      sram_dout   => sram_dout
   );

   controls : entity work.elevator_controls
   port map (
      i_clk      => clk(0),
      joystick_0 => joystick_0(7 downto 0),
      joystick_1 => joystick_1(7 downto 6),
      ps2_key    => ps2_key,
      o_in0      => in0,
      o_in1      => in1,
      o_in2      => in2
   );

   process (clk(0))
   begin
      if rising_edge(clk(0)) then
         board_reset <= reset or restart or not ready;
      end if;
   end process;

   board : entity work.elevator_board
   port map (
      i_clk       => clk(0),
      i_reset     => board_reset,
      i_show      => ready,
      i_in0       => in0,
      i_in1       => in1,
      i_in2       => in2,
      i_dip_a     => dip_a,
      i_dip_b     => dip_b,
      i_dip_c     => dip_c,
      i_prom_we   => prom_we,
      i_load_addr => load_addr(7 downto 0),
      i_load_data => load_data(3 downto 0),
      o_rom_req   => rom_req,
      o_main_addr => main_at(14 downto 0),
      i_main_data => main_q,
      o_snd_addr  => snd_at(12 downto 0),
      i_snd_data  => snd_q,
      o_gfx_addr  => gfx_at(14 downto 0),
      i_gfx_data  => gfx_q,
      o_mcu_addr  => mcu_at(10 downto 0),
      i_mcu_data  => mcu_q,
      i_mcu_ack   => mcu_ack,
      o_ce_pix    => ce_pix,
      o_r         => R,
      o_g         => G,
      o_b         => B,
      o_hsync     => HSync,
      o_vsync     => VSync,
      o_hblank    => HBlank,
      o_vblank    => VBlank,
      o_audio     => audio
   );

   AUDIO_L  <= audio;
   AUDIO_R  <= audio;
   AUDIO_S  <= '1';
   keyb_row <= (others => '1');

end architecture;
