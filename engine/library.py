"""A model catalogue pinned to file digests. Only local commands can fetch or register."""

import hashlib
import json
import re
import shutil
import ssl
import time
import urllib.error
import urllib.request
from pathlib import Path

import certifi
from machine import disk_reserve

CAT = json.loads(Path(__file__).with_name("catalog.json").read_text(encoding="utf8"))
REPOS = {r["id"]: r for r in CAT}


class Problem(Exception):
    def __init__(self, message, status=400, code="invalid_request"):
        self.status, self.code = status, code
        super().__init__(message)


def identify(path):
    # Only register folders explicitly selected on this Mac. No repository code is loaded.
    path = Path(path).expanduser().resolve()
    if not path.is_dir() or not (path / "config.json").is_file():
        raise Problem("请选择含 config.json 的本地 MLX 模型文件夹。")
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,95}", path.name):
        raise Problem("请把模型文件夹改用英文字母、数字、下划线、点或短横线命名。")
    try:
        cfg = json.loads((path / "config.json").read_text())
        idx = path / "model.safetensors.index.json"
        weights = list(path.glob("*.safetensors"))
        if not weights or not (path / "tokenizer_config.json").is_file():
            raise Problem("缺少 safetensors 权重或 tokenizer_config.json。")
        if idx.is_file():
            req = set(json.loads(idx.read_text())["weight_map"].values())
            if not req.issubset({p.name for p in weights}):
                raise Problem("尚有模型分片未下载完成。")
        if cfg.get("model_file") or cfg.get("auto_map"):
            raise Problem("暂不接受要求执行自定义模型代码的目录。")
        arch = cfg["model_type"]
        if not isinstance(arch, str) or not re.fullmatch("[a-z0-9_]+", arch):
            raise Problem("未知的模型架构。")
        total = sum(f.stat().st_size for f in weights)
        max_ctx = int((cfg.get("text_config") or cfg).get("max_position_embeddings") or 8192)
        return dict(
            id=path.name,
            path=str(path),
            weight=total,
            arch=arch,
            vision=bool(cfg.get("vision_config"))
            and arch
            in (
                "qwen3_5",
                "qwen3_5_moe",
                "qwen3_vl",
                "qwen3_vl_moe",
                "qwen2_5_vl",
                "qwen2_vl",
            ),
            context=max_ctx,
        )
    except (OSError, KeyError, TypeError, AttributeError, ValueError) as err:
        raise Problem("权重配置或索引无法读取，请检查文件是否齐全。") from err


def public_catalog():
    return [{k: v for k, v in row.items() if k != "files"} for row in CAT]


def check_file(f, item):
    if not f.exists() or f.stat().st_size != item["size"]:
        return False
    if item["sha256"]:
        with f.open("rb") as handle:
            return hashlib.file_digest(handle, "sha256").hexdigest() == item["sha256"]
    # Unmodified Git blob ID for the small JSON and tokenizer files.
    sha = hashlib.sha1(f"blob {item['size']}\0".encode(), usedforsecurity=False)
    with f.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024**2), b""):
            sha.update(chunk)
    return sha.hexdigest() == item["blob"]


def remaining(row, root):
    # The installer checks integrity on resume, even for an existing full-size partial.
    partial = Path(root) / (".orbital-" + row["revision"] + ".part")
    try:
        if partial.is_symlink() or not partial.is_dir():
            return row["size"]
        here = sum(
            min((partial / i["name"]).stat().st_size, i["size"])
            for i in row["files"]
            if (partial / i["name"]).is_file() and not (partial / i["name"]).is_symlink()
        )
    except OSError:
        return row["size"]
    return max(0, row["size"] - here)


def remaining_by_model(root):
    return {row["id"]: remaining(row, root) for row in CAT}


def fetch(name, root, cancel, progress, reserve=None):
    if name not in REPOS:
        raise Problem("只能下载应用目录内的已校验模型。")
    row = REPOS[name]
    root = Path(root).expanduser().resolve()
    if str(root).startswith("/Volumes/") and not (Path("/Volumes") / root.parts[2]).is_mount():
        raise Problem("下载目标外盘未挂载。请连接磁盘或选择新的存储目录。")
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    dest = root / name
    if dest.exists():
        raise Problem("目标目录已存在。如已有权重，请从本地添加，原文件不会被覆盖。")
    partial = root / (".orbital-" + row["revision"] + ".part")
    if partial.is_symlink():
        raise Problem("下载缓存目录无效。")
    partial.mkdir(mode=0o700, exist_ok=True)
    if reserve is None:
        reserve = disk_reserve(shutil.disk_usage(root).total)
    here = max(0, row["size"] - remaining(row, root))
    if shutil.disk_usage(root).free < row["size"] - here + reserve:
        raise Problem(
            f"空间不足。需下载 {(row['size'] - here) / 1e9:.1f} GB 并为此盘保留 {reserve / 1e9:.1f} GB。"
        )
    ctx = ssl.create_default_context(cafile=certifi.where())
    opener = urllib.request.build_opener(
        urllib.request.ProxyHandler({}), urllib.request.HTTPSHandler(context=ctx)
    )
    done = 0

    def stopped():
        if cancel.is_set():
            raise Problem("下载已暂停。再次点击下载可复用已完成的部分。")

    for entry in sorted(row["files"], key=lambda i: i["size"]):
        stopped()
        filename = entry["name"]
        file = partial / filename
        if file.is_symlink():
            raise Problem("下载缓存路径无效。")
        progress(done, row["size"], filename)
        if check_file(file, entry):
            done += entry["size"]
            continue
        address = (
            f"https://huggingface.co/mlx-community/{name}/resolve/{row['revision']}/{filename}"
        )
        for n in range(4):
            stopped()
            offset = file.stat().st_size if file.is_file() else 0
            if offset >= entry["size"]:
                offset = 0
            h = {"User-Agent": "OrbitalMLX/1.1", "Accept-Encoding": "identity"}
            if offset:
                h["Range"] = f"bytes={offset}-"
            try:
                req = urllib.request.Request(address, headers=h)
                with opener.open(req, timeout=45) as resp:
                    if not resp.url.startswith("https://"):
                        raise Problem("下载源未使用 HTTPS。")
                    if resp.status == 200:
                        offset = 0
                    elif resp.status != 206 or not resp.getheader("Content-Range", "").startswith(
                        f"bytes {offset}-"
                    ):
                        raise Problem("下载断点不一致，请重试。")
                    tic = 0
                    with file.open("ab" if offset else "wb") as stream:
                        for data in iter(lambda: resp.read(1024 * 256), b""):
                            stopped()
                            offset += len(data)
                            if offset > entry["size"]:
                                raise Problem("文件大小与发布记录不符。")
                            stream.write(data)
                            if time.monotonic() - tic > 0.22:
                                progress(done + offset, row["size"], filename)
                                tic = time.monotonic()
                progress(done + offset, row["size"], "校验 " + filename)
                if not check_file(file, entry):
                    if offset < entry["size"]:
                        raise OSError("Short transfer")
                    raise Problem("完整性校验未通过，请重试。")
                break
            except (OSError, urllib.error.URLError) as err:
                if n == 3:
                    raise Problem(
                        f"无法完成 {filename}。检查网络、剩余空间或改用本地导入。"
                    ) from err
                cancel.wait(n + 1)
        done += entry["size"]
    stopped()
    if dest.exists():
        raise Problem("同名模型已存在。")
    partial.rename(dest)
    return identify(dest)
