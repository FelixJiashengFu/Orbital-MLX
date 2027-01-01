"""The Swift app's local path must work without opening even a loopback listener."""

import asyncio
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "engine"))
import aiohttp
from inference import Aborted
from library import Problem
from main import Control


class NativeFlow(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.events = []
        with patch("machine.hardware_profile", return_value={}):
            self.app = Control(Path(self.temp.name), self.events.append)
        self.st = self.app.studio
        self.app.register(dict(id="demo", vision=False, context=4096, weight=1, path="fixture"))
        self.message = dict(
            op="chat", id="q", model="demo", messages=[dict(role="user", content="question")]
        )
        self.started = threading.Event()
        self.release = threading.Event()
        self.st.engine.run = self.generate
        self.calls = 0

    def generate(self, model, q, emit, stop):
        self.calls += 1
        emit("begin", {})
        emit("piece", "第一段")
        self.started.set()
        if q["messages"][0]["content"] == "wait":
            while not self.release.wait(0.01):
                if stop.is_set():
                    raise Aborted()
        emit("piece", "第二段")
        return dict(
            tokens=5, prompt=3, first=0.25, tps=10 + self.calls, finish="stop", seconds=0.5
        )

    async def asyncTearDown(self):
        self.release.set()
        await self.app.cancel_benchmark()
        if self.app.speech:
            await self.app.speech
        await self.app.air.disconnect()
        await self.st.stop()
        self.st.executor.shutdown(wait=True)
        self.temp.cleanup()

    def events_of(self, kind):
        return [e for e in self.events if e["event"] == kind]

    async def test_no_socket_chat_and_benchmark(self):
        with patch("api.listen", side_effect=AssertionError), patch(
            "main.aiohttp.ClientSession", side_effect=AssertionError
        ):
            await self.app.command(self.message)
            self.assertEqual([p["text"] for p in self.events_of("token")], ["第一段", "第二段"])
            self.assertEqual(self.events_of("complete")[0]["tokens"], 5)
            self.assertFalse(self.st.select("remote"))
            await self.app.command(dict(op="bench", model="demo"))
            await self.app.bench
        self.assertFalse(self.events_of("failure"))
        self.assertEqual(len(self.events_of("measured")), 1)
        self.assertEqual(self.app.v.data["benchmark"]["tps"], 14)
        self.assertEqual([s["source"] for s in self.app.v.data["stats"]], ["测速"] * 4 + ["本机"])
        self.assertFalse(self.st.local_url or self.st.remote_url or self.app.air.local_url)
        self.assertNotIn("question", self.app.v.state.read_text())
        self.assertNotIn("第一段", self.app.v.state.read_text())

    async def test_cancel_benchmark_after_result_before_worker_exit(self):
        loop = asyncio.get_running_loop()
        emitted = asyncio.Event()
        worker_exit = loop.create_future()

        def hold_exit(executor, run):
            # Queue the worker's events in order, but delay completion of its future.
            run()
            loop.call_soon(emitted.set)
            return worker_exit

        previous = {"model": "previous", "tps": 8}
        self.app.v.data["benchmark"] = previous
        with patch.object(loop, "run_in_executor", new=hold_exit):
            await self.app.command(dict(op="bench", model="demo"))
            try:
                await asyncio.wait_for(emitted.wait(), 3)
                cancel = asyncio.create_task(self.app.command(dict(op="cancelBench")))
                await asyncio.sleep(0)
            finally:
                worker_exit.set_result(None)
            await asyncio.wait_for(cancel, 3)
        self.assertEqual(self.calls, 1)
        self.assertFalse(self.events_of("measured") or self.events_of("failure"))
        self.assertEqual(self.app.v.data["benchmark"], previous)
        self.assertEqual(self.app.v.data["stats"][0]["status"], "cancelled")
        self.assertFalse(self.st.live or self.st.lock.locked() or self.st.benchmarking)
        self.assertEqual(self.app.step, 0)
        await self.app.command(self.message)
        self.assertEqual(self.events_of("complete")[-1]["finish"], "stop")

    async def test_validation_before_execution_and_no_remote_fallback(self):
        for invalid in [
            dict(messages=[]),
            dict(maxTokens=100000),
            dict(model="absent"),
            dict(via="air"),
            dict(via="unexpected"),
        ]:
            await self.app.command({**self.message, **invalid})
        self.assertEqual(len(self.events_of("failure")), 5)
        self.assertEqual(self.calls, 0)
        self.assertFalse(self.st.live)

    async def start_waiting(self):
        wait = {**self.message, "messages": [dict(role="user", content="wait")]}
        task = asyncio.create_task(self.app.command(wait))
        self.assertTrue(await asyncio.to_thread(self.started.wait, 3))
        return task

    async def test_stop_before_first_token_can_retry_immediately(self):
        task = asyncio.create_task(self.app.command(self.message))
        cancel = asyncio.create_task(self.app.command(dict(op="cancelChat")))
        await asyncio.wait_for(asyncio.gather(task, cancel), 3)
        self.assertIsNone(self.app.speech)
        self.assertFalse(self.st.live)
        self.assertEqual(self.events_of("complete")[-1]["finish"], "cancelled")
        await self.app.command(self.message)
        self.assertEqual(self.events_of("complete")[-1]["finish"], "stop")

    async def test_missing_id_does_not_block_next_chat(self):
        await self.app.command(dict(op="chat"))
        self.assertIsNone(self.app.speech)
        await self.app.command(self.message)
        self.assertEqual(self.events_of("complete")[-1]["finish"], "stop")

    async def test_cancel_from_usage_while_queued(self):
        async with self.st.lock:
            task = asyncio.create_task(self.app.command(self.message))
            await asyncio.sleep(0)
            request = next(iter(self.st.live))
            queued = self.events_of("state")[-1]["active"][0]
            self.assertTrue(queued["nativeChat"])
            self.assertFalse(queued["running"])
            await self.app.command(dict(op="cancel", request=request))
            await asyncio.wait_for(task, 2)
            self.assertIsNone(self.app.speech)
            self.assertFalse(self.st.live)
        self.assertEqual(self.calls, 0)
        self.assertEqual(self.events_of("complete")[-1]["finish"], "cancelled")
        self.assertEqual(self.app.v.data["stats"][0]["status"], "cancelled")

    async def test_disconnect_and_stop_api_do_not_cancel_app_chat(self):
        await self.st.start(24624)
        task = await self.start_waiting()
        await self.app.command(dict(op="disconnect"))
        await self.app.command(dict(op="stop"))
        self.assertFalse(self.st.local_url)
        self.assertFalse(task.done())
        self.release.set()
        await asyncio.wait_for(task, 3)
        self.assertEqual(self.events_of("complete")[-1]["finish"], "stop")

    async def test_cancel_active_chat_and_block_conflicting_benchmark(self):
        task = await self.start_waiting()
        await self.app.command(dict(op="bench", model="demo"))
        self.assertIsNone(self.app.bench)
        self.assertEqual(self.events_of("failure")[-1]["action"], "bench")
        await self.app.command(dict(op="cancelChat"))
        await asyncio.wait_for(task, 3)
        self.assertFalse(self.st.live)
        self.assertEqual(self.app.v.data["stats"][0]["status"], "cancelled")
        self.assertEqual(self.events_of("complete")[-1]["finish"], "cancelled")

    async def test_shared_queue_and_benchmark_exclusion(self):
        self.st.benchmarking = True
        with self.assertRaises(Problem) as blocked:
            await self.st.native(self.message)
        self.assertEqual(blocked.exception.code, "benchmark_running")
        self.st.benchmarking = False
        task = await self.start_waiting()
        jobs = [asyncio.create_task(self.st.native(self.message)) for _ in range(3)]
        await asyncio.sleep(0)
        with self.assertRaises(Problem) as full:
            await self.st.native(self.message)
        self.assertEqual(full.exception.status, 429)
        self.release.set()
        await asyncio.wait_for(asyncio.gather(task, *jobs), 3)
        self.assertEqual(len(self.app.v.data["stats"]), 4)

    async def test_https_pair_chat_and_api_visibility(self):
        # Real TLS and SSE on loopback, only the MLX worker is a fixture.
        key, _ = self.app.v.newkey("远程")
        await self.st.start(24624)
        self.st.available["demo"]["shared"] = True
        await self.st.publish("127.0.0.1", 24625)
        await self.app.air.connect(self.st.remote_url, self.st.pin, key)
        await self.app.command({**self.message, "via": "air"})
        self.assertFalse(any(
            req["nativeChat"] for state in self.events_of("state") for req in state["active"]
        ))
        self.assertEqual([p["text"] for p in self.events_of("token")], ["第一段", "第二段"])
        self.assertEqual(self.events_of("complete")[0]["tokens"], 5)
        self.assertEqual(self.app.v.data["stats"][0]["source"], "远程")
        self.st.available["demo"]["shared"] = False
        async with aiohttp.ClientSession() as session:
            async with session.get(
                self.st.local_url + "/models", headers={"Authorization": "Bearer " + key}
            ) as reply:
                self.assertEqual((await reply.json())["data"], [])
        await self.app.command({**self.message, "via": "air"})
        self.assertEqual(len(self.events_of("failure")), 1)
        self.assertEqual(self.calls, 1)
