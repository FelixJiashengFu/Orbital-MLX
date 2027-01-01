"""Contract and lifecycle tests use isolated state, no real accounts or public listeners."""

import asyncio
import plistlib
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "engine"))
import aiohttp
from api import Air, Studio
from inference import Aborted, validate
from library import APP_VERSION, REPOS, identify
from private import Problem, Vault, pair_address


class Contracts(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.vault = Vault(self.root)
        self.req = {"model": "Test", "messages": [dict(role="user", content="hello")]}
        self.known = {"Test": dict(vision=False)}

    def test_bundle_and_engine_versions_match(self):
        plist = Path(__file__).resolve().parents[1] / "mac/Info.plist"
        metadata = plistlib.loads(plist.read_bytes())
        self.assertEqual(metadata["CFBundleShortVersionString"], APP_VERSION)

    def test_local_key_storage(self):
        raw, key = self.vault.newkey("A")
        self.assertTrue(raw.startswith("sk-orb-"))
        self.assertNotIn(raw, self.vault.state.read_text())
        self.assertEqual(self.vault.state.stat().st_mode & 0o777, 0o600)
        self.assertEqual(Vault(self.root).authorized(raw), key)
        self.vault.revoke(key)
        self.assertRaises(Problem, Vault(self.root).authorized, raw)
        self.assertRaises(Problem, self.vault.authorized, self.vault.local)
        self.assertEqual(self.vault.authorized(self.vault.local, True), "local")

    def test_identity_reused(self):
        cert = self.vault.certificate()
        self.assertEqual(len(cert), 64)
        self.assertEqual(Vault(self.root).certificate(), cert)
        self.assertEqual(self.vault.identity.stat().st_mode & 0o777, 0o600)

    def test_peer_syntax(self):
        url, fp = pair_address("https://[::1]:12345/", "ab" * 32)
        self.assertEqual(url, "https://[::1]:12345/v1")
        for bad in [
            "http://127.0.0.1",
            "https://example.invalid/admin",
            "https://example.invalid/?a=b",
            "https://test@example.invalid",
            "",
        ]:
            self.assertRaises(Problem, pair_address, bad, "ab" * 32)
        self.assertRaises(Problem, pair_address, url, "short")

    def test_rate_is_per_device(self):
        self.vault.data["rpm"] = 1
        self.vault.rate_limit("a")
        self.assertRaises(Problem, self.vault.rate_limit, "a")
        self.vault.rate_limit("b")

    def test_request_shapes(self):
        self.assertEqual(validate(self.req, self.known, 8192)["max_tokens"], 1024)
        for patch in [
            {"n": 3},
            {"temperature": float("nan")},
            {"model": "some-other-model"},
            {"messages": []},
            {"max_tokens": 8193},
            {"stream": 1},
            {"max_tokens": 0},
            {"temperature": 3},
            {"messages": [{"role": "assistant", "content": ""}]},
            {"tools": [{}]},
        ]:
            self.assertRaises(Problem, validate, {**self.req, **patch}, self.known, 8192)

    def test_embedded_only(self):
        for url in ["https://example.invalid/image.png", "file:///not-a-model.png"]:
            msgs = [
                {
                    "role": "user",
                    "content": [dict(type="image_url", image_url={"url": url})],
                }
            ]
            self.assertRaises(
                Problem,
                validate,
                {**self.req, "messages": msgs},
                {"Test": dict(vision=True)},
                4096,
            )

    def test_manifest(self):
        self.assertGreaterEqual(len(REPOS), 7)
        for row in REPOS.values():
            self.assertTrue(len(row["revision"]) == 40)
            self.assertEqual(sum(f["size"] for f in row["files"]), row["size"])
            self.assertTrue(
                all(f["sha256"] for f in row["files"] if f["name"].endswith(".safetensors"))
            )
            self.assertFalse(any(x["name"].endswith(".py") for x in row["files"]))

    def test_missing_shard(self):
        p = self.root / "Test"
        p.mkdir()
        (p / "config.json").write_text('{"model_type":"qwen3"}')
        (p / "tokenizer_config.json").write_text("{}")
        (p / "model.safetensors").write_text("fixture")
        (p / "model.safetensors.index.json").write_text('{"weight_map":{"a":"absent.safetensors"}}')
        self.assertRaises(Problem, identify, p)


class Dummy:
    mx = None
    loaded = None

    def __init__(self):
        self.jobs = 0
        self.last = time.monotonic()

    def run(self, item, q, emit, stop):
        self.jobs += 1
        if q["messages"][0]["content"] == "delay":
            if stop.wait(1.1):
                raise Aborted()
        emit("begin", {})
        emit("piece", "OK")
        return dict(finish="stop", prompt=3, tokens=1, seconds=0.02)

    def unload(self):
        self.loaded = None


class Lifecycle(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.v = Vault(Path(self.tmp.name))
        self.raw, self.kid = self.v.newkey("Test")
        self.v.data["models"] = [
            dict(id="demo", weight=10, added=1, vision=False, context=4096, shared=True)
        ]
        self.st = Studio(self.v, lambda: None)
        self.st.engine = Dummy()
        self.session = aiohttp.ClientSession(
            headers={"Authorization": "Bearer " + self.raw}, trust_env=False
        )
        await self.st.start(24617)
        self.url = self.st.local_url

    async def asyncTearDown(self):
        await self.session.close()
        await self.st.stop()
        self.st.executor.shutdown(wait=True)
        self.tmp.cleanup()

    async def ask(self, word):
        async with self.session.post(
            self.url + "/chat/completions",
            json={"model": "demo", "messages": [{"role": "user", "content": word}]},
        ) as r:
            await r.read()
            return r.status

    async def test_queue_limit(self):
        pending = [asyncio.create_task(self.ask("delay")) for i in range(4)]
        for i in range(50):
            if len(self.st.live) == 4:
                break
            await asyncio.sleep(0.01)
        self.assertEqual(await self.ask("extra"), 429)
        self.st.cancel(kid=self.kid)
        self.assertEqual(await asyncio.gather(*pending), [409] * 4)
        self.assertEqual(await self.ask("normal"), 200)
        self.assertEqual(len(self.st.live), 0)

    async def test_device_list(self):
        async with self.session.get(self.url + "/models") as r:
            self.assertEqual(len((await r.json())["data"]), 1)
        self.st.available["demo"]["shared"] = False
        async with self.session.get(self.url + "/models") as r:
            self.assertEqual(len((await r.json())["data"]), 0)
        self.assertEqual(await self.ask("not published"), 404)

    async def test_revocation(self):
        job = asyncio.create_task(self.ask("delay"))
        await asyncio.sleep(0.08)
        self.v.revoke(self.kid)
        self.st.cancel(kid=self.kid)
        self.assertIn(await job, [409, 401])
        self.assertEqual(await self.ask("new"), 401)

    async def test_disabled_management(self):
        async with self.session.get(
            self.url + "/models", headers={"Origin": "https://example.invalid"}
        ) as r:
            self.assertEqual(r.status, 403)
        async with self.session.get(self.url + "/admin") as r:
            self.assertEqual(r.status, 404)

    async def test_port_release(self):
        await self.st.stop()
        await self.st.start(24617)
        self.assertEqual(await self.ask("ok"), 200)

    async def test_hardware_summary_requires_opt_in(self):
        self.st.device = dict(
            name="MacBook Air",
            chip="Apple M2",
            ram=16 << 30,
            gpu=8,
            cpu=8,
            code="hidden",
            systemTotal=1234,
        )
        await self.st.publish("127.0.0.1", 24618)
        peer = Air()
        try:
            await peer.connect(self.st.remote_url, self.st.pin, self.raw)
            self.assertIsNone(peer.device)
            self.v.data["shareHardware"] = True
            await peer.refresh()
            self.assertEqual(peer.device["name"], "MacBook Air")
            self.assertEqual(set(peer.device), {"name", "chip", "ram", "cpu", "gpu"})
            async with self.session.get(self.st.remote_url + "/models", ssl=peer.pin) as resp:
                self.assertNotIn("orbital_device", await resp.json())
            self.v.data["shareHardware"] = False
            await peer.refresh()
            self.assertIsNone(peer.device)
        finally:
            await peer.disconnect()

    async def test_pair_lifecycle(self):
        await self.st.publish("127.0.0.1", 24618)
        a = Air()
        with self.assertRaises(Problem) as ctx:
            await a.connect(self.st.remote_url, "00" * 32, self.raw)
        self.assertEqual(ctx.exception.code, "pin_mismatch")
        self.assertEqual(self.v.last_used, {})
        await a.connect(self.st.remote_url, self.st.pin, self.raw)
        await a.start_bridge(24619)
        await a.refresh()
        self.assertTrue(a.linked)
        self.assertTrue(a.local_url)
        self.v.revoke(self.kid)
        with self.assertRaises(Problem):
            await a.refresh()
        self.assertFalse(a.linked)
        self.assertFalse(a.local_url)

    async def test_rate(self):
        self.v.data["rpm"] = 1
        self.assertEqual(await self.ask("a"), 200)
        self.assertEqual(await self.ask("b"), 429)


if __name__ == "__main__":
    unittest.main()
