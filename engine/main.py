"""Private JSON-lines IPC. The file descriptor allocated by the host app is the only control plane."""

import os
import platform
import sys
from pathlib import Path

if sys.platform == "darwin":
    os_version = int(platform.mac_ver()[0].split(".")[0])
    backend = (
        Path(sys.executable).resolve().parents[1]
        / "apple"
        / str(27 if os_version >= 27 else 26 if os_version >= 26 else 15)
    )
    if backend.is_dir():
        sys.path.insert(0, str(backend))


sys.path.insert(0, str(Path(__file__).resolve().parent))
os.umask(0o077)
os.environ.update(
    HF_HUB_OFFLINE="1",
    HF_HUB_DISABLE_TELEMETRY="1",
    HF_HUB_DISABLE_IMPLICIT_TOKEN="1",
    TRANSFORMERS_OFFLINE="1",
    HF_HUB_DISABLE_UPDATE_CHECK="1",
    TOKENIZERS_PARALLELISM="false",
    TRANSFORMERS_VERBOSITY="error",
    HF_HUB_DISABLE_PROGRESS_BARS="1",
)
import asyncio
import json
import logging
import threading
import time
from contextlib import suppress

import aiohttp
import psutil
from api import MAX_BODY, Air, Studio
from library import (
    APP_VERSION,
    REPOS,
    Problem,
    fetch,
    identify,
    public_catalog,
    remaining,
    remaining_by_model,
)
from machine import CONTEXTS, detect, disk_reserve, memory_budget, recommended_context, volume
from private import Vault, interfaces, remote_error


def now():
    return int(time.time())


class Control:
    def __init__(self, root, output):
        self.v = Vault(root)
        self.output = output
        self.studio = Studio(self.v, self.state)
        self.air = Air()
        self.bench = None
        self.step = 0
        self.speech = None
        self.remote_speech = False
        self.fetcher = None
        self.fetch_stop = threading.Event()
        self.progress = None
        self.update_identity(detect())
        self.cpu = psutil.cpu_percent()
        self.cpu_tick = time.monotonic()
        self.proc = psutil.Process()
        self.work = set()
        self.locks = asyncio.Lock()
        self.closing = False
        self.net = interfaces() + [{"ip": "127.0.0.1", "name": "仅本机测试"}]

    def update_identity(self, device):
        self.hardware = device["chip"]
        self.studio.device = device
        self.studio.engine.cap = memory_budget(device["ram"], device["metalLimit"])
        self.recommended = recommended_context(device["ram"])
        if self.v.data["automatic"]:
            self.v.data["context"] = self.recommended

    def event(self, kind, **data):
        if self.closing:
            return
        self.output({"event": kind, **data})

    def metrics(self):
        st = self.studio
        engine = st.engine
        mem = psutil.virtual_memory()
        if time.monotonic() - self.cpu_tick >= 0.9:
            self.cpu = psutil.cpu_percent()
            self.cpu_tick = time.monotonic()
        total, free = volume(self.v.data["folder"])
        local = self.studio.device
        return dict(
            chip=self.hardware,
            platform=platform.mac_ver()[0],
            cpu=local["cpu"] or 0,
            device=local,
            diskTotal=total,
            diskReserve=disk_reserve(total) if total else None,
            ram=mem.total,
            used=mem.total - mem.available,
            swap=psutil.swap_memory().used,
            free=free or 0,
            rss=self.proc.memory_info().rss,
            cpuUsage=self.cpu,
            budget=engine.cap,
            activeBytes=engine.bytes,
            loaded=engine.loaded or "",
            phase=engine.stage,
            queue=max(0, len(st.live) - int(bool(st.running))),
            running=st.running or "",
            time=now(),
        )

    def state(self):
        d = self.v.data
        st = self.studio
        self.event(
            "state",
            metrics=self.metrics(),
            models=d["models"],
            keys=self.v.keys(),
            stats=d["stats"],
            localURL=st.local_url,
            bench=self.step,
            benchmark=d.get("benchmark"),
            networkURL=st.remote_url,
            fingerprint=st.pin,
            connected=self.air.linked,
            airURL=self.air.url,
            bridgeURL=self.air.local_url,
            airModels=self.air.models,
            peerDevice=self.air.device,
            automatic=d["automatic"],
            recommended=self.recommended,
            shareHardware=d["shareHardware"],
            context=d["context"],
            rpm=d["rpm"],
            ttl=d["ttl"],
            folder=d["folder"],
            remaining=remaining_by_model(d["folder"]),
            net=self.net,
            progress=self.progress,
            active=[
                dict(
                    id=k,
                    model=r["model"],
                    created=r["created"],
                    running=k == st.running,
                    nativeChat=r["chat_task"] is not None,
                )
                for k, r in st.live.items()
            ],
        )

    async def watch(self):
        i = 0
        while True:
            await asyncio.sleep(2)
            st = self.studio
            d = self.v.data
            if (
                d["ttl"]
                and st.engine.loaded
                and not st.live
                and not st.lock.locked()
                and time.monotonic() - st.engine.last > 60 * d["ttl"]
            ):
                await st.operate(None)
                self.state()
            if i % 5 == 0:
                with suppress(Exception):
                    self.net = interfaces() + [{"ip": "127.0.0.1", "name": "仅本机测试"}]
                self.state()
            else:
                self.event("metrics", metrics=self.metrics())
            i += 1

    def register(self, row):
        old = self.studio.available.get(row["id"])
        if old:
            if old["path"] == row["path"]:
                return old
            raise Problem("另一个目录的同名模型已注册。请先移出旧项，或给新目录改名。")
        if len(self.v.data["models"]) >= 80:
            raise Problem("最多注册 80 个模型。")
        row.update(added=now(), shared=False)
        self.v.data["models"].append(row)
        try:
            self.v.save()
        except Exception:
            self.v.data["models"].pop()
            raise
        self.studio.refresh()
        return row

    async def download(self, model, root):
        loop = asyncio.get_running_loop()
        job = asyncio.current_task()

        def update(payload):
            if self.fetcher is job and not self.fetch_stop.is_set():
                self.progress = payload
                self.event("progress", progress=payload)

        def report(done, total, file):
            loop.call_soon_threadsafe(update, dict(id=model, done=done, total=total, file=file))

        try:
            row = await asyncio.to_thread(fetch, model, root, self.fetch_stop, report)
            try:
                self.register(row)
            except OSError as exc:
                raise Problem(
                    f"已下载 {model}，但登记失败。请检查数据目录权限后从本地添加。"
                ) from exc
        except Problem as e:
            if e.code == "download_paused":
                result = dict(kind="paused")
            else:
                result = dict(kind="failure", action="download", message=str(e))
        except Exception as e:
            result = dict(
                kind="failure",
                action="download",
                message=f"无法保存 {model}（{type(e).__name__}）。请检查下载目录和磁盘空间。",
            )
        else:
            result = dict(kind="downloaded")
        finally:
            self.fetcher = None
            self.progress = None
            self.state()
        # The client can act on this result immediately using the refreshed model list.
        self.event(model=model, **result)

    async def remote_chat(self, payload, piece):
        if not self.air.linked:
            raise Problem("请先连接主机。")
        usage, finish = {}, ""
        async with aiohttp.ClientSession(
            timeout=aiohttp.ClientTimeout(total=920, connect=12), trust_env=False
        ) as session:
            async with session.post(
                self.air.url + "/chat/completions",
                json=payload,
                ssl=self.air.pin,
                allow_redirects=False,
                headers={"Authorization": "Bearer " + self.air.raw},
            ) as r:
                if r.status != 200:
                    try:
                        message = (await r.json())["error"]["message"]
                    except Exception:
                        message = "服务器拒绝请求。"
                    raise Problem(message)
                async for line in r.content:
                    if not line.startswith(b"data: "):
                        continue
                    if line.strip() == b"data: [DONE]":
                        return dict(
                            tokens=usage.get("completion_tokens", 0),
                            prompt=usage.get("prompt_tokens", 0),
                            finish=finish,
                        )
                    part = json.loads(line[6:])
                    if "error" in part:
                        raise Problem(part["error"]["message"])
                    if part.get("usage"):
                        usage = part["usage"]
                    for item in part["choices"]:
                        text = item.get("delta", {}).get("content", "")
                        if text:
                            piece(text)
                        if item.get("finish_reason"):
                            finish = item["finish_reason"]
        raise Problem("连接在输出结束前中断。")

    async def chat(self, d):
        uid = d["id"]
        start = time.monotonic()
        first = None

        def piece(text):
            nonlocal first
            if first is None and text.strip():
                first = time.monotonic() - start
            self.event("token", id=uid, text=text)

        try:
            payload = dict(
                model=d["model"],
                messages=d["messages"],
                temperature=d.get("temperature", 0.3),
                max_tokens=d.get("maxTokens", 1024),
                stream=True,
                stream_options=dict(include_usage=True),
            )
            via = d.get("via", "local")
            if via == "air":
                result = await self.remote_chat(payload, piece)
            elif via == "local":
                async with asyncio.timeout(920):
                    result = await self.studio.native(payload, on_piece=piece)
            else:
                raise Problem("请选择本机或已连接的远程主机。")
            self.event(
                "complete",
                id=uid,
                seconds=time.monotonic() - start,
                tokens=result["tokens"],
                prompt=result["prompt"],
                first=first or 0,
                finish=result["finish"],
            )
        except asyncio.CancelledError:
            self.event(
                "complete",
                id=uid,
                seconds=time.monotonic() - start,
                tokens=0,
                prompt=0,
                first=first or 0,
                finish="cancelled",
            )
        except Exception as exc:
            if d.get("via") == "air":
                exc = remote_error(exc)
            elif not isinstance(exc, Problem):
                exc = Problem("本机推理未完成，请检查模型、内存或缩短输入后重试。")
            self.event("failure", id=uid, action="chat", message=str(exc))
        finally:
            self.speech = None
            self.state()

    async def benchmark(self, model):
        from statistics import median

        st = self.studio
        rows = []
        prompt = "请用简体中文分五段，详细解释精密度与准确度的区别，再举出两种误差来源和合适的对照方式。答案至少三百字。"
        try:
            for i in range(4):
                self.step = i + 1
                self.state()
                async with asyncio.timeout(420):
                    row = await st.native(
                        {
                            "model": model,
                            "messages": [{"role": "user", "content": prompt}],
                            "temperature": 0,
                            "max_tokens": 96,
                        },
                        bench=True,
                    )
                if row["tps"] <= 0 or not row["first"]:
                    raise Problem("没有足够的有效输出，未记录本轮测速。")
                rows.append(row)
            measurements = rows[1:]
            self.v.data["benchmark"] = {
                "model": model,
                "chip": self.hardware,
                "created": now(),
                "warmup": rows[0]["seconds"],
                "peak": max(i["peak"] for i in measurements),
                **{
                    k: median(i[k] for i in measurements)
                    for k in ("first", "tps", "seconds", "tokens")
                },
            }
            self.v.save()
            self.event("measured")
        except asyncio.CancelledError:
            pass
        except Exception as e:
            message = str(e) if isinstance(e, Problem) else "本机测速未完成，请检查模型或稍后重试。"
            self.event("failure", action="bench", message=message)
        finally:
            self.bench = None
            self.step = 0
            st.benchmarking = False
            self.state()

    async def cancel_benchmark(self):
        if self.bench:
            self.bench.cancel()
            await asyncio.gather(self.bench, return_exceptions=True)
            self.bench = None
            self.step = 0
            self.studio.benchmarking = False

    def settings(self, d):
        context = d["context"]
        rpm = d["rpm"]
        ttl = d["ttl"]
        if (
            context not in CONTEXTS
            or type(context) is not int
            or type(rpm) is not int
            or not 1 <= rpm <= 120
            or ttl not in [0, 1, 5, 15, 30, 60]
        ):
            raise Problem("设置不在可用范围内。")
        auto = d.get("automatic") is True
        self.v.data.update(
            context=self.recommended if auto else context, automatic=auto, rpm=rpm, ttl=ttl
        )
        self.v.save()

    async def apply(self, d):
        op = d["op"]
        st = self.studio
        if self.bench and op in ("load", "unload", "remove", "clear", "settings"):
            raise Problem("请先完成或取消测速。")
        if op == "bench":
            if self.bench or st.live or st.lock.locked():
                raise Problem("请待其它推理请求结束。")
            if d.get("model") not in st.available:
                raise Problem("请先选择本机模型。")
            st.benchmarking = True
            self.step = 1
            self.bench = asyncio.create_task(self.benchmark(d["model"]))
        elif op == "cancelBench":
            await self.cancel_benchmark()
        elif op == "refreshPeer":
            await self.air.refresh()
        elif op == "detect":
            self.update_identity(await asyncio.to_thread(detect))
        elif op == "hardwareSharing":
            self.v.data["shareHardware"] = d.get("enabled") is True
            self.v.save()
        elif op == "state":
            self.net = interfaces() + [{"ip": "127.0.0.1", "name": "仅本机测试"}]
        elif op == "register":
            row = identify(d["path"])
            if self.fetcher and row["id"] not in st.available:
                if self.progress["id"] == row["id"]:
                    raise Problem("同名模型正在下载，请先暂停下载。")
                if len(st.available) >= 79:
                    raise Problem("已为下载中的模型预留最后一个位置。请先移出其他模型。")
            self.register(row)
        elif op == "folder":
            if self.fetcher:
                raise Problem("请先暂停下载，再更改存储位置。已有进度保留在原目录。")
            loc = Path(d["path"]).resolve()
            if not loc.is_dir() or not os.access(loc, os.W_OK):
                raise Problem("请选择可写入的目录。")
            self.v.data["folder"] = str(loc)
            self.v.save()
        elif op == "download":
            if self.fetcher:
                raise Problem("一次只能下载一款模型。")
            model = d.get("model")
            if not isinstance(model, str) or model not in REPOS:
                raise Problem("只能下载应用目录内的已校验模型。")
            if model in st.available:
                raise Problem("同名模型已添加，请直接从本机模型列表使用。")
            if len(st.available) >= 80:
                raise Problem("最多注册 80 个模型，请先移出不再使用的模型。")
            row = REPOS[model]
            if row["size"] > st.engine.cap:
                raise Problem("此模型超出当前设备的权重预算，请选择较小的模型。")
            folder = self.v.data["folder"]
            self.fetch_stop.clear()
            self.progress = dict(
                id=model,
                file="正在准备下载",
                done=row["size"] - remaining(row, folder),
                total=row["size"],
            )
            self.fetcher = asyncio.create_task(self.download(model, folder))
        elif op == "pause":
            if self.fetcher:
                self.fetch_stop.set()
                self.progress = {**self.progress, "file": "正在暂停"}
        elif op in ("remove", "share", "load"):
            item = st.available.get(d.get("model"))
            if not item:
                raise Problem("未找到这款模型，请刷新模型库。")
            if op == "share":
                item["shared"] = d.get("enabled") is True
                if not item["shared"]:
                    st.cancel(model=item["id"])
            elif op == "remove":
                if st.live:
                    raise Problem("待请求结束后再移出模型。")
                if st.engine.loaded == item["id"]:
                    await st.operate(None)
                self.v.data["models"].remove(item)
                st.refresh()
            else:
                await st.operate(item)
            self.v.save()
        elif op == "unload":
            await st.operate(None)
        elif op == "start":
            await st.start(d.get("port", 18731))
        elif op == "stop":
            await st.stop_api()
            if not st.live and not st.lock.locked() and not self.bench:
                await st.operate(None)
        elif op == "publish":
            await st.publish(d["ip"], d.get("port", 18443))
        elif op == "unpublish":
            await st.unpublish()
        elif op == "newKey":
            raw, kid = self.v.newkey(d["label"])
            self.event("issued", secret=raw, label=d["label"], kid=kid)
        elif op == "revoke":
            self.v.revoke(d["kid"])
            st.cancel(kid=d["kid"])
            if not self.v.keys():
                await st.unpublish()
        elif op == "rotate":
            if st.external:
                raise Problem("请先关闭 HTTPS 直连。")
            if self.v.identity.exists():
                self.v.identity.unlink()
            self.v.certificate()
        elif op == "settings":
            self.settings(d)
        elif op == "clear":
            self.v.data["stats"] = []
            self.v.data.pop("benchmark", None)
            self.v.save()
        elif op == "cancel":
            st.cancel(reqid=d["request"])
        elif op == "connect":
            if self.speech:
                raise Problem("请等待当前对话结束。")
            await self.air.connect(d["url"], d["pin"], d["secret"])
        elif op == "disconnect":
            if self.speech and self.remote_speech:
                self.speech.cancel()
            await self.air.disconnect()
        elif op == "bridge":
            await self.air.start_bridge(d.get("port", 18732))
        elif op == "closeBridge":
            await self.air.stop_bridge()
        else:
            raise Problem("未知管理操作。")

    async def command(self, d):
        uid = d.get("id", "")
        op = d.get("op", "")
        try:
            if op == "chat":
                if not isinstance(uid, str) or not uid:
                    raise Problem("对话缺少请求编号。请重试。")
                if self.speech:
                    raise Problem("请等待上一条回答完成。")
                # command() already runs in its own task. Enter chat's cleanup scope
                # before yielding so a stop in the same pipe read cannot strand it.
                self.speech = asyncio.current_task()
                self.remote_speech = d.get("via") == "air"
                await self.chat(d)
                return
            if op == "cancelChat":
                if self.speech:
                    self.speech.cancel()
            else:
                async with self.locks:
                    await self.apply(d)
            self.state()
            self.event("ok", action=op, id=uid)
        except Exception as e:
            self.state()
            message = (
                str(e)
                if isinstance(e, Problem)
                else f"操作未完成（{type(e).__name__}）。请检查本机权限、磁盘空间或配置。"
            )
            extra = {"model": d.get("model")} if op == "download" else {}
            self.event("failure", action=op, id=uid, message=message, **extra)

    async def loop(self):
        reader = asyncio.StreamReader(limit=MAX_BODY + 2048)
        transport, _ = await asyncio.get_running_loop().connect_read_pipe(
            lambda: asyncio.StreamReaderProtocol(reader), sys.stdin.buffer
        )
        self.event("catalog", items=public_catalog(), version=APP_VERSION)
        self.state()
        monitor = asyncio.create_task(self.watch())
        try:
            while True:
                try:
                    line = await reader.readline()
                except ValueError:
                    self.event(
                        "failure",
                        action="chat",
                        message="消息太长。请减少附件或开启新对话。",
                    )
                    continue
                if not line:
                    break
                try:
                    d = json.loads(line)
                except ValueError:
                    continue
                if d.get("op") == "quit":
                    break
                task = asyncio.create_task(self.command(d))
                self.work.add(task)
                task.add_done_callback(self.work.discard)
        finally:
            self.closing = True
            transport.close()
            monitor.cancel()
            self.fetch_stop.set()
            for t in tuple(self.work):
                t.cancel()
            await asyncio.gather(monitor, *self.work, return_exceptions=True)
            await self.air.disconnect()
            await self.cancel_benchmark()
            await self.studio.stop()
            self.studio.executor.shutdown(wait=True)


if __name__ == "__main__":
    home = Path(sys.argv[1]).resolve()
    os.environ["HF_HOME"] = str(home / "Cache")
    # Keep native library messages away from the private protocol.
    output = os.fdopen(os.dup(1), "w", encoding="utf-8", buffering=1)
    os.dup2(2, 1)

    def send(packet):
        output.write(
            json.dumps(packet, ensure_ascii=False, allow_nan=False, separators=(",", ":")) + "\n"
        )

    logging.disable(logging.CRITICAL)
    try:
        asyncio.run(Control(home, send).loop())
    except (KeyboardInterrupt, BrokenPipeError):
        pass
    except Exception as e:
        send(
            dict(
                event="fatal",
                message=f"启动失败（{type(e).__name__}）。请检查应用数据文件夹。",
            )
        )
        raise
