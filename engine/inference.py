"""One MLX worker per service. No tools, no fetching, no remote model IDs."""

import base64
import binascii
import contextlib
import gc
import io
import math
import re
import time

import psutil
from library import Problem, identify
from machine import GIB, memory_budget

MAX_BODY = 10 * 1024 * 1024
MAX_IMAGES = 2
MAX_PROMPT = 240000


def validate(chat, available, ctx):
    if not isinstance(chat, dict):
        raise Problem("请求必须是 JSON 对象。")
    model = chat.get("model")
    if not isinstance(model, str) or model not in available:
        raise Problem("模型未发布或未在此设备安装。", 404, "model_not_found")
    for k in (
        "tools",
        "functions",
        "tool_choice",
        "logprobs",
        "response_format",
        "audio",
        "modalities",
    ):
        if chat.get(k):
            raise Problem(f"当前接口不支持 {k}。", 422, "unsupported_option")
    msgs = chat.get("messages")
    if not isinstance(msgs, list) or not 1 <= len(msgs) <= 100:
        raise Problem("messages 需含 1 至 100 条消息。")
    clean = []
    images = []
    char_count = 0
    for msg in msgs:
        if not isinstance(msg, dict) or msg.get("role") not in (
            "system",
            "developer",
            "assistant",
            "user",
        ):
            raise Problem("仅接受 system、developer、user 和 assistant。")
        role = "system" if msg["role"] == "developer" else msg["role"]
        content = msg.get("content")
        if isinstance(content, str):
            content = [dict(type="text", text=content)]
        if not isinstance(content, list) or not (1 <= len(content) <= 20):
            raise Problem("消息内容必须是文字或图文数组。")
        texts = []
        blocks = []
        for block in content:
            if not isinstance(block, dict):
                raise Problem("消息格式有误。")
            if block.get("type") == "text" and isinstance(block.get("text"), str):
                s = block["text"]
                if any(
                    t in s
                    for t in (
                        "<|image_pad|>",
                        "<|video_pad|>",
                        "<|vision_start|>",
                        "<|vision_end|>",
                    )
                ):
                    raise Problem("文本内不允许嵌入视觉控制标记。")
                char_count += len(s)
                texts.append(s)
                blocks.append(dict(type="text", text=s))
            elif block.get("type") == "image_url" and role == "user":
                if not available[model]["vision"]:
                    raise Problem(
                        "当前模型只支持文本，请选择带图文标记的模型。",
                        422,
                        "vision_required",
                    )
                u = block.get("image_url")
                url = u.get("url") if isinstance(u, dict) else None
                if not isinstance(url, str) or not re.match(
                    "^data:image/(png|jpeg|webp);base64,", url
                ):
                    raise Problem(
                        "图像只接受 PNG、JPEG、WebP 的内嵌数据，拒绝外部 URL 和文件路径。"
                    )
                if len(images) >= MAX_IMAGES:
                    raise Problem("单次会话最多两张图。")
                images.append(url.split(",", 1)[1])
                blocks.append(dict(type="image"))
            else:
                raise Problem("只支持文本和内嵌图像。")
        if not any(t.strip() for t in texts) and not any(b["type"] == "image" for b in blocks):
            raise Problem("不能发送空白消息。")
        clean.append(
            dict(
                role=role,
                content=blocks if any(b["type"] == "image" for b in blocks) else "\n".join(texts),
            )
        )
    if char_count > MAX_PROMPT:
        raise Problem("文本太长，请分段发送。", 413, "context_length_exceeded")
    stream = chat.get("stream", False)
    limit = chat.get("max_completion_tokens", chat.get("max_tokens", min(1024, ctx // 2)))
    if limit is None:
        limit = min(1024, ctx // 2)
    if type(limit) is not int or not 1 <= limit <= min(8192, ctx - 1):
        raise Problem("输出上限需为正整数，小于窗口且不大于 8192。")
    temp = chat.get("temperature", 0.3)
    if type(temp) not in (float, int) or not 0 <= temp <= 2 or not math.isfinite(temp):
        raise Problem("temperature 必须在 0 至 2 之间。")
    if type(stream) is not bool or chat.get("n", 1) != 1:
        raise Problem("仅支持布尔型 stream 与 n=1。")
    options = chat.get("stream_options") or {}
    if not isinstance(options, dict):
        raise Problem("stream_options 必须是 JSON 对象。")
    top = chat.get("top_p", 1)
    if type(top) not in (float, int) or not 0 < top <= 1:
        raise Problem("top_p 必须大于 0 且不大于 1。")
    if chat.get("stop"):
        raise Problem("当前版本不接受自定义 stop，请用 max_tokens 控制输出。")
    return dict(
        model=model,
        messages=clean,
        images=images,
        max_tokens=limit,
        stream=stream,
        temp=float(temp),
        top_p=float(top),
        usage=bool(options.get("include_usage")),
        context=ctx,
    )


def decode_image(encoded):
    from PIL import Image, ImageOps

    try:
        raw = base64.b64decode(encoded, validate=True)
        with Image.open(io.BytesIO(raw), formats=("JPEG", "PNG", "WEBP")) as source:
            if source.width * source.height > 16_000_000 or min(source.size) < 8:
                raise Problem("请将图片调整到 16 MP 以内。")
            source.thumbnail((1400, 1400))
            return ImageOps.exif_transpose(source).convert("RGB")
    except (Image.DecompressionBombError, OSError, ValueError, binascii.Error) as e:
        raise Problem("图片无法解码，请重新导出 PNG 或 JPEG。") from e


class Aborted(Exception):
    pass


class Engine:
    def __init__(self):
        self.loaded = None
        self.pair = None
        self.bytes = 0
        self.stage = "idle"
        self.last = time.monotonic()
        self.ram = psutil.virtual_memory().total
        self.cap = memory_budget(self.ram)
        self.mx = None

    def unload(self):
        self.loaded = None
        self.pair = None
        self.stage = "idle"
        self.bytes = 0
        if self.mx:
            gc.collect()
            self.mx.synchronize()
            self.mx.clear_cache()

    def load(self, row):
        if self.pair and self.loaded == row["id"]:
            self.last = time.monotonic()
            return
        live = identify(row["path"])
        if (
            live["id"] != row["id"]
            or live["vision"] != row["vision"]
            or live["weight"] != row["weight"]
        ):
            raise Problem("模型文件已变动，请移出列表并重新添加。", 409, "model_changed")
        if live["weight"] > self.cap:
            raise Problem(
                f"权重超出这台 Mac 的 {self.cap / 1e9:.1f} GB 预算。请选更小量化模型。",
                413,
                "model_too_large",
            )
        self.unload()
        self.stage = "loading"
        try:
            import mlx.core as mx

            self.mx = mx
            mx.set_cache_limit(min(2 * GIB, self.ram // 16))
            mx.set_memory_limit(min(self.ram - 2 * GIB, int(self.ram * 0.85)))
            if live["vision"]:
                import mlx_vlm

                pair = mlx_vlm.load(live["path"], trust_remote_code=False)
            else:
                import mlx_lm

                pair = mlx_lm.load(
                    live["path"],
                    tokenizer_config={
                        "trust_remote_code": False,
                        "local_files_only": True,
                    },
                    trust_remote_code=False,
                )
            self.pair = pair
            self.loaded = live["id"]
            self.bytes = mx.get_active_memory()
            self.stage = "ready"
            self.last = time.monotonic()
        except Exception:
            self.unload()
            raise

    def run(self, row, q, emit, cancelled):
        tick = time.monotonic()
        try:
            if cancelled.is_set():
                raise Aborted()
            self.load(row)
            load = time.monotonic() - tick
            if cancelled.is_set():
                raise Aborted()
            self.stage = "prefill"
            mx = self.mx
            mx.reset_peak_memory()
            model, tok = self.pair
            if row["vision"]:
                import mlx_vlm as v

                photos = [decode_image(s) for s in q["images"]]
                prompt = v.apply_chat_template(
                    tok,
                    model.config,
                    q["messages"],
                    num_images=len(photos),
                    enable_thinking=False,
                )
                args = dict(
                    v.prepare_inputs(
                        tok,
                        images=photos or None,
                        prompts=prompt,
                        image_token_index=getattr(model.config, "image_token_index", None),
                        add_special_tokens=False,
                    )
                )
                if "attention_mask" in args:
                    args["mask"] = args.pop("attention_mask")
                count = int(args["input_ids"].shape[-1])
                generator = v.stream_generate(
                    model,
                    tok,
                    prompt,
                    max_tokens=q["max_tokens"],
                    temperature=q["temp"],
                    top_p=q["top_p"],
                    **args,
                )
            else:
                import mlx_lm
                from mlx_lm.sample_utils import make_sampler

                ids = tok.apply_chat_template(
                    q["messages"],
                    tokenize=True,
                    add_generation_prompt=True,
                    enable_thinking=False,
                )
                if hasattr(ids, "keys"):
                    ids = ids["input_ids"]
                count = len(ids)

                def checkpoint(*_):
                    if cancelled.is_set():
                        raise Aborted()

                generator = mlx_lm.stream_generate(
                    model,
                    tok,
                    ids,
                    max_tokens=q["max_tokens"],
                    prompt_progress_callback=checkpoint,
                    sampler=make_sampler(temp=q["temp"], top_p=q["top_p"]),
                )
            context = min(q["context"], row["context"])
            if count + q["max_tokens"] > context:
                raise Problem(
                    f"已输入 {count}，预留输出 {q['max_tokens']}，超过 {context} token 窗口。请缩短历史、附件或输出上限。",
                    400,
                    "context_length_exceeded",
                )
            emitted = False
            first = None
            start = None
            last = None
            with contextlib.closing(generator):
                for frame in generator:
                    if cancelled.is_set():
                        raise Aborted()
                    now = time.monotonic()
                    if not emitted:
                        self.stage = "decoding"
                        start = now
                        emit("begin", {})
                        emitted = True
                    if frame.text:
                        if first is None and frame.text.strip():
                            first = now - tick
                        emit("piece", frame.text)
                    last = frame
                    self.bytes = mx.get_active_memory()
            if last is None:
                raise Problem("没有生成结果。", 500, "empty_output")
            end = time.monotonic()
            n = int(last.generation_tokens)
            result = dict(
                prompt=int(count),
                tokens=n,
                first=round(first or 0, 4),
                load=round(load, 4),
                tps=round((n - 1) / (end - start), 2) if n > 1 and end > start else 0,
                peak=mx.get_peak_memory(),
                seconds=round(end - tick, 3),
                finish=last.finish_reason
                if last.finish_reason in ("stop", "length")
                else ("length" if n >= q["max_tokens"] else "stop"),
            )
            return result
        finally:
            self.last = time.monotonic()
            self.stage = "ready" if self.pair else "idle"
            if self.mx:
                self.bytes = self.mx.get_active_memory()
