# SonicAmi500

A fan-made port of **Sonic The Hedgehog** (Sega Master System, 1991) for the **Amiga 500** (OCS, Kickstart 1.3).

The game logic was translated from the original Z80 code into 68000 assembly. Graphics, levels and sound effects are
converted from the original ROM at build time, and the music comes from the C64 SID version, converted to Paula.

![Platform](https://img.shields.io/badge/platform-Amiga%20500%20(OCS%2C%20KS1.3)-1f6feb)
![Memory](https://img.shields.io/badge/RAM-512%20KiB%20%7C%201%20MiB-1f6feb)
![Media](https://img.shields.io/badge/media-ADF%20%7C%20WHDLoad-1f6feb)
![Language](https://img.shields.io/badge/lang-68000%20asm%20(vasm)%20and%20Python-orange)
[![Release](https://img.shields.io/badge/release-1.0-green)](https://github.com/pmandes/Sonic-Ami500/releases/tag/1.0)
![License](https://img.shields.io/badge/license-MIT%20(tools)-green)

<p align="center">
  <img src="docs/screenshots/hacktro.png" width="32%" alt="Hacktro">
  <img src="docs/screenshots/title.png" width="32%" alt="Title screen">
  <img src="docs/screenshots/green-hill.png" width="32%" alt="Green Hill Zone">
  <br>
  <img src="docs/screenshots/bridge.png" width="32%" alt="Bridge Zone">
  <img src="docs/screenshots/jungle.png" width="32%" alt="Jungle Zone">
  <img src="docs/screenshots/labyrinth.png" width="32%" alt="Labyrinth Zone">
  <br>
  <img src="docs/screenshots/scrap-brain.png" width="32%" alt="Scrap Brain Zone">
  <img src="docs/screenshots/sky-base.png" width="32%" alt="Sky Base Zone">
  <img src="docs/screenshots/special-stage.png" width="32%" alt="Special stage">
</p>

## Features

- All six zones of the original: Green Hill, Bridge, Jungle, Labyrinth, Scrap Brain and Sky Base, with their acts
  and bosses, the Scrap Brain sub-levels and teleports, plus all eight special stages.
- Title screen with the demo, world map, act results, game over, continue screen, both endings and the credits.
- Music on Paula (three voices of the C64 arrangement), 35 sound effects converted from the original.
- Runs from a single double-density floppy with its own bootblock and trackloader, on an A500 with 1 MiB or with
  512 KiB of Chip RAM alone.
- WHDLoad package for hard disk installs on Kickstart 2.0+ machines (A600, A1200, accelerated Amigas).
- Hacktro with a trainer: infinite lives and a choice of the starting act or special stage.

## Requirements

| | |
|---|---|
| Computer | Amiga 500, **PAL**, 68000, OCS chipset, **Kickstart 1.3** |
| Memory | **512 KiB Chip + 512 KiB Slow** for the standard ADF, or **512 KiB Chip alone** for the `-512.adf` image |
| Media | a DD floppy written from the ADF image, or a floppy emulator such as Gotek with FlashFloppy |
| Emulator | [WinUAE](https://www.winuae.net/) with an A500 configuration: KS 1.3, OCS, 512 KB Chip + 512 KB Slow, 68000 cycle-exact, PAL |

Boot without other resident programs. The standard disk also starts on A500+, A600 and A1200.

### WHDLoad version

| | |
|---|---|
| Computer | any **PAL** Amiga with **Kickstart 2.0** or newer (A500+, A600, A1200, A3000, A4000, accelerated machines) |
| Software | [WHDLoad](https://whdload.de/) 17 or newer, installed on the hard disk |
| Memory | about 332 KB of Chip RAM plus 348 KB of other memory, on top of WHDLoad itself; 2 MB in total (e.g. an unexpanded A1200) is enough, 1 MB of Chip RAM alone is not |
| Media | hard disk, CF or SD card |

## Download

Get the latest release from the [Releases](../../releases) page:

| File | Format | Use with |
|---|---|---|
| `SonicAmi500-ocs.adf` | ADF, 880 KiB DD floppy | A500 with 512 KiB Chip + 512 KiB Slow, Gotek / FlashFloppy, WinUAE |
| `SonicAmi500-ocs-512.adf` | ADF, 880 KiB DD floppy | A500 with 512 KiB Chip and no expansion |
| `SonicAmi500-ocs-whd.lha` | LhA archive with the WHDLoad install (Slave, icons, ReadMe, disk image) | hard disk with WHDLoad |

**Floppy:** boot the Amiga with the disk in DF0:. The hacktro appears after about 12 seconds.

**WHDLoad:** unpack the archive on the hard disk (`lha x SonicAmi500-ocs-whd.lha`) and double-click the `SonicAmi500`
icon in the new drawer. Keep the supplied `Data/Disk.1` with the Slave. **F10** quits back to Workbench.

## Controls

Joystick in port 2: left / right - run, down - roll or crouch, fire (or the second button) - jump. **P** on the keyboard
pauses the game. On the continue screen press the second button; fire counts as well.

In the hacktro: up / down - select an option, left / right - change it, fire, Return or space - start the game.
**INFINITE LIVES** turns off losing lives, **START AT** picks any of the 18 acts, the 8 special stages or the ending.

## Building from source

The build runs on **Windows** (10 or 11, x64).

1. Put **your own dump** of the Sega Master System ROM into `assets\rom\sms\` (any `*.sms` file name). The ROM is not
   included in this repository; the build checks it and stops if it is missing or a different version:

   | ROM | Size | SHA-256 |
   |---|---|---|
   | Sonic The Hedgehog (USA, Europe, Brazil) | 262 144 bytes | `6ad738965ece231427ee046b9905cfee470d5c01220afdd934da4673e4a2458b` |

2. Build:
   ```
   tools\build.cmd release
   ```
   On the first run the script downloads everything else it needs into `.toolchain\` (about 12 MB): the vasm
   assembler, the vlink linker, the salvador compressor, the WHDLoad developer files, the NDK 3.2 include files and the
   Python packages (into `.venv\`). If Python 3 is not installed, a portable copy is downloaded as well. Each download
   is checked against a fixed SHA-256 checksum. Later runs reuse the downloaded files.
   `tools\build.cmd --check` only lists what is present and what is missing.

   The release files are written to `dist\ocs\`. Single variants can be built with `tools\build.cmd adf`, `adf512`
   or `whd`.

## Repository layout

```
src/boot/      bootblock and the WHDLoad Slave
src/platform/  start-up, trackloader, frame loop, interrupts, hacktro and screens
src/whd/       WHDLoad version: disk access through WHDLoad, quit and crash exit
src/core/      game logic translated from the Z80 code (physics, level flow, ending)
src/obj/       game objects, enemies and bosses
src/render/    renderer: scrolling, BOBs, sprites, HUD, palette
src/audio/     Paula music and sound effect player
src/lib/       ZX0 decompressor
include/       hardware registers and shared definitions
music/         music converted from the C64 SID version and sound effects converted from the original, for Paula
tools/         build scripts: toolchain download, data extraction from the ROM, converters, ADF and WHDLoad builders
tools/data/    hacktro logo
docs/          screenshots
```

## Credits

Sonic The Hedgehog © SEGA. Port by **madness77**; the Z80 game code was translated into 68000 assembly with the help
of AI, using the disassembly of the Master System game by GreaseMonkey as a reference (not included). Music by
Masato Nakamura and Yuzo Koshiro, C64 arrangement by Encore (Mikkel Hastrup), converted to Paula. The Atari XL/XE port
[Sonic A8 VBXE](https://github.com/pmandes/Sonic-A8-VBXE) served as the starting point for the tools. Third-party code:
the ZX0 decompressor `unzx0_68000` by Emmanuel Marty (ZX0 format by Einar Saukas). Tools: vasm and vlink
(Volker Barthelmann, Frank Wille), salvador (Emmanuel Marty). The WHDLoad version runs under
[WHDLoad](https://whdload.de/) by Bert Jahn (not included). Full list: [CREDITS.md](CREDITS.md).

## Legal

SonicAmi500 is a non-commercial fan project. It is not affiliated with, endorsed or sponsored by SEGA. Sonic The Hedgehog,
its characters, graphics, music and sound effects are the property of SEGA. No ROM image of the original game is
included in this repository.

**Use of the game and its data in any way for profit is prohibited.**

## License

The build tools in `tools/` (the Python scripts) are released under the [MIT License](LICENSE). The license does not
cover the game code in `src/` and `include/`, the game data or the third-party files - see [LICENSE](LICENSE) and
[CREDITS.md](CREDITS.md).
