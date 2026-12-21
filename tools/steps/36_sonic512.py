"""Slownik paskow klatek Sonica dla wariantu 512 KiB."""

from __future__ import annotations

import os
import struct
from pathlib import Path

NAME = "slownik paskow Sonica (512 KiB)"
RUN_IN_TEST = True


def encode_pokes(source: bytes) -> bytes:
    """Grupuje kolejne zapisy jednego ticka; koniec tabeli to samo slowo zero."""
    if len(source) % 6:
        raise ValueError("niepoprawna dlugosc tablicy POKE")
    records = list(struct.iter_unpack(">HHH", source))
    if not records or records[-1] != (0, 0, 0) or any(t == 0 for t, _, _ in records[:-1]):
        raise ValueError("niepoprawny znacznik konca tablicy POKE")
    output = bytearray()
    i = 0
    while i < len(records) - 1:
        tick = records[i][0]
        j = i + 1
        while j < len(records) - 1 and records[j][0] == tick:
            j += 1
        count = j - i
        if count > 0xffff:
            raise ValueError("za duzo zapisow POKE w jednym ticku")
        output.extend(struct.pack(">HH", tick, count))
        for _, offset, value in records[i:j]:
            output.extend(struct.pack(">HH", offset, value))
        i = j
    output.extend(b"\0\0")
    return bytes(output)


def encode(source: bytes, frames: bytes) -> bytes:
    """Zachowuje indeksy paskow z oryginalnych offsetow; sprawdza kazda klatke."""
    if len(frames) % 16 or len(source) % 10 not in (0, 2):
        raise ValueError("niepoprawny rozmiar danych klatek Sonica")
    slots: list[bytes | None] = [None] * (len(source) // 10)
    descriptors = []
    for w, h, _ox, _oy, _wp, flags, offset in struct.iter_unpack(">6HI", frames):
        if not flags & 1 or not w:
            continue
        if w not in (1, 2) or not h or offset % 10 or offset + w * h * 10 > len(source):
            raise ValueError("niepoprawna geometria lub offset klatki Sonica")
        descriptors.append((offset, w, h))
    if not descriptors:
        raise ValueError("brak klatek Sonica")
    for offset, w, h in sorted(descriptors):
        for y in range(h):
            row = offset + y * w * 10
            for x in range(w):
                strip = b"".join(source[row + 2 * (plane * w + x):row + 2 * (plane * w + x) + 2]
                                 for plane in range(5))
                index = row // 10 + x
                if slots[index] is not None and slots[index] != strip:
                    raise ValueError("nakladajace sie klatki maja rozne paski")
                slots[index] = strip
    if any(strip is None for strip in slots):
        raise ValueError("niepelne pokrycie puli Sonica klatkami")
    base = len(slots) * 2
    unique: dict[bytes, int] = {}
    table = bytearray()
    dictionary = bytearray()
    for strip in slots:
        if strip not in unique:
            unique[strip] = base + len(dictionary)
            dictionary.extend(strip)
        addr = unique[strip]
        if addr > 0xffff:
            raise ValueError("slownik Sonica przekracza zakres slowa")
        table.extend(struct.pack(">H", addr))
    result = bytes(table + dictionary)
    for offset, w, h in descriptors:
        for y in range(h):
            row = offset + y * w * 10
            strips = []
            for x in range(w):
                pos = struct.unpack_from(">H", result, (row // 10 + x) * 2)[0]
                strips.append(result[pos:pos + 10])
            restored = b"".join(strip[plane * 2:plane * 2 + 2]
                                for plane in range(5) for strip in strips)
            if restored != source[row:row + w * 10]:
                raise ValueError("odtworzona klatka Sonica rozna od oryginalu")
    return result


def run(ctx) -> None:
    flags = {s.strip().split("=", 1)[0] for s in os.environ.get("SONIC_DEFINES", "").split(",")}
    if not getattr(ctx, "low512", False) and "A500_512" not in flags:
        return
    if "INPUT_POKE" in flags:
        src = ctx.build_dir / "p8b_poke.bin"
        encoded_pokes = encode_pokes(src.read_bytes())
        dest = ctx.build_dir / "p8b_poke512.bin"
        dest.write_bytes(encoded_pokes)
        ctx.log("      POKE: %d -> %d B" % (src.stat().st_size, len(encoded_pokes)))
    if ctx.test and "disk_manifest" not in ctx.out:
        return
    entries = [e for e in ctx.out["disk_manifest"] if e["name"] == "sonic"]
    if len(entries) != 1:
        raise ValueError("manifest musi zawierac jeden plik sonic")
    entry = entries[0]
    original = Path(entry["path"]).read_bytes()
    acts = [a for a in ctx.out.get("act_files", []) if a["level"] == 0]
    if acts:
        act = Path(acts[0]["act"]).read_bytes()
        start, end = struct.unpack_from(">II", act, 128)
        if start > end or end > len(act):
            raise ValueError("niepoprawny zakres tabeli klatek aktu")
        frames = act[start:end]
    else:
        frames = (Path(ctx.out["assets_dir"]) / "frames.bin").read_bytes()
    encoded = encode(original, frames)
    dest = ctx.build_dir / "sonic512.bin"
    dest.write_bytes(encoded)
    entry["path"] = dest
    ctx.log("      sonic: %d -> %d B, odtworzenie klatek OK" % (len(original), len(encoded)))
