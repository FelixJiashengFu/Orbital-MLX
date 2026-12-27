"""OpenAI Python SDK exercised offline with a disposable Studio + paired Air. Never reads an API key."""

import base64
import io
import sys
import tempfile
from pathlib import Path

import httpx
from openai import AuthenticationError, NotFoundError, OpenAI
from pair import App
from PIL import Image


def test(tmp, text, vision):
    a = App(tmp / "studio")
    b = App(tmp / "air")
    try:
        for f in (text, vision):
            a.call("register", path=str(f))
        a.call("start", port=24071)
        a.call("share", model=text.name, enabled=True)
        k = a.call("newKey", "issued", label="SDK fixture")
        a.call("publish", ip="127.0.0.1", port=24072)
        b.call(
            "connect",
            url=a.state["networkURL"],
            pin=a.state["fingerprint"],
            secret=k["secret"],
        )
        b.call("bridge", port=24073)
        base = b.state["bridgeURL"]
        assert base == "http://127.0.0.1:24073/v1"
        with OpenAI(
            base_url=base,
            api_key=k["secret"],
            max_retries=0,
            timeout=100,
            http_client=httpx.Client(trust_env=False),
        ) as client:
            assert [m.id for m in client.models.list()] == [text.name]
            assert client.models.retrieve(text.name).id == text.name
            msg = [dict(role="user", content="Give me just the number. What is 2+3?")]
            try:
                client.chat.completions.create(model=vision.name, messages=msg)
                raise AssertionError("unshared model visible")
            except NotFoundError:
                pass
            a.call("share", model=vision.name, enabled=True)
            b.call("refreshPeer")
            assert len(b.state["airModels"]) == 2 and b.state["bridgeURL"] == base
            plain = client.chat.completions.create(
                model=text.name, messages=msg, max_tokens=32, temperature=0
            )
            assert plain.choices[0].message.content
            print("OpenAI SDK standard chat", repr(plain.choices[0].message.content))
            im = io.BytesIO()
            Image.new("RGB", (280, 180), "blue").save(im, format="PNG")
            blocks = [
                dict(type="text", text="What color is this? Reply with one word."),
                dict(
                    type="image_url",
                    image_url=dict(
                        url="data:image/png;base64," + base64.b64encode(im.getvalue()).decode()
                    ),
                ),
            ]
            msgs = [
                dict(role="system", content="Please be concise."),
                dict(role="user", content=blocks),
            ]
            res = client.chat.completions.create(
                model=vision.name,
                messages=msgs,
                temperature=0,
                max_completion_tokens=40,
                stream=True,
                stream_options={"include_usage": True},
            )
            seq = list(res)
            print(
                "OpenAI SDK stream",
                repr("".join(c.choices[0].delta.content or "" for c in seq if c.choices)),
                seq[-1].usage.total_tokens,
            )
            assert seq[-1].usage.completion_tokens > 0
            msgs += [
                dict(role="assistant", content="Blue"),
                dict(role="user", content="Repeat the answer."),
            ]
            again = client.chat.completions.create(
                model=vision.name, messages=msgs, temperature=0, max_tokens=20
            )
            assert again.choices[0].message.content
            print("Multiturn", repr(again.choices[0].message.content))
            alt = a.call("newKey", "issued", label="one more")
            a.call("revoke", kid=k["kid"])
            try:
                client.models.list()
                raise AssertionError("revocation not applied")
            except AuthenticationError:
                pass
            a.call("revoke", kid=alt["kid"])
            b.call("disconnect")
        assert not a.state["networkURL"]
        assert all(
            k["secret"].encode() not in p.read_bytes() for p in tmp.rglob("*") if p.is_file()
        )
        print("PASS SDK, 2 endpoints, SSE, usage, 2 turns, sharing, revoke")
    finally:
        b.shutdown()
        a.shutdown()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as d:
        test(Path(d), Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
