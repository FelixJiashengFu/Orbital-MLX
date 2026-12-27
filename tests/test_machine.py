"""Profiles are deliberately synthetic; actual-machine tests use sysctl in QA."""

import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "engine"))
from library import remaining
from machine import GIB, detect, disk_reserve, memory_budget, recommended_context, summary, volume
from private import Vault


class DeviceTest(unittest.TestCase):
    def get_data(self, model="Test Mac", chip="Apple Example", gpu_count=12, cores=10, ram=32):
        fixture = {
            "SPHardwareDataType": [
                dict(
                    machine_name=model,
                    machine_model="MacMock,1",
                    chip_type=chip,
                    serial_number="hidden",
                    platform_UUID="hidden",
                )
            ],
            "SPDisplaysDataType": [
                {"sppci_model": "Other GPU", "sppci_cores": "99"},
                {"sppci_model": chip, "sppci_cores": str(gpu_count)},
            ],
        }
        sysvals = {
            "hw.physicalcpu": str(cores),
            "hw.nperflevels": "2",
            "hw.perflevel0.name": "Performance",
            "hw.perflevel0.physicalcpu": str(cores - 4),
            "hw.perflevel1.name": "Efficiency",
            "hw.perflevel1.physicalcpu": "4",
        }
        with patch("machine.psutil.virtual_memory", return_value=SimpleNamespace(total=ram * GIB)):
            return detect(fixture, sysvals.get)

    def test_hardware_not_model_table(self):
        got = self.get_data("Mac Studio", "Apple M5 Max", 40, 18, 64)
        self.assertEqual(
            (got["name"], got["cpu"], got["gpu"], got["ram"]), ("Mac Studio", 18, 40, 64 * GIB)
        )
        self.assertEqual(sum(k["cores"] for k in got["clusters"]), 18)
        self.assertNotIn("hidden", json.dumps(got))

    def test_new_hardware_without_code_changes(self):
        for name, chip, gpu in [
            ("MacBook Air", "Apple M2", 8),
            ("MacBook Pro", "Apple M3 Pro", 14),
            ("Mac mini", "Apple M4", 10),
            ("iMac", "Apple M3", 8),
            ("Mac Pro", "Apple M2 Ultra", 60),
            ("Prototype Mac", "Apple Prototype", 27),
        ]:
            with self.subTest(name=name):
                got = self.get_data(name, chip, gpu)
                self.assertEqual((got["name"], got["chip"], got["gpu"]), (name, chip, gpu))

    def test_incomplete_report_uses_identifier(self):
        with patch.dict(os.environ, {"ORBITAL_GPU_CORES": "", "ORBITAL_METAL_BUDGET": ""}):
            d = detect({"SPHardwareDataType": [None]}, {"hw.model": "MacTest,9"}.get)
            self.assertEqual(d["name"], "MacTest,9")
            self.assertIsNone(d["gpu"])
            self.assertIsNone(d["metalLimit"])
            self.assertEqual(detect([], lambda _: None)["name"], "Mac")

    def test_metal_and_gpu_fallbacks(self):
        with patch.dict(
            os.environ, {"ORBITAL_GPU_CORES": "14", "ORBITAL_METAL_BUDGET": str(6 * GIB)}
        ):
            d = detect({}, lambda _: None)
            self.assertEqual(d["gpu"], 14)
            self.assertEqual(memory_budget(16 * GIB, d["metalLimit"]), 6 * GIB)

    def test_model_budget_limits(self):
        self.assertEqual(memory_budget(8 * GIB), 4 * GIB)
        self.assertEqual(memory_budget(16 * GIB, 0), int(16 * GIB * 0.72))
        self.assertEqual(
            [recommended_context(n * GIB) for n in (8, 16, 24, 32, 48, 64, 128, 512)],
            [4096, 8192, 8192, 16384, 16384, 32768, 65536, 65536],
        )
        self.assertEqual(memory_budget(0), 0)

    def test_restore_and_recompute(self):
        with tempfile.TemporaryDirectory() as p:
            root = Path(p)
            with patch(
                "private.psutil.virtual_memory", return_value=SimpleNamespace(total=16 * GIB)
            ):
                vault = Vault(root)
                self.assertTrue(vault.data["automatic"])
                self.assertEqual(vault.data["context"], 8192)
                vault.save()
            with patch(
                "private.psutil.virtual_memory", return_value=SimpleNamespace(total=64 * GIB)
            ):
                self.assertEqual(Vault(root).data["context"], 32768)
                vault.state.write_text(json.dumps({"context": 4096, "ttl": 30}))
                legacy = Vault(root)
                self.assertEqual(legacy.data["context"], 4096)
                self.assertFalse(legacy.data["automatic"])
                self.assertEqual(legacy.data["ttl"], 30)
                self.assertFalse(legacy.data["shareHardware"])

    def test_unmounted_volume(self):
        self.assertEqual(volume("/Volumes/Orbital_must_be_absent_9478/weights"), (None, None))
        self.assertGreater(volume("/")[0], 0)
        self.assertEqual(disk_reserve(1024 * GIB), 30 * GIB)

    def test_partial_download(self):
        row = {"revision": "test", "size": 64, "files": [dict(name="file", size=64)]}
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(remaining(row, tmp), 64)
            folder = Path(tmp) / ".orbital-test.part"
            folder.mkdir()
            (folder / "file").write_bytes(b"12345")
            self.assertEqual(remaining(row, tmp), 59)

    def test_peer_uses_allow_list(self):
        sample = self.get_data()
        sample.update(ip="hidden", keys=["hidden"], path="hidden")
        self.assertEqual(set(summary(sample)), {"name", "chip", "ram", "cpu", "gpu"})
        self.assertNotIn("hidden", json.dumps(summary(sample)))
        self.assertIsNone(summary({"ram": 512}))
        self.assertIsNone(summary({"name": "bad\nvalue", "chip": "untrusted", "ram": 128}))
