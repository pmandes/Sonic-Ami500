"""Kontrola ukladu hunkow ladowanych bez systemu na A500 512 KiB."""
import re
import struct


def validate(data: bytes, hunks: list[dict], map_text: str, game: bool = True) -> list[dict]:
    """Sprawdza naglowek, bloki i rzeczywiste adresy wedlug ladowarki 512."""
    def word(pos):
        if pos + 4 > len(data):
            raise ValueError("uciety plik Hunk")
        return struct.unpack_from(">I", data, pos)[0]

    n = word(8)
    if n != len(hunks) or not 1 <= n <= 16:
        raise ValueError("liczba hunkow poza zakresem 1..16")
    names = re.findall(r"^\s+[0-9a-fA-F]{8}\s+(\w+)\s+\(size ([0-9a-fA-F]+)[,)]", map_text, re.M)
    if len(names) != n:
        raise ValueError("mapa linkera nie odpowiada liczbie hunkow")
    pos = 20 + 4 * n
    address = 0x800
    layout = []
    for i, h in enumerate(hunks):
        header_bytes = (word(20 + 4 * i) & 0x3fffffff) * 4
        kind, block_words = word(pos) & 0x3fffffff, word(pos + 4)
        if kind not in (0x3e9, 0x3ea, 0x3eb) or block_words * 4 > header_bytes:
            raise ValueError("hunk %d: rozmiar bloku przekracza naglowek" % i)
        if header_bytes != h["bytes"] or int(names[i][1], 16) > header_bytes:
            raise ValueError("hunk %d: niespojny rozmiar mapy lub naglowka" % i)
        pos += 8 + (0 if kind == 0x3eb else block_words * 4)
        while True:
            tag = word(pos) & 0x3fffffff
            pos += 4
            if tag == 0x3f2:
                break
            if tag != 0x3ec:
                raise ValueError("hunk %d: nieobslugiwany blok" % i)
            while True:
                count = word(pos)
                pos += 4
                if not count:
                    break
                pos += 4 + count * 4
        address = (address + 7) & ~7
        end = address + header_bytes
        if end > 0x7f000:
            raise ValueError("hunk %d przekracza $7F000" % i)
        if kind in (0x3e9, 0x3ea) and end > 0x61000:
            raise ValueError("hunk %d CODE/DATA przekracza $61000" % i)
        layout.append({"section": names[i][0], "kind": h["kind"], "start": address, "end": end, "bytes": header_bytes})
        address = end
    if game:
        by_name = {r["section"]: r for r in layout}
        if not all(name in by_name for name in ("pool_act", "pool_act2", "pool_gfx")):
            raise ValueError("brak sekcji pool_act, pool_act2 lub pool_gfx")
        if by_name["pool_act"]["end"] != by_name["pool_act2"]["start"]:
            raise ValueError("pool_act2 nie lezy bezposrednio za pool_act")
        wave = by_name["pool_gfx"]
        wave_start = wave["start"] + 28160
        if wave["bytes"] < 28160 + 11120 or wave_start >> 16 != (wave_start + 11119) >> 16:
            raise ValueError("waves_mem przekracza bank 64 KiB")
    return layout
