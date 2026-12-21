"""Wspolny wybor wariantu budowy i lokalizacji artefaktow testowych."""
from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Variant:
    media: str = "adf"
    low512: bool = False

    def __post_init__(self) -> None:
        if self.media not in ("adf", "whd"):
            raise ValueError("nieznany nosnik: %s" % self.media)
        if self.media == "whd" and self.low512:
            raise ValueError("wariant 512 KiB wymaga nosnika adf")

    @property
    def dirname(self) -> str:
        return "ocs-512" if self.low512 else "ocs-whd" if self.media == "whd" else "ocs"

    @property
    def build_args(self) -> list[str]:
        return ["--media", self.media] + (["--a500-512"] if self.low512 else [])

    def test_image(self, root: Path) -> Path:
        base = Path(root) / "build" / self.dirname
        return base / ("Disk.1" if self.media == "whd" else "SonicAmi500-%s-test.adf" % self.dirname)

    def test_package(self, root: Path) -> Path:
        if self.media != "whd":
            raise ValueError("pakiet testowy istnieje tylko dla WHDLoad")
        return Path(root) / "build" / self.dirname / "dist" / "whd" / "SonicAmi500"
