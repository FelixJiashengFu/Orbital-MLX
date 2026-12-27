"""Local-only hardware report, device-aware limits, and an optional minimal peer summary."""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
from pathlib import Path

import psutil

GIB = 1 << 30
CONTEXTS = (4096, 8192, 16384, 32768, 65536)


def positive(raw, maximum=4096):
    if type(raw) is int:
        return raw if 0 < raw <= maximum else None
    if isinstance(raw, str) and re.fullmatch(r"[0-9]{1,4}", raw.strip()):
        return positive(int(raw), maximum)
    return None


def recommended_context(ram):
    """Heuristic starting window, not a claim about any model's KV footprint."""
    target = ram // (2 * 1024**2)
    return max((v for v in CONTEXTS if v <= target), default=CONTEXTS[0])


def memory_budget(total, metal_limit=None):
    # A model cannot spend the whole device's memory on weights alone.
    ceiling = max(0, min(int(total * 0.72), total - 4 * GIB))
    return min(ceiling, metal_limit) if metal_limit and metal_limit > 0 else ceiling


def disk_reserve(total):
    return min(30 * GIB, max(3 * GIB, int(total * 0.04)))


def volume(folder):
    """A disconnected external drive must not be represented by the boot volume."""
    p = Path(folder).expanduser()
    try:
        if (
            len(p.parts) > 2
            and p.parts[1] == "Volumes"
            and not (Path("/Volumes") / p.parts[2]).is_mount()
        ):
            return None, None
        while not p.exists() and p != p.parent:
            p = p.parent
        usage = shutil.disk_usage(p)
        return usage.total, usage.free
    except (OSError, ValueError, RuntimeError):
        return None, None


def sys_value(name):
    try:
        return subprocess.check_output(
            ["/usr/sbin/sysctl", "-n", name], text=True, timeout=1, stderr=subprocess.DEVNULL
        ).strip()
    except (OSError, subprocess.SubprocessError, UnicodeError):
        return ""


def hardware_profile():
    try:
        # Read only local machine and integrated GPU reports. Never persist the raw response.
        return json.loads(
            subprocess.check_output(
                [
                    "/usr/sbin/system_profiler",
                    "SPHardwareDataType",
                    "SPDisplaysDataType",
                    "-detailLevel",
                    "mini",
                    "-json",
                ],
                timeout=4,
                stderr=subprocess.DEVNULL,
            )
        )
    except (OSError, subprocess.SubprocessError, ValueError):
        return {}


def text(value):
    if isinstance(value, str) and 0 < len(value.strip()) <= 84 and value.strip().isprintable():
        return value.strip()
    return None


def rows(profile, key):
    values = profile.get(key) if isinstance(profile, dict) else None
    return [e for e in values if isinstance(e, dict)] if isinstance(values, list) else []


def detect(profile=None, sysctl=sys_value):
    profile = hardware_profile() if profile is None else profile
    hw = next(iter(rows(profile, "SPHardwareDataType")), {})
    code = text(sysctl("hw.model")) or text(hw.get("machine_model"))
    kind = text(hw.get("machine_name")) or code or "Mac"
    chip = text(sysctl("machdep.cpu.brand_string")) or text(hw.get("chip_type")) or "芯片信息不可用"
    cores = (
        positive(sysctl("hw.physicalcpu"))
        or positive(psutil.cpu_count(logical=False))
        or positive(psutil.cpu_count())
    )
    graphics = rows(profile, "SPDisplaysDataType")
    integrated = next(
        (row for row in graphics if row.get("sppci_model") == chip or row.get("_name") == chip),
        None,
    )
    if (
        not integrated
        and len(graphics) == 1
        and str(graphics[0].get("sppci_model", "")).startswith("Apple ")
    ):
        integrated = graphics[0]
    integrated = integrated or {}
    gpu = positive(integrated.get("sppci_cores")) or positive(os.getenv("ORBITAL_GPU_CORES"))
    metal = None
    limit = os.getenv("ORBITAL_METAL_BUDGET", "")
    if limit.isascii() and limit.isdecimal() and len(limit) <= 15 and int(limit) > 0:
        metal = int(limit)
    clusters = []
    for n in range(positive(sysctl("hw.nperflevels"), 8) or 0):
        name = text(sysctl(f"hw.perflevel{n}.name"))
        ncores = positive(sysctl(f"hw.perflevel{n}.physicalcpu"))
        if name and ncores:
            clusters.append(dict(name=name, cores=ncores))
    if sum(c["cores"] for c in clusters) != cores:
        clusters = []
    return dict(
        name=kind,
        code=code,
        chip=chip,
        cpu=cores,
        gpu=gpu,
        clusters=clusters,
        metalLimit=metal,
        systemTotal=volume("/")[0],
        ram=psutil.virtual_memory().total,
    )


def summary(device):
    # Only fields supported by both peers. Never advertise hardware ID, disk paths or serials.
    if not isinstance(device, dict):
        return None
    name, chip = text(device.get("name")), text(device.get("chip"))
    ram = positive(device.get("ram"), 1 << 52)
    if not (name and chip and ram):
        return None
    return dict(
        name="Mac" if name == device.get("code") else name,
        chip=chip,
        ram=ram,
        cpu=positive(device.get("cpu")),
        gpu=positive(device.get("gpu")),
    )
