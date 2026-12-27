"""Prepare the matching MLX + Metal pair for each macOS generation from public PyPI."""

import hashlib
import io
import json
import sys
import zipfile
from pathlib import Path
from urllib.request import urlopen

runtime = Path(sys.argv[1]).resolve()
if not runtime.is_dir():
    raise SystemExit("stage runtime first")
for version in [15, 26, 27]:
    dst = runtime / "apple" / str(version)
    if version == 27 and not (dst / "mlx/core.cpython-312-darwin.so").exists():
        source = runtime / "lib/python3.12/site-packages/mlx"
        if (source / "lib/libmlx.dylib").exists():
            # Wheels in the base installation may be from any supported OS.
            from subprocess import check_output

            original = check_output(
                ["/usr/bin/vtool", "-show-build", str(source / "lib/libmlx.dylib")]
            ).decode()
            if "minos 27." in original:
                continue
    for pkg in ("mlx", "mlx-metal"):
        d = json.load(urlopen("https://pypi.org/pypi/" + pkg + "/0.33.0/json", timeout=40))
        w = next(
            a
            for a in d["urls"]
            if a["filename"].endswith("macosx_" + str(version) + "_0_arm64.whl")
            and ("cp312-" in a["filename"] or "py3-none" in a["filename"])
        )
        print(w["filename"], flush=True)
        with urlopen(w["url"], timeout=90) as r:
            body = r.read()
        if hashlib.sha256(body).hexdigest() != w["digests"]["sha256"]:
            raise ValueError("wheel integrity mismatch")
        with zipfile.ZipFile(io.BytesIO(body)) as z:
            for f in z.namelist():
                if (
                    not f.startswith("mlx/")
                    or ".." in f
                    or not f.endswith((".so", ".dylib", ".metallib"))
                ):
                    continue
                z.extract(f, dst)
