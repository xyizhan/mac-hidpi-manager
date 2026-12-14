#!/usr/bin/env python3
"""mac-hidpi-manager CLI unit tests (Python 3 stdlib unittest)."""

from __future__ import annotations

import plistlib
import struct
import tempfile
import unittest
from pathlib import Path

import hidpi


class TestScaleResolutionCodec(unittest.TestCase):
    def test_encode_decode_roundtrip(self) -> None:
        targets = [(1712, 963), (1920, 1080), (2048, 1152), (2560, 1440)]
        blobs = hidpi.encode_scale_resolutions(targets)
        self.assertEqual(len(blobs), 12)

        decoded = hidpi.decode_scale_resolutions(blobs)
        self.assertEqual(decoded["hidpi"], [(2560, 1440), (2048, 1152), (1920, 1080), (1712, 963)])
        expected_16b = struct.pack(">IIII", 4096, 2304, 0x00000009, 0x00200000)
        self.assertIn(expected_16b, blobs)

    def test_smooth_resolutions_generation(self) -> None:
        res_16_9 = hidpi.smooth_resolutions_for_aspect("16:9")
        self.assertGreater(len(res_16_9), 70)
        self.assertIn((1712, 963), res_16_9)
        self.assertIn((1920, 1080), res_16_9)
        self.assertIn((2048, 1152), res_16_9)
        self.assertIn((2560, 1440), res_16_9)

        res_21_9 = hidpi.smooth_resolutions_for_aspect("21:9")
        self.assertIn((2560, 1080), res_21_9)
        self.assertIn((3440, 1440), res_21_9)

    def test_plist_generation_and_path(self) -> None:
        pl = hidpi.build_override_plist(0x10AC, 0xA0B1, [(2048, 1152), (1920, 1080)])
        raw = plistlib.dumps(pl, fmt=plistlib.FMT_XML)
        loaded = plistlib.loads(raw)
        self.assertEqual(loaded["DisplayVendorID"], 0x10AC)
        self.assertEqual(loaded["DisplayProductID"], 0xA0B1)
        decoded = hidpi.decode_scale_resolutions(loaded["scale-resolutions"])
        self.assertEqual(decoded["hidpi"], [(2048, 1152), (1920, 1080)])

        p = hidpi.override_plist_path(0x10AC, 0xA0B1, root=Path("/tmp/test_ov"))
        self.assertEqual(p, Path("/tmp/test_ov/DisplayVendorID-10ac/DisplayProductID-a0b1"))


class TestHelpers(unittest.TestCase):
    def test_parse_resolution(self) -> None:
        self.assertEqual(hidpi.parse_resolution("2048x1152"), (2048, 1152))
        self.assertEqual(hidpi.parse_resolution("1712×963"), (1712, 963))
        with self.assertRaises(ValueError):
            hidpi.parse_resolution("invalid")

    def test_infer_aspect_ratio(self) -> None:
        self.assertEqual(hidpi.infer_aspect_ratio(528.7, 299.8), "16:9")
        self.assertEqual(hidpi.infer_aspect_ratio(3440, 1440), "21:9")
        self.assertEqual(hidpi.infer_aspect_ratio(5120, 1440), "32:9")
        self.assertEqual(hidpi.infer_aspect_ratio(2560, 1600), "16:10")

    def test_select_best_mode_candidate(self) -> None:
        m_unsafe = hidpi.DisplayModeInfo(2048, 1152, 4096, 2304, 60.0, False)
        m_safe_50 = hidpi.DisplayModeInfo(2048, 1152, 4096, 2304, 50.0, True)
        m_safe_60 = hidpi.DisplayModeInfo(2048, 1152, 4096, 2304, 60.0, True)
        ref, picked = hidpi.select_best_mode_candidate(
            [(1, m_unsafe), (2, m_safe_50), (3, m_safe_60)]
        )
        self.assertEqual(ref, 3)
        self.assertEqual(picked, m_safe_60)

        ref2, picked2 = hidpi.select_best_mode_candidate(
            [(2, m_safe_50), (3, m_safe_60)], target_hz=50.0
        )
        self.assertEqual(ref2, 2)
        self.assertEqual(picked2, m_safe_50)

    def test_backup_overrides(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            src_root = tmp_path / "sys_overrides"
            vdir = src_root / "DisplayVendorID-10ac"
            vdir.mkdir(parents=True)
            plist_file = vdir / "DisplayProductID-a0b1"
            pl = hidpi.build_override_plist(0x10AC, 0xA0B1, [(2048, 1152)])
            with plist_file.open("wb") as f:
                plistlib.dump(pl, f, fmt=plistlib.FMT_XML)

            bak_root = tmp_path / "backups"
            dest = hidpi.backup_overrides(overrides_root=src_root, backup_root=bak_root)
            self.assertTrue((dest / "DisplayVendorID-10ac" / "DisplayProductID-a0b1").exists())
            self.assertTrue((bak_root / "latest" / "manifest.json").exists())


if __name__ == "__main__":
    unittest.main()
