"""Download lifecycle fixtures. No network, model runtime or real weights."""

import hashlib
import io
import os
import sys
import tempfile
import threading
import unittest
import urllib.error
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "engine"))
import library
from library import Problem, fetch, remaining

NAME = "Test-MLX"
WEIGHT = "model.safetensors"
DATA = {
    WEIGHT: b"abc" * 100000,
    "config.json": b'{"model_type":"qwen3"}',
    "tokenizer_config.json": b"{}",
}


def entry(name, data):
    blob = hashlib.sha1(f"blob {len(data)}\0".encode() + data, usedforsecurity=False)
    return dict(
        name=name,
        size=len(data),
        blob=blob.hexdigest(),
        sha256=hashlib.sha256(data).hexdigest() if name == WEIGHT else None,
    )


ROW = dict(
    id=NAME,
    revision="a" * 40,
    size=sum(map(len, DATA.values())),
    files=[entry(name, data) for name, data in DATA.items()],
)


def response(body, content_range=None):
    stream = io.BytesIO(body)
    stream.status = 206 if content_range else 200
    stream.url = "https://example.invalid/artifact"
    stream.getheader = lambda key, default: content_range if key == "Content-Range" else default
    return stream


class Fixture:
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.cache = self.root / (".orbital-" + ROW["revision"] + ".part")
        self.cache.mkdir()
        for name, data in DATA.items():
            if name != WEIGHT:
                (self.cache / name).write_bytes(data)
        self.file = self.cache / WEIGHT
        self.dest = self.root / NAME
        self.enterContext(patch.dict(library.REPOS, {NAME: ROW}))
        self.enterContext(patch.object(library, "CAT", [ROW]))
        self.request = self.enterContext(
            patch("library.urllib.request.build_opener")
        ).return_value.open
        self.request.side_effect = AssertionError("unexpected download")
        self.stop = threading.Event()
        self.stop.wait = Mock(return_value=False)
        self.events = []

    def download(self):
        return fetch(NAME, self.root, self.stop, lambda *e: self.events.append(e), reserve=0)


class Download(Fixture, unittest.TestCase):
    def test_interrupted_response_resumes_at_last_byte(self):
        data = DATA[WEIGHT]
        self.request.side_effect = [
            response(data[:11]),
            response(data[11:], f"bytes 11-{len(data) - 1}/{len(data)}"),
        ]
        model = self.download()
        self.assertEqual(model["path"], str(self.dest))
        self.assertEqual((self.dest / WEIGHT).read_bytes(), data)
        self.assertFalse(self.cache.exists())
        first, second = (call.args[0] for call in self.request.call_args_list)
        self.assertIn(f"/resolve/{ROW['revision']}/", first.full_url)
        self.assertIsNone(first.get_header("Range"))
        self.assertEqual(second.get_header("Range"), "bytes=11-")
        self.assertTrue(any("重试" in text for _, _, text in self.events))
        self.assertEqual(self.events[-1][:2], (ROW["size"], ROW["size"]))

    def test_range_ignored_restarts_only_current_file(self):
        self.file.write_bytes(b"abc")
        before = ROW["size"] - remaining(ROW, self.root)
        self.request.side_effect = [response(b"a"), response(DATA[WEIGHT])]
        self.download()
        self.assertEqual(self.events[0][0], before)
        self.assertEqual((self.dest / WEIGHT).read_bytes(), DATA[WEIGHT])
        self.assertEqual(self.request.call_count, 2)
        self.assertEqual(self.request.call_args.args[0].get_header("Range"), "bytes=3-")

    def test_pause_during_transfer_resumes_without_losing_written_chunks(self):
        data = DATA[WEIGHT]
        self.request.side_effect = [response(data)]

        def pause(done, total, phase):
            if phase == WEIGHT and done > total - len(data):
                self.stop.set()

        with self.assertRaisesRegex(Problem, "暂停"):
            fetch(NAME, self.root, self.stop, pause, reserve=0)
        have = self.file.stat().st_size
        self.assertGreater(have, 0)
        self.assertLess(have, len(data))
        self.assertEqual(remaining(ROW, self.root), len(data) - have)
        self.stop.clear()
        self.request.side_effect = [
            response(data[have:], f"bytes {have}-{len(data) - 1}/{len(data)}")
        ]
        self.download()
        self.assertEqual(self.request.call_args.args[0].get_header("Range"), f"bytes={have}-")
        self.assertEqual((self.dest / WEIGHT).read_bytes(), data)

    def test_inconsistent_range_preserves_prefix(self):
        self.file.write_bytes(b"abc")
        self.request.side_effect = [response(b"def", "bytes 3-5/6")]
        with self.assertRaisesRegex(Problem, "断点"):
            self.download()
        self.assertEqual(self.file.read_bytes(), b"abc")
        self.assertFalse(self.dest.exists())

    def test_bad_digest_only_invalidates_damaged_shard(self):
        self.request.side_effect = [response(b"?" * len(DATA[WEIGHT]))]
        with self.assertRaisesRegex(Problem, "完整性"):
            self.download()
        self.assertFalse(self.dest.exists())
        self.assertEqual(remaining(ROW, self.root), len(DATA[WEIGHT]))

    def test_full_cache_is_always_rechecked(self):
        self.file.write_bytes(b"?" * len(DATA[WEIGHT]))
        self.request.side_effect = [response(DATA[WEIGHT])]
        self.download()
        self.request.assert_called_once()
        self.assertEqual((self.dest / WEIGHT).read_bytes(), DATA[WEIGHT])

    def test_pause_during_verification_can_finish_offline(self):
        self.file.write_bytes(DATA[WEIGHT])

        def pause(done, total, phase):
            if phase == "校验 " + WEIGHT:
                self.stop.set()

        with self.assertRaises(Problem) as caught:
            fetch(NAME, self.root, self.stop, pause, reserve=0)
        self.assertEqual(caught.exception.code, "download_paused")
        self.assertFalse(self.dest.exists())
        self.stop.clear()
        self.download()
        self.request.assert_not_called()
        self.assertTrue(self.dest.is_dir())

    def test_backoff_is_interruptible_and_limited(self):
        self.request.side_effect = TimeoutError()
        self.stop.wait.side_effect = lambda _: self.stop.set()
        with self.assertRaisesRegex(Problem, "暂停"):
            self.download()
        self.request.assert_called_once()
        self.stop.clear()
        self.stop.wait.side_effect = None
        self.request.reset_mock()
        with self.assertRaisesRegex(Problem, "续传"):
            self.download()
        self.assertEqual(self.request.call_count, 4)

    def test_permanent_http_error_does_not_retry(self):
        self.request.side_effect = urllib.error.HTTPError(
            "https://example.invalid", 404, "", {}, None
        )
        with self.assertRaisesRegex(Problem, "HTTP 404"):
            self.download()
        self.request.assert_called_once()

    def test_space_guard_and_existing_target(self):
        self.file.write_bytes(b"abc")
        space = SimpleNamespace(free=remaining(ROW, self.root))
        with patch("library.shutil.disk_usage", return_value=space):
            with self.assertRaisesRegex(Problem, "空间不足"):
                fetch(NAME, self.root, self.stop, Mock(), reserve=1)
        self.dest.mkdir()
        with self.assertRaisesRegex(Problem, "目标目录已存在"):
            self.download()
        self.request.assert_not_called()
        self.assertEqual(self.file.read_bytes(), b"abc")

    def test_unlisted_weights_are_not_installed(self):
        extra = self.cache / "extra.safetensors"
        extra.write_bytes(b"unlisted")
        with self.assertRaisesRegex(Problem, "清单"):
            self.download()
        self.assertEqual(extra.read_bytes(), b"unlisted")
        self.request.assert_not_called()


class DownloadEvents(Fixture, unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        super().setUp()
        # Import the IPC entry point without changing other tests' process defaults.
        with patch.dict(os.environ), patch("os.umask"):
            import main

        device = dict(chip="Test", ram=8 << 30, metalLimit=None)
        with patch("main.detect", return_value=device), patch("main.interfaces", return_value=[]):
            self.control = main.Control(self.root / "state", self.events.append)
        self.addCleanup(self.control.studio.executor.shutdown)
        self.control.metrics = lambda: {}
        self.control.v.data["folder"] = str(self.root)
        self.enterContext(
            patch(
                "library.shutil.disk_usage",
                return_value=SimpleNamespace(
                    total=100 << 30,
                    free=50 << 30,
                ),
            )
        )
        self.command = dict(id="dl", op="download", model=NAME)

    async def test_pause_resume_and_register_privately(self):
        self.file.write_bytes(b"abc")
        c = self.control
        await c.command(self.command)
        self.assertEqual([e["event"] for e in self.events], ["state", "ok"])
        self.assertEqual(
            self.events[0]["progress"]["done"], ROW["size"] - remaining(ROW, self.root)
        )
        await c.command(dict(op="folder", path=str(self.root.parent)))
        self.assertEqual(self.events[-1]["event"], "failure")
        await c.command(dict(op="pause"))
        self.assertEqual(self.events[-2]["progress"]["file"], "正在暂停")
        await c.fetcher
        state, paused = self.events[-2:]
        self.assertIsNone(state["progress"])
        self.assertEqual(state["remaining"][NAME], len(DATA[WEIGHT]) - 3)
        self.assertEqual(paused, dict(event="paused", model=NAME))
        self.request.side_effect = [response(DATA[WEIGHT][3:], "bytes 3-299999/300000")]
        await c.command(self.command)
        await c.fetcher
        state, success = self.events[-2:]
        self.assertIsNone(state["progress"])
        self.assertFalse(state["models"][0]["shared"])
        self.assertEqual(success, dict(event="downloaded", model=NAME))

    async def test_failure_order_and_budget(self):
        c = self.control
        self.request.side_effect = [response(b"?" * len(DATA[WEIGHT]))]
        await c.command(self.command)
        await c.fetcher
        state, failed = self.events[-2:]
        self.assertIsNone(state["progress"])
        self.assertEqual(state["models"], [])
        self.assertEqual((failed["event"], failed["model"]), ("failure", NAME))
        c.studio.engine.cap = 1
        await c.command(self.command)
        self.assertIn("预算", self.events[-1]["message"])
        self.assertIsNone(c.fetcher)
        self.request.assert_called_once()

    async def test_registration_failure_keeps_verified_folder_for_manual_import(self):
        c = self.control
        self.file.write_bytes(DATA[WEIGHT])
        with patch.object(c.v, "save", side_effect=PermissionError()):
            await c.command(self.command)
            await c.fetcher
        state, failed = self.events[-2:]
        self.assertEqual(state["models"], [])
        self.assertIn("从本地添加", failed["message"])
        await c.command(dict(op="register", path=str(self.dest)))
        self.assertEqual(c.v.data["models"][0]["id"], NAME)
        self.assertFalse(c.v.data["models"][0]["shared"])
        self.request.assert_not_called()
