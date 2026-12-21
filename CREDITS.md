# Credits

## Original game

**Sonic The Hedgehog** (Sega Master System) © SEGA 1991. Sonic The Hedgehog, its characters, graphics, music and sound
effects are the property of SEGA. This port is a non-commercial fan project, not affiliated with or endorsed by SEGA.

## Port

- **SonicAmi500** – Amiga 500 (OCS) port by **madness77**. The Z80 game code was translated into 68000 assembly with
  the help of AI.
- Reference: **Disassembly of Sonic The Hedgehog for the Sega Master System** by **GreaseMonkey** (used as a reference
  for the original game code; not included in this repository).
- Starting point for the tools: the Atari XL/XE port [Sonic A8 VBXE](https://github.com/pmandes/Sonic-A8-VBXE)
  by the same author.
- The hacktro font was drawn from scratch for this project (`tools/hackfont.txt`). The hacktro logo is a fan-made
  pixel-art rendition of the Sonic The Hedgehog logo (a SEGA trademark), stored converted to 16 colours in
  `tools/data/htlogo.bin`.

## Music and sound

| What | Who |
|---|---|
| Compositions | Masato Nakamura, Yuzo Koshiro |
| C64 SID arrangement | Encore (Mikkel Hastrup) – "Sonic the Hedgehog V1.2", Mr. SID, 2021 ([CSDb 212523](https://csdb.dk/release/?id=212523)) |
| SID → Paula conversion | the project's own converter (`tools/audio/sid2paula.py`); the result is stored in `music/` |
| Sound effects | converted from the original Master System sound effects (PSG); the result is stored in `music/sfx.bin` |

The SID file itself is not part of this repository. `music/` holds only the converted Paula data used by the build.

## Third-party code included in this repository

| File | Author | License / terms |
|---|---|---|
| `src/lib/zx0.s` – ZX0 decompressor for the 68000 (modified: comments, section directives, ABI notes) | Emmanuel Marty, [unzx0_68000](https://github.com/emmanuel-marty/unzx0_68000); ZX0 format by Einar Saukas | zlib – full notice in the file header |

## Tools downloaded by the build (not included)

`tools\build.cmd` downloads these on the first run, each pinned by its SHA-256 checksum.

| Tool | Author | Use | License / terms |
|---|---|---|---|
| vasm (`vasmm68k_mot`) | Volker Barthelmann, Frank Wille ([sun.hasenbraten.de](http://sun.hasenbraten.de/vasm/)) | 68000 assembler | free for non-commercial use; redistribution of the program needs the author's permission |
| vlink | Frank Wille | linker (Amiga hunk) | as vasm |
| salvador | Emmanuel Marty | ZX0 compressor | zlib, CC0 (match finder) |
| WHDLoad developer package | Bert Jahn ([whdload.de](https://whdload.de/)) | `whdload.i` is used to build the Slave | the include files are "All Rights Reserved"; downloaded by the build, not part of this repository or of the package |
| NDK 3.2 | Hyperion Entertainment ([Aminet](https://aminet.net/package/dev/misc/NDK3.2)) | AmigaOS include files for the Slave | as published on Aminet; downloaded by the build, not redistributed |
| Python | Python Software Foundation | runs the build tools (portable NuGet package, only if Python is not installed) | PSF License |
| numpy, Pillow, py65 | their authors | Python packages for the converters and the SID player | BSD-style / HPND |
| w64devkit | Christopher Wellons and contributors | C compiler, used only to build vasm and vlink from source if the official binaries change | Unlicense / the licences of its components |

The WHDLoad archive is written by the project's own LhA encoder (`tools/lha.py`); the LhA format was created by
Haruyasu Yoshizaki. WHDLoad itself is not included; it runs the WHDLoad version on the user's Amiga.

## Used during development

WinUAE (Toni Wilen and contributors, GPL-2.0), Mesen 2 (Sour, GPL-3.0) and Unicorn Engine (GPL-2.0) were used to test
the port against the original game. They are not needed to build it.

The port's own code does not contain or link the code of these tools; they are run as separate programs or Python packages.
