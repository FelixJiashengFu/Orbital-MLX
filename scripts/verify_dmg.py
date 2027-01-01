"""Verify the disk image and start its bundled engine in a clean, isolated home."""

import json
import os
import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path


def verify(root):
    app = root / "Orbital MLX.app"
    resources = app / "Contents/Resources"
    runtime = resources / "runtime"
    shortcut = root / "Applications"
    if not shortcut.is_symlink() or os.readlink(shortcut) != "/Applications":
        raise ValueError("Missing Applications shortcut")
    if (resources / "QA-build").exists():
        raise ValueError("QA build in disk image")
    expected = plistlib.loads((Path(__file__).resolve().parents[1] / "mac/Info.plist").read_bytes())
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    for key in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion"):
        if info[key] != expected[key]:
            raise ValueError(f"Unexpected {key} in disk image")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    subprocess.run(
        ["lipo", str(app / "Contents/MacOS/OrbitalMLX"), "-verify_arch", "arm64"], check=True
    )
    for version in ("15", "26", "27"):
        backend = runtime / "apple" / version / "mlx"
        if not backend.exists() and version == "27":
            # backends.py reuses the default 27 wheel on macOS 27 builders.
            backend = runtime / "lib/python3.12/site-packages/mlx"
        for pattern in ("core*.so", "lib/libmlx.dylib", "**/*.metallib"):
            if not any(f.stat().st_size for f in backend.glob(pattern)):
                raise ValueError(f"Incomplete MLX runtime for macOS {version}: {pattern}")
    print("PASS signature, architecture, Applications link and bundled MLX backends", flush=True)

    python = runtime / "bin/python3.12"
    with tempfile.TemporaryDirectory() as home:
        options = dict(
            cwd=home,
            env={"HOME": home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"},
            stdout=subprocess.PIPE,
            check=True,
            timeout=45,
        )
        prefix = subprocess.run(
            [python, "-IB", "-c", "import sys; print(sys.base_prefix)"], **options
        )
        if Path(prefix.stdout.decode().strip()).resolve() != runtime.resolve():
            raise ValueError("Interpreter is using the wrong runtime")
        proc = subprocess.run(
            [python, "-IBu", resources / "engine/main.py", home],
            input=b'{"op":"quit"}\n',
            **options,
        )
        events = [json.loads(line) for line in proc.stdout.splitlines()]
        catalog = next(e for e in events if e["event"] == "catalog")
        state = next(e for e in events if e["event"] == "state")
        if catalog["version"] != info["CFBundleShortVersionString"]:
            raise ValueError("Engine and app versions do not match")
        print(f"PASS mounted app and engine {catalog['version']} (build {info['CFBundleVersion']})")
        if not catalog["items"] or any(e["event"] in ("fatal", "failure") for e in events):
            raise ValueError("Engine did not start cleanly")
        if any(state[k] for k in ("localURL", "networkURL", "bridgeURL", "models", "keys")):
            raise ValueError("Unexpected listeners or user state")
    print("PASS relocated Python and mounted engine startup without listeners or user state")


def main(image):
    mount = Path(tempfile.mkdtemp(prefix="orbital-dmg-"))
    try:
        subprocess.run(
            ["hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", mount, image],
            check=True,
        )
        try:
            verify(mount)
        finally:
            subprocess.run(["hdiutil", "detach", mount], check=True)
    finally:
        if mount.exists() and not mount.is_mount():
            mount.rmdir()


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve(strict=True))
