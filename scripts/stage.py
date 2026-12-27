"""Stage relocatable arm64 CPython and a locked local-only MLX runtime."""

import platform
import shutil
import sys
import sysconfig
from importlib import metadata
from pathlib import Path

from relocate import relocate

if (
    platform.machine() != "arm64"
    or platform.system() != "Darwin"
    or sys.version_info[:2] != (3, 12)
    or sys.base_prefix == sys.prefix
):
    raise SystemExit("Run using a venv of uv-managed macOS arm64 CPython 3.12.")
base = Path(sys.base_prefix)
source = Path(sysconfig.get_path("purelib"))
root = Path(sys.argv[1]).resolve()
if root.exists():
    raise SystemExit("Runtime folder already exists")
(root / "bin").mkdir(parents=True)
(root / "lib").mkdir()
shutil.copy2(base / "bin/python3.12", root / "bin/python3.12")
shutil.copy2(base / "lib/libpython3.12.dylib", root / "lib/libpython3.12.dylib")
ignore = shutil.ignore_patterns(
    "__pycache__",
    "*.pyc",
    "*.pyo",
    "site-packages",
    "test",
    "tests",
    "tkinter",
    "idlelib",
    "turtledemo",
    "ensurepip",
    "venv",
)
stdlib = root / "lib/python3.12"
shutil.copytree(base / "lib/python3.12", stdlib, ignore=ignore)
relocate(root)
p = stdlib / "site-packages"


def ignore_pkg(path, names):
    return [
        s
        for s in names
        if s in (".DS_Store", "__pycache__", "_virtualenv.pth", "_virtualenv.py")
        or s.endswith((".pyc", ".pyo"))
        or (s in ("direct_url.json", "uv_cache.json") and path.endswith(".dist-info"))
    ]


shutil.copytree(source, p, ignore=ignore_pkg)
# Permit a relocatable executable while keeping third-party licenses.
for x in (p / "mlx" / "lib" / "cmake", p / "mlx" / "include"):
    if x.is_dir():
        shutil.rmtree(x)
notices = []
for d in sorted(metadata.distributions(path=[str(p)]), key=lambda d: d.name.lower()):
    notices.append(
        d.name
        + " "
        + d.version
        + "   "
        + (d.metadata.get("License-Expression") or d.metadata.get("License", "")).split("\n")[0][
            :200
        ]
    )
(root / "Dependencies.txt").write_text("\n".join(notices) + "\n")
print("Staged", len(notices), "distributions")
