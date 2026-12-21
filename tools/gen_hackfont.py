#!/usr/bin/env python3
"""gen_hackfont.py - zamienia tools/hackfont.txt na src/platform/hackfont.i (dane fontu hacktro: komorka 8x8, glify do 6 px szerokosci, M 7 px).

Uzycie (z korzenia repo): python tools/gen_hackfont.py
Wynik: 69 glifow (ASCII 32..95, 96-100 = strzalki gora, dol, lewo, prawo i znak (c); szer. do 7 px) po 8 bajtow, bit 7 = lewy piksel. Plik .i jest zatwierdzany w repo (font jest wlasnym dzielem
projektu); generator nie jest krokiem budowy.
"""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "tools" / "hackfont.txt"
DST = ROOT / "src" / "platform" / "hackfont.i"


def main() -> int:
    glify: dict[int, list[str]] = {}
    kod = None
    for n, w in enumerate(SRC.read_text(encoding="utf-8").splitlines(), 1):
        w = w.rstrip()
        if not w or (w.startswith("#") and (len(w) not in (6, 7) or set(w) - set("#."))):
            continue                                    # pusty wiersz albo komentarz (wiersz glifu '######' nie jest komentarzem)
        if w.startswith("G "):
            kod = int(w[2:])
            glify[kod] = []
            continue
        if kod is None or len(w) not in (6, 7) or set(w) - set("#."):
            print("BLAD hackfont.txt:%d: zly wiersz '%s'" % (n, w))
            return 1
        glify[kod].append(w)
    for k in range(32, 101):
        if k not in glify or len(glify[k]) != 8:
            print("BLAD: glif %d: brak albo nie 8 wierszy" % k)
            return 1
    out = ["; hackfont.i - font 8x8 hacktro (69 glifow: ASCII 32..95 + 96-100: strzalki gora/dol/lewo/prawo i znak (c), 8 bajtow na glif, bit 7 = lewy piksel)",
           "; GENEROWANY przez tools/gen_hackfont.py z tools/hackfont.txt - nie edytowac recznie.",
           "; Font wlasny projektu (narysowany od zera), bez Topaza i bez fontu SMS.", ""]
    for k in range(32, 101):
        out.append("; %d '%s'" % (k, chr(k) if chr(k) != "'" else "apostrof"))
        for w in glify[k]:
            bits = "".join("1" if c == "#" else "0" for c in w).ljust(8, "0")
            out.append("        dc.b    %%%s" % bits)
    DST.write_text("\n".join(out) + "\n", encoding="ascii", newline="\n")
    print("zapisano %s (%d glifow)" % (DST, 69))
    return 0


if __name__ == "__main__":
    sys.exit(main())
