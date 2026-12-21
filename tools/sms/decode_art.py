"""Dekodowanie grafiki kafli SMS: kompresja "HY", planarne 4 bpp -> indeksy 0-15, 3 bpp -> 4 bpp.

Format VDP: kafel 8x8 = 8 wierszy po 4 bajty (bitplany 0..3), bit 7 = lewy piksel,
kolor = p0 | p1<<1 | p2<<2 | p3<<3 (indeks 0-15). Kafel zajmuje 32 B.
Adaptacja decode_hy_art / planar_to_8bpp / sms_3bpp_to_4bpp z narzedzi portu Atari (bez formatow 8 bpp VBXE).
"""
from __future__ import annotations

import struct

import numpy as np

HY_MAGIC = 0x5948          # "HY" (little endian)


def decode_hy_art(rom_data: bytes, off: int) -> bytes:
    """Grafika "HY" spod offsetu pliku `off`. Naglowek 8 B: magic, offset tablicy offsetow, offset wierszy,
    liczba wierszy. Dalej bitmapa (1 bit na wiersz, LSB pierwszy): 0 = kolejny literal z tablicy wierszy,
    1 = odwolanie do wiersza o numerze z tablicy offsetow (bajt; >= $F0 = numer 12-bitowy
    ((b - $F0) << 8) | nastepny bajt). Wiersz = 4 bajty (4 bitplany). Zwraca dane VDP (32 B na kafel)."""
    magic, offs_ptr, rows_ptr, row_count = struct.unpack_from("<4H", rom_data, off)
    if magic != HY_MAGIC:
        raise ValueError(f"brak sygnatury HY pod offsetem ${off:X}")
    if row_count % 8 or offs_ptr != 8 + row_count // 8 or rows_ptr <= offs_ptr:
        raise ValueError("niespojny naglowek HY")
    bitmask = rom_data[off + 8: off + offs_ptr]
    offsets = rom_data[off + offs_ptr: off + rows_ptr]
    rows_base = off + rows_ptr
    out = bytearray()
    oi = ri = 0
    for b in bitmask:
        for i in range(8):
            if not (b >> i) & 1:          # literal: kolejny wiersz z tablicy wierszy
                use = ri
                ri += 4
            else:                         # odwolanie do wczesniejszego wiersza
                use = offsets[oi]
                oi += 1
                if use >= 0xF0:
                    use = ((use - 0xF0) << 8) | offsets[oi]
                    oi += 1
                use *= 4
            out += rom_data[rows_base + use: rows_base + use + 4]
    if oi != len(offsets):
        raise ValueError("nadmiarowe offsety HY")
    return bytes(out)


def planar_to_idx(vdp: bytes, tiles: int) -> np.ndarray:
    """Kafle VDP (4 bitplany na wiersz) -> tablica uint8 [tiles, 8, 8] indeksow 0..15."""
    arr = np.frombuffer(vdp[: tiles * 32], dtype=np.uint8).reshape(tiles, 8, 4)
    bits = np.unpackbits(arr[..., None], axis=-1)       # [t, y, plane, 8], MSB = lewy piksel
    return (bits[:, :, 0] | (bits[:, :, 1] << 1) | (bits[:, :, 2] << 2) | (bits[:, :, 3] << 3)).astype(np.uint8)


def idx_to_planar(tiles: np.ndarray) -> bytes:
    """Odwrotnosc planar_to_idx (do testow kontrolnych): [t, 8, 8] indeksow -> bajty VDP."""
    t = np.asarray(tiles, dtype=np.uint8)
    planes = [np.packbits((t >> b) & 1, axis=-1)[..., 0] for b in range(4)]   # [t, y]
    return np.stack(planes, axis=-1).astype(np.uint8).tobytes()


def sms_3bpp_to_4bpp(raw: bytes) -> bytes:
    """Wiersze kafli 3 bpp (3 bitplany po 3 B na wiersz) -> format VDP 4 bpp (czwarty bitplan 0), jak
    update_sonic_3bpp_sprite (00:37E0)."""
    return b"".join(raw[i:i + 3] + b"\0" for i in range(0, len(raw), 3))


def decode_hy_tiles(rom_data: bytes, off: int, n: int) -> np.ndarray:
    """Pierwsze n kafli z grafiki HY jako indeksy [n, 8, 8]; mniej kafli w HY -> reszta zerami."""
    vdp = decode_hy_art(rom_data, off)
    have = len(vdp) // 32
    out = np.zeros((n, 8, 8), np.uint8)
    k = min(n, have)
    out[:k] = planar_to_idx(vdp, k)
    return out
