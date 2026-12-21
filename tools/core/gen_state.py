#!/usr/bin/env python3
"""Generator mapy stanu rdzenia (docs/plan-rdzen.md 2.1).

Wejscie : tools/core/fields/*.py (DSL w tools/core/state_fields.py)
Wyjscie : include/gen/state.i        - equ offsetow wzgledem a5, OB_*, STATE_SIZE, aliasy sonic_*  (nie edytowac)
          build/gen/state_map.json   - dla kazdego bajtu SMS $C000-$DFFF: offset natywny albo -1, maska pol,
                                       lista pol pochodnych, pola natywne (grupy), rekordy

Kontrole (BladMapy => kod wyjscia 1): nakladanie pol w przestrzeni SMS, parzystosc slow i longow, rozmiar rekordu,
unikalnosc nazw (pola + aliasy), STATE_SIZE < 32 KiB (d16(a5)).

Uzycie: python tools/core/gen_state.py [--out-inc include/gen/state.i] [--out-json build/gen/state_map.json]
"""
from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sms_state  # noqa: E402
import state_fields as sf  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent.parent


def _zakresy(maska) -> list[list[int]]:
    """Maska bool[8192] -> lista [od, do) adresow SMS (do wlacznie z krancem wyłączonym)."""
    wynik, start = [], None
    for i, b in enumerate(list(maska) + [False]):
        if b and start is None:
            start = i
        elif not b and start is not None:
            wynik.append([sf.SMS_BASE + start, sf.SMS_BASE + i])
            start = None
    return wynik


def _n(nazwa: str) -> str:
    """Nazwa wypelniona spacjami do kolumny 48 (co najmniej jedna spacja)."""
    return nazwa.ljust(max(48, len(nazwa) + 1))


def generuj_inc(mapa: sf.Mapa) -> str:
    L: list[str] = []
    a = L.append
    a("; ---------------------------------------------------------------------")
    a("; state.i - WYGENEROWANY przez tools/core/gen_state.py z tools/core/fields/*.py. NIE EDYTOWAC.")
    a(";")
    a("; Offsety pol stanu rdzenia wzgledem a5 (baza bloku stanu), nazwy jak w dezasemblacji SMS.")
    a("; Typy: u8/s8 bajt; u16/s16 slowo BE (offset+0 = hi, offset+1 = lo); p24 long: piksele.w (hi, lo),")
    a(";   sub.b (offset+2), 0.b (offset+3); raw = bajty w kolejnosci SMS (slowa przez LDW_LE/STW_LE);")
    a(";   objptr = slowo: offset rekordu wzgledem a5 albo 0.")
    a("; Uwaga: nazwy *_pix_lo (np. g_level_scroll_x_pix_lo) oznaczaja SLOWO pikseli (offset+0); bajt lo to offset+1.")
    a(";")
    a("; PULAPKI Z80 -> 68k:")
    a(";   - pole u16 (BE): `ld a,(POLE)` (bajt lo w SMS) = `move.b POLE+1(a5),d0` = POLE_lo; `ld a,(POLE+1)` (hi) = POLE_hi (offset+0).")
    a(";     Aliasy POLE_hi / POLE_lo sa generowane dla kazdego u16/s16 (jesli nazwa wolna).")
    a(";   - p24 (long: piksele.w, sub.b, 0.b): `ld hl,(X_sub)` = para (sub, lo) -> `move.l X(a5),d0` / `lsr.l #8,d0` (d0.w = wartosc).")
    a(";     Aliasy X_sub (+2), X_pix_lo (slowo +0), X_hi (bajt +0), X_lo (bajt +1).")
    a(";   - raw: parzystosc offsetu natywnego = parzystosc adresu SMS (slowa z parzystych adresow SMS: move.w + rol.w #8 / LDW_LE).")
    a("; ---------------------------------------------------------------------")
    a("")
    a(f"STATE_SIZE      equ {mapa.state_size}          ; rozmiar bloku stanu w bajtach")
    a(f"LAYOUT_SIZE     equ {sf.LAYOUT_LEN}         ; rozmiar bufora ukladu poziomu (osobny blok, layout_ptr(a5))")
    a("")
    L.append("; --- pola stanu (kolejnosc natywna) ---")
    for e in mapa.kolejnosc:
        if isinstance(e, sf.Rekord):
            a("")
            a(f"; rekord {e.nazwa}: {e.count} x {e.native_size} B (SMS {e.sms_size} B, baza SMS ${e.sms:04X})"
              + (f" - {e.uwaga}" if e.uwaga else ""))
            a(f"{_n(e.nazwa)}equ {e.offset}")
            a(f"{_n(e.nazwa.upper() + '_COUNT')}equ {e.count}")
            a(f"{_n('OB_SIZE')}equ {e.native_size}              ; rozmiar rekordu natywnego (slot = base + n * OB_SIZE)")
            a(f"{_n('OB_SHIFT')}equ {e.native_size.bit_length() - 1}               ; lsl #OB_SHIFT = slot * OB_SIZE")
            a(f"{_n('OB_SMS_SIZE')}equ {e.sms_size}              ; rozmiar rekordu SMS")
            for (pn, so, no, typ, n) in e.pola:
                a(f"{_n('OB_' + pn)}equ {no}             ; SMS +{so}, {typ}" + (f" x{n}" if n > 1 else ""))
            a(f"{_n('OB_PRIV')}equ OB_P17                ; pola prywatne +17..+23 (7 B, kolejnosc bajtow SMS)")
            a("; aliasy rekordu Sonica (slot 0) - nazwy z dezasemblacji")
            for al, (pn, add) in e.slot_aliases.items():
                a(f"{_n(al)}equ {e.nazwa}+OB_{pn}" + (f"+{add}" if add else ""))
            a("")
            continue
        opis = e.typ + (f" x{e.n}" if e.n > 1 else "")
        zr = f"SMS ${e.sms:04X}" if e.sms is not None else "natywne"
        a(f"{_n(e.nazwa)}equ {e.offset:<6}; {opis}, {zr}" + (f" - {e.uwaga}" if e.uwaga else ""))
        if e.n > 1:
            a(f"{_n(e.nazwa + '_N')}equ {e.n}")
        for al, off in e.alias.items():
            a(f"{_n(al)}equ {e.nazwa}+{off}" if off else f"{_n(al)}equ {e.nazwa}")
    a("")
    a("; --- pola POCHODNE (brak w stanie; liczone przez host z render_state) ---")
    for p in mapa.pola:
        if p.rodzaj == "D":
            a(f";   {p.nazwa}  SMS ${p.sms:04X} {p.typ}" + (f" x{p.n}" if p.n > 1 else "") + f"  <- {p.derive}")
    a("")
    return "\n".join(L) + "\n"


def generuj_json(mapa: sf.Mapa) -> dict:
    m = sms_state.model()
    pola = []
    for p in mapa.pola:
        pola.append({"nazwa": p.nazwa, "rodzaj": p.rodzaj, "sms": p.sms, "typ": p.typ, "n": p.n, "grupa": p.group,
                     "offset": p.offset if p.rodzaj != "D" else None, "derive": p.derive,
                     "zrodlo": p.zrodlo, "uwaga": p.uwaga})
    return {
        "wersja": 1,
        "state_size": mapa.state_size,
        "layout": [sf.LAYOUT_BASE, sf.LAYOUT_BASE + sf.LAYOUT_LEN],
        "sms_base": sf.SMS_BASE,
        "mapa_bajtow": [int(x) for x in m.map],     # offset natywny dla $C000 + indeks albo -1 (uklad: -1, kopiowany wprost)
        "maska": _zakresy(sms_state.maska()),       # zakresy [od, do) adresow SMS odwzorowanych (z ukladem)
        "maska_z_pochodnymi": _zakresy(sms_state.maska(pochodne=True)),
        "pochodne": [{"nazwa": p.nazwa, "sms": p.sms, "dlugosc": p.sms_len, "derive": p.derive}
                     for p in mapa.pola if p.rodzaj == "D"],
        "grupy_natywne": {g: [[p.offset, p.nat_len] for p in mapa.pola if p.rodzaj == "N" and p.group == g]
                          for g in sorted({p.group for p in mapa.pola if p.rodzaj == "N"})},
        "pola": pola,
        "rekordy": [{"nazwa": r.nazwa, "sms": r.sms, "count": r.count, "sms_size": r.sms_size,
                     "native_size": r.native_size, "offset": r.offset,
                     "pola": [{"nazwa": f[0], "sms_off": f[1], "nat_off": f[2], "typ": f[3], "n": f[4]} for f in r.pola]}
                    for r in mapa.rekordy],
    }


def zapisz_jesli_zmienione(sciezka: Path, tresc: str) -> bool:
    """Zapis atomowy (plik tymczasowy + os.replace), tylko gdy tresc sie zmienila (nie ruszamy mtime - przyrostowy build)."""
    dane = tresc.encode("utf-8")
    if sciezka.exists() and sciezka.read_bytes() == dane:
        return False
    tmp = sciezka.with_name(sciezka.name + f".tmp{os.getpid()}")
    tmp.write_bytes(dane)
    os.replace(tmp, sciezka)
    return True


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description="Generator include/gen/state.i i build/gen/state_map.json")
    ap.add_argument("--fields", default=str(Path(__file__).resolve().parent / "fields"))
    ap.add_argument("--out-inc", default=str(ROOT / "include" / "gen" / "state.i"))
    ap.add_argument("--out-json", default=str(ROOT / "build" / "gen" / "state_map.json"))
    a = ap.parse_args(argv)
    try:
        mapa = sf.zaladuj(a.fields)
        sms_state._model = sms_state.Model(mapa)   # model liczony z tej samej mapy
    except sf.BladMapy as e:
        print(f"BLAD MAPY POL: {e}", file=sys.stderr)
        return 1
    inc, js = Path(a.out_inc), Path(a.out_json)
    inc.parent.mkdir(parents=True, exist_ok=True)
    js.parent.mkdir(parents=True, exist_ok=True)
    zmienione = [zapisz_jesli_zmienione(inc, generuj_inc(mapa)),
                 zapisz_jesli_zmienione(js, json.dumps(generuj_json(mapa), indent=1))]
    f = sum(1 for p in mapa.pola if p.rodzaj == "F")
    d = sum(1 for p in mapa.pola if p.rodzaj == "D")
    n = sum(1 for p in mapa.pola if p.rodzaj == "N")
    print(f"OK: {f} pol SMS, {d} pochodnych, {n} natywnych, {len(mapa.rekordy)} rekord(y); "
          f"STATE_SIZE = {mapa.state_size} B; maska {int(sms_state.maska().sum())} B z 8192 "
          f"-> {inc}, {js}" + ("" if any(zmienione) else " (bez zmian)"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
