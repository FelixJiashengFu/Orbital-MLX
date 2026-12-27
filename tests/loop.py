"""End-to-end test against isolated real MLX weights. No external listening."""

import asyncio
import base64
import io
import json
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "engine"))
import aiohttp
from api import Air, Studio
from library import identify
from PIL import Image
from private import Problem, Vault


async def verify(root, paths):
    v = Vault(root)
    for p in paths:
        v.data["models"].append(dict(identify(p), added=1, shared=True))
    app = Studio(v, lambda: None)
    air = Air()
    ids = list(app.available)
    raw, kid = v.newkey("Air")
    assert raw.encode() not in v.state.read_bytes()
    await app.start(24563)
    try:
        await app.publish("127.0.0.1", 24564)
        try:
            await air.connect(app.remote_url, "f" * 64, raw)
        except Problem as err:
            assert err.code == "pin_mismatch", err
        else:
            raise AssertionError("mismatched pin accepted")
        await air.connect(app.remote_url, app.pin, raw)
        await air.start_bridge(24565)
        print("TLS / peer fingerprint / model list OK", len(air.models), flush=True)
        async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=100)) as s:
            for base in [app.local_url, air.local_url]:
                async with s.get(base + "/models") as r:
                    assert r.status == 401, (r.status, await r.text())
                async with s.get(base + "/models", headers={"Authorization": "Bearer " + raw}) as r:
                    assert r.status == 200

            async def ask(idx=0, stream=False, image=False):
                msg = "Which is greater, 3 or 9? Only answer with the number."
                if image:
                    img = io.BytesIO()
                    Image.new("RGB", (240, 240), "blue").save(img, format="PNG")
                    msg = [
                        {
                            "type": "image_url",
                            "image_url": {
                                "url": "data:image/png;base64,"
                                + base64.b64encode(img.getvalue()).decode()
                            },
                        },
                        {"type": "text", "text": "What color? Answer one word."},
                    ]
                payload = {
                    "model": ids[idx],
                    "messages": [{"role": "user", "content": msg}],
                    "stream": stream,
                    "temperature": 0,
                    "max_tokens": 40,
                    "stream_options": {"include_usage": True},
                }
                async with s.post(
                    air.local_url + "/chat/completions",
                    json=payload,
                    headers={"Authorization": "Bearer " + raw},
                ) as r:
                    assert r.status == 200, await r.text()
                    if stream:
                        chunks = [
                            line[6:].strip()
                            async for line in r.content
                            if line.startswith(b"data: ")
                        ]
                        assert chunks[-1] == b"[DONE]"
                        assert json.loads(chunks[-2])["usage"]["completion_tokens"] > 0
                        result = "".join(
                            json.loads(line)["choices"][0]["delta"].get("content", "")
                            for line in chunks[:-2]
                        )
                    else:
                        d = await r.json()
                        result = d["choices"][0]["message"]["content"]
                print(ids[idx], repr(result), flush=True)
                assert result.strip()

            await ask(0, True)
            await ask(1, False, True)
            await asyncio.gather(ask(2, True), ask(2, False))
            assert len(v.data["stats"]) == 4
            assert "Which is greater" not in v.state.read_text()
            v.revoke(kid)
            async with s.get(
                air.local_url + "/models", headers={"Authorization": "Bearer " + raw}
            ) as r:
                assert r.status == 401
            print(
                "metadata",
                json.dumps(
                    [
                        {
                            k: j[k]
                            for k in (
                                "model",
                                "tokens",
                                "first",
                                "wait",
                                "seconds",
                                "status",
                                "tps",
                            )
                        }
                        for j in v.data["stats"]
                    ]
                ),
                flush=True,
            )
    finally:
        await air.disconnect()
        await app.stop()
        app.executor.shutdown(wait=True)
    print(
        "PASS: MLX text, inline image, HTTPS, SSE, Air loopback bridge, queue, key revocation, shutdown"
    )


if __name__ == "__main__":
    if len(sys.argv) != 4:
        raise SystemExit("Usage: python tests/loop.py TEXT_MODEL VISION_MODEL LARGER_TEXT_MODEL")
    with tempfile.TemporaryDirectory() as d:
        asyncio.run(verify(Path(d), sys.argv[1:]))
