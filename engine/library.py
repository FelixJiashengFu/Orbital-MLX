"""A model catalogue pinned to file digests. Only local commands can fetch or register."""

import errno
import hashlib
import http.client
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

APP_VERSION = "1.2.0"
CAT = json.loads(Path(__file__).with_name("catalog.json").read_text(encoding="utf8"))
REPOS = {r["id"]: r for r in CAT}


class Problem(Exception):
    def __init__(self, message, status=400, code="invalid_request"):
        self.status, self.code = status, code
        super().__init__(message)


def identify(path):
    # Only register folders explicitly selected on this Mac. No repository code is loaded.
    path = Path(path).expanduser().resolve()
    return _inspect(path, path.name)


def _inspect(path, name):
    if not path.is_dir() or not (path / "config.json").is_file():
        raise Problem("请选择含 config.json 的本地 MLX 模型文件夹。")
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,95}", name):
        raise Problem("请把模型文件夹改用英文字母、数字、下划线、点或短横线命名。")
    try:
        cfg = json.loads((path / "config.json").read_text(encoding="utf8"))
        idx = path / "model.safetensors.index.json"
        weights = list(path.glob("*.safetensors"))
        if not weights or not (path / "tokenizer_config.json").is_file():
            raise Problem("缺少 safetensors 权重或 tokenizer_config.json。")
        if any(not f.is_file() or not f.stat().st_size for f in weights):
            raise Problem("权重分片为空或不是普通文件，请先补全模型。")
        if idx.is_file():
            req = set(json.loads(idx.read_text(encoding="utf8"))["weight_map"].values())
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
            id=name,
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


def _check_pause(cancel):
    if cancel is not None and cancel.is_set():
        raise Problem("下载已暂停，可从模型库续传。", code="download_paused")


def check_file(f, item, cancel=None):
    if not f.is_file() or f.stat().st_size != item["size"]:
        return False
    if item["sha256"]:
        sha = hashlib.sha256()
    else:
        # Unmodified Git blob ID for the small JSON and tokenizer files.
        sha = hashlib.sha1(f"blob {item['size']}\0".encode(), usedforsecurity=False)
    with f.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024**2), b""):
            _check_pause(cancel)
            sha.update(chunk)
    return sha.hexdigest() == (item["sha256"] or item["blob"])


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


def _check_space(folder, need, reserve):
    if shutil.disk_usage(folder).free < need + reserve:
        raise Problem(f"空间不足。需下载 {need / 1e9:.2f} GB 并为此盘保留 {reserve / 1e9:.1f} GB。")


def _transfer(opener, address, file, size, cancel, report, reserve):
    """Continue exactly the cached prefix, or restart this file if Range is ignored."""
    cached = file.stat().st_size if file.is_file() else 0
    headers = {"User-Agent": f"OrbitalMLX/{APP_VERSION}", "Accept-Encoding": "identity"}
    if cached:
        headers["Range"] = f"bytes={cached}-"
    request = urllib.request.Request(address, headers=headers)
    with opener.open(request, timeout=45) as resp:
        _check_pause(cancel)
        if not resp.url.startswith("https://"):
            raise Problem("下载源未使用 HTTPS。")
        if resp.status != 200 and (
            resp.status != 206
            or resp.getheader("Content-Range", "") != f"bytes {cached}-{size - 1}/{size}"
        ):
            raise Problem(f"{file.name} 下载断点与固定版本不一致，已保留缓存。请稍后重试。")
        offset = 0 if resp.status == 200 else cached
        tick = 0
        next_check = cached + 64 * 1024**2
        # If the server ignores Range and drops the connection again, preserve the
        # cached tail until replacement bytes arrive. Always verify the whole file.
        with file.open("r+b" if cached else "wb") as stream:
            stream.seek(offset)
            for data in iter(lambda: resp.read(256 * 1024), b""):
                _check_pause(cancel)
                offset += len(data)
                if offset > size:
                    raise Problem(f"{file.name} 的大小与发布记录不符。")
                stream.write(data)
                if offset >= next_check:
                    _check_space(file.parent, size - offset, reserve)
                    next_check = offset + 64 * 1024**2
                if time.monotonic() - tick > 0.22:
                    report(max(offset, cached), file.name)
                    tick = time.monotonic()
    if offset < size:
        raise ConnectionError("Short transfer")


def _retry_delay(error, filename, attempt):
    delay = 2**attempt
    if isinstance(error, urllib.error.HTTPError):
        error.close()
        if error.code not in (408, 429) and not 500 <= error.code <= 599:
            raise Problem(
                f"下载源拒绝了 {filename}（HTTP {error.code}）。请检查模型来源或从本地添加。"
            ) from error
        retry = error.headers.get("Retry-After", "") if error.headers else ""
        if retry.isdecimal() and len(retry) < 6:
            delay = max(delay, int(retry))
    elif isinstance(getattr(error, "reason", error), ssl.SSLCertVerificationError):
        raise Problem("无法验证下载源的 HTTPS 证书。请检查系统时间和网络。") from error
    elif isinstance(error, OSError) and error.errno in (
        errno.ENOSPC,
        errno.EROFS,
        errno.EACCES,
        errno.EIO,
        errno.ENOENT,
        errno.ENODEV,
    ):
        raise Problem(f"无法写入 {filename}。请检查下载盘是否已挂载、可写且有足够空间。") from error
    if attempt >= 3 or delay > 60:
        raise Problem(f"无法完成 {filename}。已保留下载进度，请检查网络后再续传。") from error
    return delay


def fetch(name, root, cancel, progress, reserve=None):
    if name not in REPOS:
        raise Problem("只能下载应用目录内的已校验模型。")
    row = REPOS[name]
    root = Path(root).expanduser().resolve()
    if str(root).startswith("/Volumes/") and not (Path("/Volumes") / root.parts[2]).is_mount():
        raise Problem("下载目标外盘未挂载。请连接磁盘或选择新的存储目录。")
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    dest = root / name
    if dest.exists() or dest.is_symlink():
        raise Problem("目标目录已存在。如已有权重，请从本地添加，原文件不会被覆盖。")
    partial = root / (".orbital-" + row["revision"] + ".part")
    if partial.is_symlink() or (partial.exists() and not partial.is_dir()):
        raise Problem("下载缓存目录无效。")
    partial.mkdir(mode=0o700, exist_ok=True)
    names = {entry["name"] for entry in row["files"]}
    for item in partial.iterdir():
        if item.is_symlink() or not item.is_file() or item.stat().st_nlink != 1:
            raise Problem("下载缓存路径无效，请选择新的下载目录。")
        if item.name not in names and item.name != ".DS_Store":
            raise Problem("下载缓存中有清单以外的文件，请检查缓存或选择新的下载目录。")
    if reserve is None:
        reserve = disk_reserve(shutil.disk_usage(root).total)
    total = row["size"]
    done = total - remaining(row, root)
    _check_space(root, total - done, reserve)
    ctx = ssl.create_default_context(cafile=certifi.where())
    opener = urllib.request.build_opener(
        urllib.request.ProxyHandler({}), urllib.request.HTTPSHandler(context=ctx)
    )

    for entry in sorted(row["files"], key=lambda i: i["size"]):
        _check_pause(cancel)
        filename = entry["name"]
        file = partial / filename
        if file.is_symlink():
            raise Problem("下载缓存路径无效。")
        size = entry["size"]
        cached = min(file.stat().st_size, size) if file.is_file() else 0
        # Keep later cached shards visible while checking or resuming this one.
        done -= cached

        def report(offset, phase):
            progress(done + offset, total, phase)

        if cached == size:
            report(cached, "校验 " + filename)
            if check_file(file, entry, cancel):
                done += size
                continue
            _check_pause(cancel)
            file.unlink()
            cached = 0
            report(0, "缓存校验失败，重新下载 " + filename)
        _check_space(root, total - done - cached, reserve)
        address = (
            f"https://huggingface.co/mlx-community/{name}/resolve/{row['revision']}/{filename}"
        )
        for n in range(4):
            _check_pause(cancel)
            report(cached, filename)
            try:
                _transfer(opener, address, file, size, cancel, report, reserve)
                break
            except (OSError, http.client.HTTPException) as err:
                _check_pause(cancel)
                cached = file.stat().st_size if file.is_file() else 0
                if cached == size and isinstance(err, (ConnectionError, http.client.HTTPException)):
                    break  # Connection reset after the final chunk. Verify the local file.
                delay = _retry_delay(err, filename, n)
                report(cached, f"{delay} 秒后重试 {n + 1}/3 · {filename}")
                cancel.wait(delay)
        report(size, "校验 " + filename)
        if not check_file(file, entry, cancel):
            file.unlink()  # Never leave a failed digest displayed as a 100% download.
            raise Problem(f"{filename} 完整性校验失败。已清除此分片，重试时会保留其他分片。")
        done += size
    _check_pause(cancel)
    model = _inspect(partial, name)
    _check_pause(cancel)
    if dest.exists() or dest.is_symlink():
        raise Problem("同名模型已存在。")
    partial.rename(dest)
    return {**model, "path": str(dest)}
