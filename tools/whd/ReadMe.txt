SonicAmi500 - WHDLoad package
=============================
Build: @BUILD@  (Sonic The Hedgehog, Master System, 1991)

WHAT IT IS
  SonicAmi500 is a non-commercial fan port of the Sega Master System game
  Sonic The Hedgehog for the Amiga. This package runs it from a hard disk
  (or CF/SD/IDE) through WHDLoad: the whole game disk image is in Data/Disk.1
  and the Slave loads it from there. Keep the supplied Disk.1 with the
  Slave. It contains the WHDLoad build of the game. The two ADF images
  for 512 KiB and 1 MiB machines are for booting from floppy only.

REQUIREMENTS
  - PAL Amiga (OCS/ECS/AGA). Tested in WinUAE (with and without PRELOAD)
    on A600 (68000), A1200 (68020), 68030 with Zorro III RAM and 68040
    with MMU, also from an emulated IDE disk, and on a real A1200.
  - Kickstart 2.0 or newer; WHDLoad 17 or newer (18+ needs no key file).
  - Memory for the game: @BASEMEM@ of Chip RAM (BaseMem) plus
    @EXPMEM@ of other RAM (ExpMem, Fast RAM if there is any),
    in addition to what WHDLoad itself and PRELOAD need. An Amiga with
    only 1 MB of Chip RAM and no other RAM is NOT enough (WHDLoad reports
    "not enough memory"); 2 MB in total (for example an unexpanded A1200)
    works.
  - About 900 KB of disk space. No other resident programs are needed.

INSTALLATION
  1. Unpack the archive on the hard disk:   lha x SonicAmi500-ocs-whd.lha
     (it creates the drawer SonicAmi500 with its icon).
  2. Double-click the SonicAmi500 icon inside the drawer, or from a shell:
       CD SonicAmi500
       WHDLoad SonicAmi500.Slave PRELOAD
  The icon already has the tool types SLAVE=SonicAmi500.Slave and PRELOAD
  (the game data is read into memory before the start, so the disk is not
  touched while playing). Add other WHDLoad options as tool types or on the
  command line, for example QuitKey=<raw key code> to change the exit key.

CONTROLS
  Joystick in port 2: left / right - run, down - roll or crouch,
  fire (or the second button) - jump.
  P - pause the game.
  On the continue screen press the second button (pin 9); fire counts too.
  F10 - quit to the system (WHDLoad QuitKey; default for this Slave).

HACKTRO AND TRAINER
  A short hacktro with a trainer menu appears before the game:
  up / down - select an option, left / right - change it,
  fire, Return or space - start the game.
    INFINITE LIVES   losing a life is switched off.
    START AT         any of the 18 acts, the 8 special stages or the ending.

CREDITS
  Sonic The Hedgehog (c) SEGA. Port by madness77; the Z80 game code was
  translated into 68000 assembly with the help of AI, using the disassembly
  of the Master System game by GreaseMonkey as a reference. Music by Masato
  Nakamura and Yuzo Koshiro, C64 arrangement by Encore (Mikkel Hastrup),
  converted to Paula. WHDLoad (c) Bert Jahn; the Slave uses the WHDLoad
  resident interface. Full credits are in CREDITS.md of the source project.

LEGAL
  SonicAmi500 is a non-commercial fan project, not affiliated with, endorsed
  or sponsored by SEGA. Sonic The Hedgehog, its characters, graphics, music
  and sound effects are the property of SEGA. Use of the game and its data
  in any way for profit is prohibited. The game code and data are not under
  the MIT license of the build tools; see LICENSE in the source project.
