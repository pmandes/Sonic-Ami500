"""Krok 10 - model GHZ1 z ROM-u albo dane syntetyczne fixture.

Dla --assets sms zapewnia model GHZ1 w build/sms/ghz1; fixture nie wymaga ROM-u.
Wynik: ctx.out['model_dir'] (Path katalogu modelu), ctx.out['scene'] (Path scene.json dla refrender.py).
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

NAME = "dane syntetyczne (fixture)"
RUN_IN_TEST = True          # programy testowe platformy (--test) uzywaja zasobow fixture


def run(ctx) -> None:
    sys.path.insert(0, str(ctx.root))
    from tools.conv import fixture  # noqa: PLC0415
    if ctx.assets != "fixture":
        from tools.sms import levels  # noqa: PLC0415
        from tools.sms.rom import Rom  # noqa: PLC0415
        levels.ensure_model(Rom.load(), 0)
        ctx.out["model_dir"] = levels.model_dir(0)
        ctx.log("  model GHZ1: %s" % ctx.out["model_dir"])
        return
    out = ctx.root / "build" / "fixture" / "model"
    fixture.build(out)
    scene = out.parent / "scene.json"
    scene.write_text(json.dumps(fixture.default_scene(out), indent=1), encoding="utf-8", newline="\n")
    ctx.out["model_dir"] = out
    ctx.out["scene"] = scene
    ctx.log("  fixture: %s" % out)
