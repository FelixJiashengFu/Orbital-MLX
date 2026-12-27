"""Exercise two separate copies (one Studio, one Air) via their native host protocol."""

import json
import os
import queue
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

root = Path(__file__).resolve().parents[1]


class App:
    def __init__(self, home):
        self.home = home
        self.q = queue.Queue()
        self.p = subprocess.Popen(
            [
                os.environ.get("ORB_PYTHON", sys.executable),
                "-I",
                "-B",
                "-u",
                str(os.getenv("ORB_ENGINE", root / "engine" / "main.py")),
                str(home),
            ],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
        )

        def feed():
            for line in self.p.stdout:
                self.q.put(json.loads(line))

        threading.Thread(target=feed, daemon=True).start()
        self.until("state")

    def until(self, t, expect=None):
        while True:
            f = self.q.get(timeout=70)
            if f["event"] == "state":
                self.state = f
            if f["event"] == t and (expect is None or f.get("id") == expect):
                return f
            if f["event"] in ("fatal", "failure"):
                raise AssertionError((f["event"], f.get("action"), f.get("message")))

    def call(self, op, wait="ok", **kw):
        uid = str(time.monotonic_ns())
        self.p.stdin.write(json.dumps(dict(op=op, id=uid, **kw)) + "\n")
        self.p.stdin.flush()
        if wait:
            return self.until(wait, uid if wait == "ok" else None)

    def shutdown(self):
        self.call("quit", None)
        self.p.wait(timeout=10)
        assert self.p.returncode == 0
        self.p.stdin.close()
        self.p.stdout.close()


def check(path, model):
    host = App(path / "s")
    client = App(path / "c")
    try:
        host.call("register", path=str(model))
        host.call("start", port=24021)
        host.call("share", model=model.name, enabled=True)
        k = host.call("newKey", "issued", label="Test bench")
        host.call("publish", ip="127.0.0.1", port=24022)
        assert host.state["fingerprint"]
        client.call(
            "connect",
            url=host.state["networkURL"],
            pin=host.state["fingerprint"],
            secret=k["secret"],
        )
        assert client.state["airModels"][0]["id"] == model.name
        assert client.state["peerDevice"] is None
        host.call("hardwareSharing", enabled=True)
        client.call("refreshPeer")
        meta = client.state["peerDevice"]
        assert meta["name"] == host.state["metrics"]["device"]["name"]
        assert set(meta) == {"name", "chip", "ram", "cpu", "gpu"}
        host.call("hardwareSharing", enabled=False)
        client.call("refreshPeer")
        assert client.state["peerDevice"] is None
        client.call("bridge", port=24023)
        client.call(
            "chat",
            None,
            via="air",
            model=model.name,
            messages=[dict(role="user", content="中文简短回答，1升等于多少毫升？")],
            temperature=0,
            maxTokens=100,
        )
        text = ""
        while True:
            packet = client.q.get(timeout=60)
            if packet["event"] == "token":
                text += packet["text"]
            if packet["event"] == "complete":
                print("answer", text, packet)
                assert len(text) > 1 and packet["tokens"] > 0
                break
            assert packet["event"] != "failure", packet
        host.call("revoke", kid=k["kid"])
        assert not host.state["networkURL"]
        client.call("disconnect")
        host.call("stop")
        assert not host.state["metrics"]["loaded"]
        assert not client.state["connected"]
        assert k["secret"] not in (path / "s" / "settings.json").read_text()
        assert len(host.state["stats"]) == 1
    finally:
        client.shutdown()
        host.shutdown()
    print("PASS: 2 app processes, pairing, client chat, disconnect and close ports")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        check(Path(tmp), Path(sys.argv[1]).resolve())
