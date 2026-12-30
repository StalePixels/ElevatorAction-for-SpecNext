# Elevator Action for SpecNext

An Elevator Action arcade core for the ZX Spectrum Next. One source tree builds it for all three boards.

| Board | FPGA | Toolchain | Bitstream |
|---|---|---|---|
| KS1 (Issue 2) | `xc6slx16` | Xilinx ISE 14.7 | `core.bit` |
| KS2 (Issue 4) | `xc7a15tcsg324-1` | Vivado 2022.2 | `core2.bit` |
| KS3 (Issue 5) | `xc7a35tcsg324-2` | Vivado 2022.2 | `core3.bit` |

The core is Taito's Elevator Action board: a Z80 at 4 MHz for the game and one at 3 MHz for the sound, the 68705 microcontroller that guards the program, three scrolling character layers, 24 sprites, four AY-3-8910 sound chips, a sample DAC, and the DIP switches. It runs at the game's own 59.19 Hz.

There are no games in the core. You make a game file from your own ROMs, with the [NCR Maker](https://www.stalepixels.com/fpga/ncrmaker/) in your browser, and the core loads it when it starts.

The core runs on the shell of the StalePixels FPGA Framework, which gives it VGA, HDMI with sound, the pads, the keyboards and the menu.

## Picture

The game is 256 pixels wide and 224 high, for a normal landscape monitor. The picture is in the middle of the screen with black around it.

HDMI is 720 x 480 at 59.19 Hz, and the shell shows each game pixel as a block of two by two. All pixels are the same size, and there is no blur. That mode's pixels are a little narrower than they are high, so the game is almost square on the screen. The cabinet stretches it to the shape of its tube, 4 wide by 3 high.

On VGA the picture has the same proportions. The Next's `scandoubler` setting picks the line rate:

| `scandoubler` | Line rate | For |
|---|---|---|
| on | 31.25 kHz | a VGA monitor |
| off | 15.625 kHz | a 15 kHz monitor or television, as in the cabinet |

The game has 512 colours, and so has VGA on the Next, so every colour keeps a value of its own. On HDMI they have the levels of the cabinet's resistors.

## Install

1. Make the folder `/machines/elevator/` on the Next's SD card.
2. Copy the contents of `core/build/out/` into it: `core.bit`, `core2.bit` and `core3.bit`, `core.cfg`, `shell.cfg` and `NOTICES.TXT`.
3. Make the game file and copy it into the same folder.
4. Start the core from the Next's core menu. It loads `ELEVATOR.NCR`, which the line `game=` in `core.cfg` names. Edit that line to start with another file.
5. To load a game file by hand, press DRIVE for the menu, and choose Games.

If the menu shows `CRC error` for the game file, run `.defrag` on it.

## Make the game file

Use the [NCR Maker](https://www.stalepixels.com/fpga/ncrmaker/): choose Elevator Action, open your ROM files or a zip of them, and save `ELEVATOR.NCR`. It runs in your browser, uploads nothing, and checks each ROM. The [file format](https://www.stalepixels.com/fpga/ncr/) is documented too.

The framework's own tool makes the same file. `games/elevator.ini` lists the ROM files with their sizes and CRC-32s. They are MAME's `elevatora` set, under the names of older ROM sets. If your files have other names, match them by CRC-32 and rename them.

1. Copy the template into a folder with your ROM files.
2. From the top of the repository, run the framework's tool on it:

```
python3 framework/tools/shelltool.py ncr <folder>/elevator.ini ELEVATOR.NCR
```

The tool does not check the CRC-32s.

`ba3.11` is the microcontroller's own ROM, and the game does not start without it. MAME's set also lists a PAL and the microcontroller's bootstrap ROM. The core needs neither.

## Controls

| | Left pad | Keyboard |
|---|---|---|
| Move, crouch, use doors and elevators | directions | arrow keys |
| Shoot | B | Space |
| Jump | C | `M` |
| Insert a coin | A on either pad | `5` |
| 1 player start | Start | `1` |
| 2 players start | Start on the right pad | `2` |

A joystick with one button moves and shoots. Use the keyboard to jump, and for coins and start.

Both keyboards work, the Next's own and PS/2. In a two-player game the players take turns with the left pad or the arrow keys, as on an upright cabinet.

- DRIVE opens and closes the menu, with Games, DIP switches, Reset core and Exit to Next.
- A short press of RESET restarts the game. Hold RESET for a second and release it to go back to the Next.

## DIP switches

These are in the menu. A changed setting restarts the game.

| Switch | Choices |
|---|---|
| Lives | 3, 4, 5, 6 |
| Bonus | An extra life at 10000, 15000, 20000 or 25000 points |
| Difficulty | Easiest, Easy, Normal, Hard |
| Coins | 1 coin for 1 to 8 plays, or 2 to 9 coins a play. `1C 2P` is 1 coin for 2 plays |
| Free play | Off, On |
| Hits | On; Off, and nothing can kill the player |
| Year | The year on the title screen |
| Coin text | Credits, or Insert coin |

### Switches that are not in the menu, by design

| Switch | Why |
|---|---|
| The second coin slot's price, and the switch that turns the slot off | The core has one coin slot. |
| Cabinet, upright or cocktail table | The core is always an upright cabinet. A cocktail table turns the picture upside down for player 2, who sits on the other side. |
| Flip screen | For a tube that is mounted upside down. |

## Sound

The four AY-3-8910s are one block of logic that takes their work in turn. Each chip's volume steps are the measured ones from MAME, and the core works out what they do in the board's resistors: the first chip has a resistor for each channel, and the other three have their channels tied together, so loud channels push each other down.

The DAC plays the game's samples and scales them with the board's volume ladder. The ladder is within 2% of an even one, and the core uses the even one. The sound chip that can switch capacitors into its output has them off in this game, so they are not in the core. A high-pass filter at 7 Hz takes the place of the output capacitor.

## Build

Get the source with its submodules:

```
git clone --recurse-submodules https://github.com/StalePixels/ElevatorAction-for-SpecNext.git
```

Run these from the top of the repository, the ones for a board with its vendor tool's environment loaded:

```
python3 framework/tools/shelltool.py prepare core
python3 tools/notices.py
xtclsh framework/shell/boards/issue2/build.tcl core
vivado -mode batch -source framework/shell/boards/issue4/build.tcl -tclargs core
vivado -mode batch -source framework/shell/boards/issue5/build.tcl -tclargs core
```

`core/build/out/` then has everything for the SD card but the game file. A build that misses timing ends with an error.

The tools give warnings for these and they stay:

- inputs of `core_top` that the shell gives every core and this one does not read: `keyb_col`, `nmi_press`, `settings` and the pads' bits that have no use here
- in the T80: the flag inputs of `T80_MCode` that it does not read, the bus signals that this core does not use, the main CPU's NMI and the sound CPU's bus request, which nothing drives, and the second output of the register RAM in ISE
- in the shell's SRAM port: the address pins and chip selects above the first 128 KB, which never change

The framework's README has the shell's own.

### Simulation

`sim/run.py` runs `core_top` with a game file and writes frames as PNG and the sound as WAV. It needs GHDL and Verilator. The OSS CAD Suite has both.

```
sim/run.py ELEVATOR.NCR out 1200 700:key2e=1 708:key2e=0 760:key16=1 768:key16=0 shot:400 shot:1199
```

That puts in a coin at frame 700, starts a game at frame 760 and writes two frames. `sim/tb.cpp` lists the options.

## Source

| Folder | Contents |
|---|---|
| `core/` | `core.ini`, the build description with the video timing and the source list |
| `rtl/` | The core. `core_top.vhd` is its top, and `elevator_board.vhd` the arcade board with its memory map |
| `games/` | The template for the game file |
| `sim/` | The simulation |
| `third_party/Arcade-Pacman_MiSTer/` | Submodule with the T80, the Z80, never edited here |
| `art/` | The core's picture in the Next's core menu, and the script that draws it (it needs Pillow) |
| `spun/` | The script that makes the package for SPUN, the Next's package manager, and its README |
| `tools/` | The script that adds the Z80's notice to `NOTICES.TXT` |
| `framework/` | Submodule with the shell, never edited here |

`elevator_raster.vhd` has the timing of the picture, and `elevator_video.vhd` draws the game a line at a time. There is no frame store.

`elevator_mcu.vhd` is a 68705, and it runs the program in `ba3.11`. That program moves parts of itself into its RAM, takes the main CPU's bus, and depends on its own timing, so the core runs it as it is.

The ROMs are in the first 76 KB of the board's SRAM, and `elevator_sram.vhd` shares it between the two Z80s, the microcontroller and the graphics that the game copies into its character RAM. All of the board's RAM is in the FPGA.

`elevator_loader.vhd` says how a game file is laid out. It starts a game only when the whole file came in order, so the core stays black after a file that is broken or for another core.

The board can tell the game when sprites and layers touch. The game never asks, so that part is not in the core.

## Licence

MPL-2.0, as the shell. See `LICENSE`.

The T80, the Z80s of this core, is by Daniel Wallner, with fixes by MikeJ. It comes from `rtl/cpu/` of [Arcade-Pacman_MiSTer](https://github.com/MiSTer-devel/Arcade-Pacman_MiSTer), a submodule in `third_party/Arcade-Pacman_MiSTer/`. The core compiles no other file of that repository. Each T80 file has the licence at its top: BSD 3-clause, in the wording of the OpenCores T80 project. A release of a bitstream carries the notice too, and `tools/notices.py` adds it to `NOTICES.TXT`.

The hardware facts come from MAME: the `taitosj` driver by Nicola Salmoria, its security board by Vas Crabb, and the `ay8910`, `m6805` and `m68705` devices. No code from it is here.
