"""Pakowanie pikseli <-> bitplany przeplecione wierszami (plan-platforma par. 5.3, 6.2).

Wiersz piksela = kolejno p0, p1, p2, p3, p4, kazdy plan = nw slow 16-bitowych (big endian, piksel 0 = bit 15).
"""
from __future__ import annotations

import numpy as np

NPLANES = 5


def pix_to_words(img: np.ndarray) -> np.ndarray:
    """img [h, w] (w wielokrotnosc 16, wartosci 0..31) -> slowa uint16 [h, 5, w/16]."""
    h, w = img.shape
    assert w % 16 == 0, "szerokosc musi byc wielokrotnoscia 16"
    nw = w // 16
    wt = (1 << (15 - np.arange(16))).astype(np.uint32)
    out = np.zeros((h, NPLANES, nw), np.uint16)
    for p in range(NPLANES):
        bits = ((img >> p) & 1).astype(np.uint32).reshape(h, nw, 16)
        out[:, p, :] = (bits * wt).sum(axis=2).astype(np.uint16)
    return out


def words_to_pix(words: np.ndarray) -> np.ndarray:
    """Odwrotnosc pix_to_words: [h, 5, nw] -> [h, nw*16] uint8."""
    h, npl, nw = words.shape
    sh = (15 - np.arange(16)).astype(np.uint16)
    out = np.zeros((h, nw * 16), np.uint8)
    for p in range(npl):
        bits = ((words[:, p, :, None] >> sh) & 1).astype(np.uint8).reshape(h, nw * 16)
        out |= bits << p
    return out


def words_to_bytes(words: np.ndarray) -> bytes:
    return words.astype(">u2").tobytes()


def bytes_to_words(data: bytes, h: int, nw: int) -> np.ndarray:
    return np.frombuffer(data, dtype=">u2").astype(np.uint16).reshape(h, NPLANES, nw)
