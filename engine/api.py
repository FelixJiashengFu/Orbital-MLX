"""Only inference is reachable by TCP. Control messages arrive over the parent's private pipe."""

import asyncio
import hmac
import json
import logging
import re
import secrets
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from contextlib import suppress

import aiohttp
from aiohttp import web
from inference import MAX_BODY, Aborted, Engine, validate
from machine import summary
from private import (
    Problem,
    hostport,
    interfaces,
    pair_address,
    portnum,
    remote_error,
)


def jsonbytes(value):
    return json.dumps(value, ensure_ascii=False, allow_nan=False, separators=(",", ":")).encode(
        "utf8"
    )


def fail(err):
    return {
        "error": dict(
            message=str(err),
            type="invalid_request_error" if err.status < 500 else "server_error",
            code=err.code,
        )
    }


def error_reply(err):
    return web.json_response(fail(err), status=err.status, headers={"Cache-Control": "no-store"})


def secret(req):
    auth = req.headers.get("Authorization", "")
    if not auth.startswith("Bearer ") or len(auth) > 256:
        raise Problem("请提供 Bearer API Key。", 401, "invalid_api_key")
    return auth[7:].strip()


@web.middleware
async def safe(req, handler):
    # No browser cross-origin requests or web page based control panel.
    try:
        if req.headers.get("Origin"):
            raise Problem("请使用本机应用或原生 API 客户端。", 403, "native_client_only")
        if req.headers.get("Content-Encoding", "identity").lower() != "identity":
            raise Problem("不接受压缩请求。", 415, "bad_encoding")
        if req.method == "POST" and req.content_type != "application/json":
            raise Problem("需要 application/json。", 415, "bad_content_type")
        if req.query_string:
            raise Problem("请勿把密钥或参数放在 URL 中。")
        return await handler(req)
    except web.HTTPRequestEntityTooLarge:
        return error_reply(Problem("请求超过 10 MiB。", 413, "too_large"))
    except web.HTTPException as err:
        return error_reply(Problem("请求方法或路径无效。", err.status, "bad_route"))
    except Problem as e:
        return error_reply(e)
    except (TimeoutError, ConnectionError, aiohttp.ClientError) as ex:
        return error_reply(remote_error(ex))
    except Exception as ex:
        logging.warning("request failed: %s", type(ex).__name__)
        return error_reply(Problem("服务未能完成请求，请检查模型状态。", 500, "internal_error"))


def reject_constants(_):
    raise ValueError()


async def parse_body(request):
    try:
        async with asyncio.timeout(25):
            data = await request.read()
        doc = json.loads(data.decode("utf8"), parse_constant=reject_constants)
        if not isinstance(doc, dict):
            raise ValueError()
        return doc
    except (UnicodeError, ValueError, RecursionError) as err:
        raise Problem("无效的 JSON 请求。") from err


async def listen(fn, host, port, ctx=None):
    app = web.Application(
        client_max_size=MAX_BODY,
        middlewares=[safe],
        handler_args={"auto_decompress": False, "max_headers": 48},
    )
    app.router.add_get("/v1/models", fn, allow_head=False)
    app.router.add_get("/v1/models/{name}", fn, allow_head=False)
    app.router.add_post("/v1/chat/completions", fn)

    async def no_cache(req, res):
        res.headers["Cache-Control"] = "no-store"
        res.headers["X-Content-Type-Options"] = "nosniff"

    app.on_response_prepare.append(no_cache)
    runner = web.AppRunner(
        app,
        access_log=None,
        shutdown_timeout=2,
        handler_cancellation=True,
        keepalive_timeout=12,
    )
    await runner.setup()
    try:
        site = web.TCPSite(runner, host, portnum(port), ssl_context=ctx, backlog=32)
        await site.start()
    except Exception as ex:
        await runner.cleanup()
        raise Problem(f"无法在 {hostport(host, port)} 监听，请检查 IP 或更换空闲端口。") from ex
    return runner


class Studio:
    def __init__(self, vault, notify):
        self.v = vault
        self.notify = notify
        self.engine = Engine()
        self.device = None
        self.executor = ThreadPoolExecutor(max_workers=1, thread_name_prefix="MLX")
        self.lock = asyncio.Lock()
        self.live = {}
        self.running = None
        self.local = None
        self.benchmarking = False
        self.external = None
        self.pin = ""
        self.remote_url = ""
        self.local_url = ""
        self.refresh()

    def refresh(self):
        self.available = {r["id"]: r for r in self.v.data["models"]}

    def select(self, kid):
        return {m: r for m, r in self.available.items() if kid == "local" or r.get("shared", False)}

    async def start(self, port):
        if self.local:
            raise Problem("本机服务已经启动。")
        self.local = await listen(self.local_handler, "127.0.0.1", port)
        self.local_url = f"http://127.0.0.1:{port}/v1"

    async def publish(self, ip, port):
        if self.external:
            raise Problem("直连已经启动。")
        if not self.local:
            raise Problem("请先启动本机服务。")
        if not self.v.keys():
            raise Problem("先为客户端创建一把专用密钥。")
        if not self.select("remote"):
            raise Problem("请先在模型库中允许至少一个模型通过 API 调用。")
        if ip not in [i["ip"] for i in interfaces()] + ["127.0.0.1", "::1"]:
            raise Problem("请选择本机实际网卡地址。")
        pin, ctx = self.v.context_for_server()
        self.external = await listen(self.network_handler, ip, port, ctx)
        self.pin = pin
        self.remote_url = "https://" + hostport(ip, port) + "/v1"

    async def unpublish(self):
        x, self.external = self.external, None
        self.remote_url = ""
        self.pin = ""
        if x:
            for rec in tuple(self.live.values()):
                if rec["external"]:
                    rec["cancel"].set()
            await x.cleanup()

    async def stop_api(self):
        """Stop sharing without interrupting the app's own chat or benchmark."""
        await self.unpublish()
        for rec in tuple(self.live.values()):
            if not rec["native"]:
                rec["cancel"].set()
        old, self.local = self.local, None
        self.local_url = ""
        if old:
            await old.cleanup()

    async def stop(self):
        await self.stop_api()
        self.cancel()
        await self.operate(None, wait=True)

    async def operate(self, row, wait=False):
        if not wait and (self.lock.locked() or self.live):
            raise Problem("模型正在工作，请稍后再切换。", 409, "busy")
        async with self.lock:
            loop = asyncio.get_running_loop()

            def op():
                try:
                    if row is None:
                        self.engine.unload()
                    else:
                        self.engine.load(row)
                except Problem:
                    raise
                except Exception as e:
                    raise Problem(
                        f"无法加载模型（{type(e).__name__}），请检查权重、架构和内存余量。",
                        500,
                        "load_failure",
                    ) from e

            await loop.run_in_executor(self.executor, op)

    def cancel(self, *, kid=None, model=None, reqid=None):
        for id, active in tuple(self.live.items()):
            if kid and active["kid"] != kid:
                continue
            if model and (active["model"] != model or active["kid"] == "local"):
                continue
            if reqid and reqid != id:
                continue
            active["cancel"].set()
            # A queued app request has no worker polling its stop flag yet.
            task = active["chat_task"]
            if task is not None and not task.cancelling():
                task.cancel()

    async def local_handler(self, request):
        return await self.handle(request, True)

    async def network_handler(self, request):
        return await self.handle(request, False)

    async def handle(self, req, local):
        kid = self.v.authorized(secret(req), local)
        models = self.select(kid)
        if req.method == "GET":
            meta = [
                dict(
                    id=name,
                    owned_by="orbital",
                    object="model",
                    created=int(r["added"]),
                    vision=r["vision"],
                    weight_bytes=r["weight"],
                    context_window=min(r["context"], self.v.data["context"]),
                    loaded=self.engine.loaded == name,
                )
                for name, r in models.items()
            ]
            if "name" in req.match_info:
                match = next((d for d in meta if d["id"] == req.match_info["name"]), None)
                if not match:
                    raise Problem("找不到该模型。", 404, "model_not_found")
                return web.json_response(match)
            payload = dict(object="list", data=meta)
            if (
                not local
                and self.v.data.get("shareHardware") is True
                and req.headers.get("X-Orbital-Hardware") == "summary"
                and self.device
            ):
                payload["orbital_device"] = summary(self.device)
            return web.json_response(payload)
        if self.benchmarking:
            raise Problem("主机正在测速，请稍后再试。", 429, "benchmark_running")
        self.v.rate_limit(kid)
        q = validate(await parse_body(req), models, self.v.data["context"])
        return await self._enqueue(q, kid, local, req=req)

    async def native(self, payload, *, on_piece=None, bench=False):
        """Private pipe only. No port, bearer token, JSON round trip or SSE parsing."""
        q = validate(payload, self.available, self.v.data["context"])
        return await self._enqueue(q, "local", True, on_piece=on_piece, bench=bench)

    async def _enqueue(self, q, kid, local, *, req=None, on_piece=None, bench=False):
        # Check again after reading an HTTP request body. A benchmark may have started.
        if self.benchmarking and not bench:
            raise Problem("主机正在测速，请稍后再试。", 429, "benchmark_running")
        if len(self.live) >= 4:
            raise Problem("已达到 1 个运行和 3 个排队请求上限。", 429, "busy")
        ident = "chatcmpl-" + secrets.token_hex(10)
        created = int(time.time())
        tick = time.monotonic()
        rec = dict(
            kid=kid,
            model=q["model"],
            external=not local,
            native=req is None,
            chat_task=asyncio.current_task() if req is None and not bench else None,
            cancel=threading.Event(),
            created=created,
        )
        self.live[ident] = rec
        self.notify()
        stat = dict(
            id=ident,
            created=created,
            model=q["model"],
            source=("测速" if bench else "本机")
            if kid == "local"
            else next((k["label"] for k in self.v.keys() if k["id"] == kid), "API"),
            status="error",
            tokens=0,
            prompt=0,
            first=0,
            tps=0,
            peak=0,
            load=0,
            seconds=0,
            wait=0,
        )
        try:
            async with self.lock:
                stat["wait"] = round(time.monotonic() - tick, 3)
                if rec["cancel"].is_set():
                    raise Problem("排队请求已取消。", 409, "cancelled")
                if req is not None:
                    self.v.authorized(secret(req), local)
                if q["model"] not in self.select(kid):
                    raise Problem("该模型已停止共享。", 404, "model_not_found")
                self.running = ident
                self.notify()
                try:
                    return await self.generate(req, rec, q, ident, created, stat, on_piece)
                finally:
                    self.running = None
        except asyncio.CancelledError:
            rec["cancel"].set()
            raise
        finally:
            self.live.pop(ident, None)
            if stat["status"] == "error" and rec["cancel"].is_set():
                stat["status"] = "cancelled"
            if not stat["seconds"]:
                stat["seconds"] = round(time.monotonic() - tick, 3)
            self.v.data["stats"] = [stat] + self.v.data["stats"][:99]
            with suppress(OSError):
                self.v.save()
            self.notify()

    async def generate(self, req, rec, q, ident, created, stat, on_piece):
        loop = asyncio.get_running_loop()
        channel = asyncio.Queue()
        stop = rec["cancel"]
        pieces = []
        resp = None

        def emit(kind, data):
            if not loop.is_closed():
                loop.call_soon_threadsafe(channel.put_nowait, (kind, data))

        def run():
            try:
                item = self.engine.run(self.available[q["model"]], q, emit, stop)
                emit("done", item)
            except Aborted:
                emit("failed", Problem("生成已取消。", 409, "cancelled"))
            except Problem as err:
                emit("failed", err)
            except Exception as e:
                emit(
                    "failed",
                    Problem(
                        f"MLX 推理未完成（{type(e).__name__}）。请检查内存、模型或消息模板。",
                        500,
                        "model_error",
                    ),
                )

        job = loop.run_in_executor(self.executor, run)
        base = dict(id=ident, model=q["model"], created=created)

        async def send(delta=None, finish=None, usage=None):
            choices = [] if delta is None else [dict(index=0, delta=delta, finish_reason=finish)]
            payload = {**base, "object": "chat.completion.chunk", "choices": choices}
            if q["usage"]:
                payload["usage"] = usage
            await asyncio.wait_for(resp.write(b"data: " + jsonbytes(payload) + b"\n\n"), 20)

        try:
            async with asyncio.timeout(900):
                while True:
                    kind, value = await channel.get()
                    if stop.is_set():
                        raise Problem("请求已取消。", 409, "cancelled")
                    if kind == "failed":
                        raise value
                    if kind == "begin" and req is not None and q["stream"]:
                        resp = web.StreamResponse(
                            headers={
                                "Content-Type": "text/event-stream; charset=utf-8",
                                "X-Accel-Buffering": "no",
                            }
                        )
                        await resp.prepare(req)
                        await send(dict(role="assistant", content=""))
                    elif kind == "piece":
                        if req is None:
                            if on_piece is not None:
                                on_piece(value)
                        elif resp is not None:
                            await send(dict(content=value))
                        else:
                            pieces.append(value)
                    elif kind == "done":
                        stat.update(value)
                        stat["status"] = value["finish"]
                        if req is None:
                            return stat
                        usage = dict(
                            prompt_tokens=value["prompt"],
                            completion_tokens=value["tokens"],
                            total_tokens=value["tokens"] + value["prompt"],
                        )
                        if resp is not None:
                            await send({}, value["finish"])
                            if q["usage"]:
                                await send(usage=usage)
                            await resp.write(b"data: [DONE]\n\n")
                            return resp
                        return web.json_response(
                            {
                                **base,
                                "object": "chat.completion",
                                "usage": usage,
                                "choices": [
                                    dict(
                                        index=0,
                                        message=dict(role="assistant", content="".join(pieces)),
                                        finish_reason=value["finish"],
                                    )
                                ],
                            }
                        )
        except Problem as e:
            if resp is None:
                raise
            await resp.write(b"data: " + jsonbytes(fail(e)) + b"\n\ndata: [DONE]\n\n")
            return resp
        except (asyncio.CancelledError, TimeoutError, ConnectionError):
            stop.set()
            raise
        finally:
            if not job.done() and stat["status"] == "error":
                stop.set()
            # "done" can arrive before the executor returns. Hold the model lock
            # through teardown, then propagate any cancellation to the caller.
            cancellation = None
            while not job.done():
                try:
                    await asyncio.shield(job)
                except asyncio.CancelledError as exc:
                    stop.set()
                    cancellation = exc
            if self.engine.mx:
                self.engine.bytes = self.engine.mx.get_active_memory()
            if cancellation is not None:
                stat["status"] = "cancelled"
                raise cancellation


class Air:
    """The Air app optionally offers a loopback-only endpoint for other native clients."""

    def __init__(self):
        self.url = ""
        self.raw = ""
        self.pin = None
        self.bridge = None
        self.local_url = ""
        self.models = []
        self.device = None
        self.linked = False
        self.active = set()

    async def connect(self, base, pin, raw, refresh=False):
        if (
            not isinstance(raw, str)
            or not raw.startswith("sk-orb-")
            or not raw.isascii()
            or not (12 <= len(raw) <= 128)
            or not raw.isprintable()
        ):
            raise Problem("请粘贴 主机为这台设备签发的密钥。")
        url, fp = pair_address(base, pin)
        try:
            async with aiohttp.ClientSession(
                timeout=aiohttp.ClientTimeout(total=13), trust_env=False
            ) as s:
                async with s.get(
                    url + "/models",
                    headers={"Authorization": "Bearer " + raw, "X-Orbital-Hardware": "summary"},
                    ssl=fp,
                    allow_redirects=False,
                ) as r:
                    if r.status == 401:
                        raise Problem(
                            "主机拒绝了密钥，请检查密钥或撤销记录。",
                            401,
                            "invalid_api_key",
                        )
                    if r.status != 200:
                        raise Problem("未能获取模型列表，请核对地址与端口。")
                    doc = await r.json()
                    models = doc["data"]
                    if (
                        not isinstance(models, list)
                        or len(models) > 256
                        or any(not isinstance(m.get("id"), str) for m in models)
                    ):
                        raise Problem("服务返回的模型列表无效。")
        except Exception as e:
            raise remote_error(e) from e
        if not refresh:
            await self.disconnect()
        self.url = url
        self.pin = fp
        self.raw = raw
        self.models = models
        self.device = summary(doc.get("orbital_device"))
        self.linked = True

    async def refresh(self):
        if not self.linked:
            raise Problem("先连接远程主机。")
        try:
            await self.connect(self.url, self.pin.fingerprint.hex(), self.raw, refresh=True)
        except Exception:
            await self.disconnect()
            raise

    async def start_bridge(self, port):
        if not self.linked:
            raise Problem("请先连接远程主机。")
        if self.bridge:
            raise Problem("客户端本机端口已经开启。")
        self.bridge = await listen(self.relay, "127.0.0.1", port)
        self.local_url = f"http://127.0.0.1:{port}/v1"

    async def stop_bridge(self):
        old, self.bridge = self.bridge, None
        self.local_url = ""
        if old:
            await old.cleanup()

    async def disconnect(self):
        self.linked = False
        self.raw = ""
        self.url = ""
        self.pin = None
        self.models = []
        self.device = None
        for t in tuple(self.active):
            t.cancel()
        await self.stop_bridge()

    async def relay(self, req):
        incoming = secret(req)
        if not self.linked or not incoming.isascii() or not hmac.compare_digest(incoming, self.raw):
            raise Problem("需要有效的主机密钥。", 401, "invalid_api_key")
        path = req.path
        if path not in ("/v1/chat/completions", "/v1/models") and not re.fullmatch(
            r"/v1/models/[a-zA-Z0-9._-]+", path
        ):
            raise Problem("无效路径。", 404, "bad_route")
        task = asyncio.current_task()
        self.active.add(task)
        try:
            opts = dict(
                headers={"Authorization": "Bearer " + self.raw},
                ssl=self.pin,
                allow_redirects=False,
            )
            url = self.url + path[3:]
            if req.method == "POST":
                opts["json"] = await parse_body(req)
            async with aiohttp.ClientSession(
                timeout=aiohttp.ClientTimeout(total=910, connect=12)
            ) as s:
                async with s.request(req.method, url, **opts) as r:
                    if r.status >= 400:
                        return web.Response(
                            body=await r.read(),
                            status=r.status,
                            content_type="application/json",
                        )
                    if r.status != 200:
                        raise Problem("远端没有返回预期结果。", 502, "bad_upstream")
                    if r.content_type not in ("text/event-stream", "application/json"):
                        raise Problem("远端响应格式无效。", 502, "bad_upstream")
                    out = web.StreamResponse(headers={"Content-Type": r.headers["Content-Type"]})
                    await out.prepare(req)
                    async for block in r.content.iter_any():
                        await asyncio.wait_for(out.write(block), 20)
                    return out
        finally:
            self.active.discard(task)
