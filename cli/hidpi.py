#!/usr/bin/env python3
"""mac-hidpi-manager CLI: 零第三方依赖的 macOS 原生外接显示器 HiDPI 管理工具。

完全基于 macOS 公开机制与 Python 3 标准库：
- CoreGraphics / CoreFoundation (ctypes): 读取显示器信息、枚举与切换分辨率
- /Library/Displays/Contents/Resources/Overrides/: 备份、检查、生成、恢复与移除原生 HiDPI plist
"""

from __future__ import annotations

import argparse
import ctypes
import datetime as _dt
import json
import math
import os
import plistlib
import shutil
import struct
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Sequence, Tuple

OVERRIDES_ROOT = Path("/Library/Displays/Contents/Resources/Overrides")
DEFAULT_STATE_ROOT = Path(
    os.environ.get("MAC_HIDPI_HOME", str(Path.home() / ".config" / "mac-hidpi-manager"))
).expanduser()
DEFAULT_BACKUP_ROOT = DEFAULT_STATE_ROOT / "backups"
DEFAULT_GENERATED_ROOT = DEFAULT_STATE_ROOT / "generated"

# macOS Display Override scale-resolutions 16-byte HiDPI flags
HIDPI_FLAG_1 = 0x00000009
HIDPI_FLAG_2 = 0x00200000

# kCGConfigurePermanently = 2
CG_CONFIGURE_PERMANENTLY = 2

ASPECT_PRESETS: Dict[str, List[Tuple[int, int]]] = {
    "16:9": [
        (1280, 720),
        (1440, 810),
        (1600, 900),
        (1680, 945),
        (1712, 963),
        (1792, 1008),
        (1920, 1080),
        (2000, 1125),
        (2048, 1152),
        (2176, 1224),
        (2240, 1260),
        (2304, 1296),
        (2560, 1440),
    ],
    "16:10": [
        (1280, 800),
        (1440, 900),
        (1680, 1050),
        (1920, 1200),
        (2048, 1280),
        (2304, 1440),
        (2560, 1600),
    ],
    "21:9": [
        (1720, 720),
        (2048, 858),
        (2296, 960),
        (2560, 1080),
        (2580, 1080),
        (2752, 1152),
        (3008, 1260),
        (3440, 1440),
    ],
    "32:9": [
        (2560, 720),
        (3200, 900),
        (3840, 1080),
        (4096, 1152),
        (5120, 1440),
    ],
}


class CGSize(ctypes.Structure):
    _fields_ = [("width", ctypes.c_double), ("height", ctypes.c_double)]


@dataclass(frozen=True)
class DisplayModeInfo:
    width: int
    height: int
    pixel_width: int
    pixel_height: int
    refresh_rate: float
    usable_for_desktop: bool

    @property
    def is_hidpi(self) -> bool:
        return self.pixel_width > self.width or self.pixel_height > self.height

    @property
    def scale_factor(self) -> float:
        return round(self.pixel_width / self.width, 2) if self.width else 1.0


@dataclass(frozen=True)
class DisplayInfo:
    display_id: int
    name: str
    vendor_id: int
    product_id: int
    serial_number: int
    is_builtin: bool
    is_main: bool
    width_mm: float
    height_mm: float
    current_mode: Optional[DisplayModeInfo]

    @property
    def vendor_hex(self) -> str:
        return f"{self.vendor_id:x}"

    @property
    def product_hex(self) -> str:
        return f"{self.product_id:x}"

    @property
    def diagonal_inches(self) -> float:
        if self.width_mm <= 0 or self.height_mm <= 0:
            return 0.0
        return math.hypot(self.width_mm, self.height_mm) / 25.4

    @property
    def override_path(self) -> Path:
        return override_plist_path(self.vendor_id, self.product_id)


def override_plist_path(vendor_id: int, product_id: int, root: Path = OVERRIDES_ROOT) -> Path:
    """构造 macOS 标准 Display Override plist 路径（小写无前导零十六进制）。"""
    return root / f"DisplayVendorID-{vendor_id:x}" / f"DisplayProductID-{product_id:x}"


def parse_hex_or_int(value: str) -> int:
    s = value.strip().lower()
    if s.startswith("dec:"):
        return int(s[4:], 10)
    if s.startswith("0x"):
        return int(s, 16)
    return int(s, 16)


def parse_resolution(text: str) -> Tuple[int, int]:
    cleaned = text.strip().lower().replace("*", "x").replace("×", "x")
    parts = cleaned.split("x")
    if len(parts) != 2:
        raise ValueError(f"无效分辨率格式: {text!r}（应为 WIDTHxHEIGHT，例如 2048x1152）")
    w, h = int(parts[0]), int(parts[1])
    if w <= 0 or h <= 0:
        raise ValueError(f"分辨率宽高必须大于 0: {text!r}")
    return w, h


def infer_aspect_ratio(width: float, height: float) -> str:
    if width <= 0 or height <= 0:
        return "16:9"
    ratio = width / height
    candidates = {
        "16:9": 16.0 / 9.0,
        "16:10": 16.0 / 10.0,
        "21:9": 21.0 / 9.0,
        "32:9": 32.0 / 9.0,
    }
    return min(candidates, key=lambda name: abs(candidates[name] - ratio))


def smooth_resolutions_for_aspect(aspect: str) -> List[Tuple[int, int]]:
    """生成按步进递增的精细平滑 HiDPI 逻辑分辨率列表。"""
    base = list(ASPECT_PRESETS.get(aspect, ASPECT_PRESETS["16:9"]))
    params = {
        "16:9": (16.0 / 9.0, 1280, 2560, 16),
        "16:10": (16.0 / 10.0, 1280, 2560, 32),
        "21:9": (21.0 / 9.0, 1720, 3440, 64),
        "32:9": (32.0 / 9.0, 2560, 5120, 128),
    }
    ratio, min_w, max_w, step = params.get(aspect, params["16:9"])
    seen = set(base)
    for w in range(min_w, max_w + 1, step):
        h = round(w / ratio)
        pair = (w, h)
        if pair not in seen:
            seen.add(pair)
            base.append(pair)
    base.sort()
    return base


def encode_scale_resolutions(
    hidpi_resolutions: Sequence[Tuple[int, int]],
    include_lodpi_pair: bool = True,
) -> List[bytes]:
    """按 macOS Apple Silicon Display Override 规范编码 scale-resolutions 数组。"""
    entries: List[bytes] = []
    seen = set()

    def _add(blob: bytes) -> None:
        if blob not in seen:
            seen.add(blob)
            entries.append(blob)

    for w, h in hidpi_resolutions:
        if w <= 0 or h <= 0:
            raise ValueError(f"分辨率必须为正整数: {(w, h)}")
        if include_lodpi_pair:
            _add(struct.pack(">II", w, h))
        _add(struct.pack(">II", w * 2, h * 2))
        _add(struct.pack(">IIII", w * 2, h * 2, HIDPI_FLAG_1, HIDPI_FLAG_2))
    return entries


def decode_scale_resolutions(entries: Iterable[bytes]) -> Dict[str, List[Tuple[int, int]]]:
    hidpi: List[Tuple[int, int]] = []
    lodpi: List[Tuple[int, int]] = []
    seen_hi = set()
    seen_lo = set()

    for blob in entries:
        if len(blob) == 16:
            w, h, f1, f2 = struct.unpack(">IIII", blob)
            if f1 == HIDPI_FLAG_1 and (f2 & 0x00200000):
                ui = (w // 2, h // 2)
                if ui not in seen_hi:
                    seen_hi.add(ui)
                    hidpi.append(ui)
        elif len(blob) == 8:
            w, h = struct.unpack(">II", blob)
            if (w, h) not in seen_lo:
                seen_lo.add((w, h))
                lodpi.append((w, h))

    hidpi.sort(reverse=True)
    lodpi.sort(reverse=True)
    return {"hidpi": hidpi, "lodpi": lodpi}


def build_override_plist(
    vendor_id: int,
    product_id: int,
    hidpi_resolutions: Sequence[Tuple[int, int]],
    display_name: Optional[str] = None,
) -> Dict[str, object]:
    data: Dict[str, object] = {
        "DisplayVendorID": int(vendor_id),
        "DisplayProductID": int(product_id),
        "scale-resolutions": encode_scale_resolutions(hidpi_resolutions),
    }
    if display_name:
        data["DisplayProductName"] = display_name
    return data


class CoreGraphicsBridge:
    """封装 macOS 原生 CoreGraphics / CoreFoundation API（纯 ctypes，零第三方依赖）。"""

    def __init__(self) -> None:
        self.cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
        self.cf = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
        self._configure_prototypes()

    def _configure_prototypes(self) -> None:
        cg = self.cg
        cf = self.cf

        cg.CGGetActiveDisplayList.argtypes = [
            ctypes.c_uint32,
            ctypes.POINTER(ctypes.c_uint32),
            ctypes.POINTER(ctypes.c_uint32),
        ]
        cg.CGGetActiveDisplayList.restype = ctypes.c_int32
        cg.CGMainDisplayID.argtypes = []
        cg.CGMainDisplayID.restype = ctypes.c_uint32

        cg.CGDisplayVendorNumber.argtypes = [ctypes.c_uint32]
        cg.CGDisplayVendorNumber.restype = ctypes.c_uint32
        cg.CGDisplayModelNumber.argtypes = [ctypes.c_uint32]
        cg.CGDisplayModelNumber.restype = ctypes.c_uint32
        cg.CGDisplaySerialNumber.argtypes = [ctypes.c_uint32]
        cg.CGDisplaySerialNumber.restype = ctypes.c_uint32
        cg.CGDisplayIsBuiltin.argtypes = [ctypes.c_uint32]
        cg.CGDisplayIsBuiltin.restype = ctypes.c_bool
        cg.CGDisplayIsMain.argtypes = [ctypes.c_uint32]
        cg.CGDisplayIsMain.restype = ctypes.c_bool
        cg.CGDisplayScreenSize.argtypes = [ctypes.c_uint32]
        cg.CGDisplayScreenSize.restype = CGSize

        cg.CGDisplayCopyDisplayMode.argtypes = [ctypes.c_uint32]
        cg.CGDisplayCopyDisplayMode.restype = ctypes.c_void_p
        cg.CGDisplayCopyAllDisplayModes.argtypes = [ctypes.c_uint32, ctypes.c_void_p]
        cg.CGDisplayCopyAllDisplayModes.restype = ctypes.c_void_p

        cg.CGDisplayModeGetWidth.argtypes = [ctypes.c_void_p]
        cg.CGDisplayModeGetWidth.restype = ctypes.c_size_t
        cg.CGDisplayModeGetHeight.argtypes = [ctypes.c_void_p]
        cg.CGDisplayModeGetHeight.restype = ctypes.c_size_t
        cg.CGDisplayModeGetPixelWidth.argtypes = [ctypes.c_void_p]
        cg.CGDisplayModeGetPixelWidth.restype = ctypes.c_size_t
        cg.CGDisplayModeGetPixelHeight.argtypes = [ctypes.c_void_p]
        cg.CGDisplayModeGetPixelHeight.restype = ctypes.c_size_t
        cg.CGDisplayModeGetRefreshRate.argtypes = [ctypes.c_void_p]
        cg.CGDisplayModeGetRefreshRate.restype = ctypes.c_double
        cg.CGDisplayModeIsUsableForDesktopGUI.argtypes = [ctypes.c_void_p]
        cg.CGDisplayModeIsUsableForDesktopGUI.restype = ctypes.c_bool

        cg.CGBeginDisplayConfiguration.argtypes = [ctypes.POINTER(ctypes.c_void_p)]
        cg.CGBeginDisplayConfiguration.restype = ctypes.c_int32
        cg.CGConfigureDisplayWithDisplayMode.argtypes = [
            ctypes.c_void_p,
            ctypes.c_uint32,
            ctypes.c_void_p,
            ctypes.c_void_p,
        ]
        cg.CGConfigureDisplayWithDisplayMode.restype = ctypes.c_int32
        cg.CGCompleteDisplayConfiguration.argtypes = [ctypes.c_void_p, ctypes.c_uint32]
        cg.CGCompleteDisplayConfiguration.restype = ctypes.c_int32
        cg.CGCancelDisplayConfiguration.argtypes = [ctypes.c_void_p]
        cg.CGCancelDisplayConfiguration.restype = ctypes.c_int32

        cf.CFArrayGetCount.argtypes = [ctypes.c_void_p]
        cf.CFArrayGetCount.restype = ctypes.c_long
        cf.CFArrayGetValueAtIndex.argtypes = [ctypes.c_void_p, ctypes.c_long]
        cf.CFArrayGetValueAtIndex.restype = ctypes.c_void_p
        cf.CFRelease.argtypes = [ctypes.c_void_p]
        cf.CFRelease.restype = None

        cf.CFDictionaryCreate.argtypes = [
            ctypes.c_void_p,
            ctypes.POINTER(ctypes.c_void_p),
            ctypes.POINTER(ctypes.c_void_p),
            ctypes.c_long,
            ctypes.c_void_p,
            ctypes.c_void_p,
        ]
        cf.CFDictionaryCreate.restype = ctypes.c_void_p

    def _build_show_duplicates_dict(self) -> Optional[int]:
        try:
            key = ctypes.c_void_p.in_dll(self.cg, "kCGDisplayShowDuplicateLowResolutionModes")
            val = ctypes.c_void_p.in_dll(self.cf, "kCFBooleanTrue")
            keys = (ctypes.c_void_p * 1)(key.value)
            vals = (ctypes.c_void_p * 1)(val.value)
            key_cb = ctypes.c_void_p.in_dll(self.cf, "kCFTypeDictionaryKeyCallBacks")
            val_cb = ctypes.c_void_p.in_dll(self.cf, "kCFTypeDictionaryValueCallBacks")
            return self.cf.CFDictionaryCreate(
                None,
                keys,
                vals,
                1,
                ctypes.byref(key_cb),
                ctypes.byref(val_cb),
            )
        except Exception:
            return None

    def _mode_from_ref(self, mode_ref: int) -> DisplayModeInfo:
        return DisplayModeInfo(
            width=int(self.cg.CGDisplayModeGetWidth(mode_ref)),
            height=int(self.cg.CGDisplayModeGetHeight(mode_ref)),
            pixel_width=int(self.cg.CGDisplayModeGetPixelWidth(mode_ref)),
            pixel_height=int(self.cg.CGDisplayModeGetPixelHeight(mode_ref)),
            refresh_rate=round(float(self.cg.CGDisplayModeGetRefreshRate(mode_ref)), 2),
            usable_for_desktop=bool(self.cg.CGDisplayModeIsUsableForDesktopGUI(mode_ref)),
        )

    def get_active_display_ids(self) -> List[int]:
        ids = (ctypes.c_uint32 * 16)()
        count = ctypes.c_uint32(0)
        err = self.cg.CGGetActiveDisplayList(16, ids, ctypes.byref(count))
        if err != 0:
            raise RuntimeError(f"CGGetActiveDisplayList failed with error {err}")
        return [int(ids[i]) for i in range(count.value)]

    def get_current_mode(self, display_id: int) -> Optional[DisplayModeInfo]:
        mode_ref = self.cg.CGDisplayCopyDisplayMode(display_id)
        if not mode_ref:
            return None
        try:
            return self._mode_from_ref(mode_ref)
        finally:
            self.cf.CFRelease(mode_ref)

    def list_modes(self, display_id: int) -> List[DisplayModeInfo]:
        opts = self._build_show_duplicates_dict()
        arr = self.cg.CGDisplayCopyAllDisplayModes(display_id, opts)
        if opts:
            self.cf.CFRelease(opts)
        if not arr:
            return []
        try:
            n = self.cf.CFArrayGetCount(arr)
            seen = set()
            result: List[DisplayModeInfo] = []
            for i in range(n):
                ref = self.cf.CFArrayGetValueAtIndex(arr, i)
                info = self._mode_from_ref(ref)
                if info not in seen:
                    seen.add(info)
                    result.append(info)
            result.sort(
                key=lambda m: (m.is_hidpi, m.width, m.height, m.refresh_rate),
                reverse=True,
            )
            return result
        finally:
            self.cf.CFRelease(arr)

    def set_mode(
        self,
        display_id: int,
        width: int,
        height: int,
        hidpi: bool = True,
        refresh_rate: Optional[float] = None,
        dry_run: bool = False,
    ) -> DisplayModeInfo:
        opts = self._build_show_duplicates_dict()
        arr = self.cg.CGDisplayCopyAllDisplayModes(display_id, opts)
        if opts:
            self.cf.CFRelease(opts)
        if not arr:
            raise RuntimeError(f"无法读取显示器 #{display_id} 的可用模式列表")
        try:
            n = self.cf.CFArrayGetCount(arr)
            candidates: List[Tuple[int, DisplayModeInfo]] = []
            for i in range(n):
                ref = self.cf.CFArrayGetValueAtIndex(arr, i)
                info = self._mode_from_ref(ref)
                if info.width == width and info.height == height and info.is_hidpi == hidpi:
                    candidates.append((ref, info))

            chosen_ref, chosen_info = select_best_mode_candidate(candidates, refresh_rate)
            if dry_run:
                return chosen_info

            cfg = ctypes.c_void_p()
            err = self.cg.CGBeginDisplayConfiguration(ctypes.byref(cfg))
            if err != 0:
                raise RuntimeError(f"CGBeginDisplayConfiguration 失败 (code={err})")
            err = self.cg.CGConfigureDisplayWithDisplayMode(cfg, display_id, chosen_ref, None)
            if err != 0:
                self.cg.CGCancelDisplayConfiguration(cfg)
                raise RuntimeError(f"CGConfigureDisplayWithDisplayMode 失败 (code={err})")
            err = self.cg.CGCompleteDisplayConfiguration(cfg, CG_CONFIGURE_PERMANENTLY)
            if err != 0:
                raise RuntimeError(f"CGCompleteDisplayConfiguration 失败 (code={err})")
            return chosen_info
        finally:
            self.cf.CFRelease(arr)

    def get_displays(self) -> List[DisplayInfo]:
        names = query_display_names()
        displays: List[DisplayInfo] = []
        for did in self.get_active_display_ids():
            sz = self.cg.CGDisplayScreenSize(did)
            displays.append(
                DisplayInfo(
                    display_id=did,
                    name=names.get(did, f"Display #{did}"),
                    vendor_id=int(self.cg.CGDisplayVendorNumber(did)),
                    product_id=int(self.cg.CGDisplayModelNumber(did)),
                    serial_number=int(self.cg.CGDisplaySerialNumber(did)),
                    is_builtin=bool(self.cg.CGDisplayIsBuiltin(did)),
                    is_main=bool(self.cg.CGDisplayIsMain(did)),
                    width_mm=float(sz.width),
                    height_mm=float(sz.height),
                    current_mode=self.get_current_mode(did),
                )
            )
        return displays


def select_best_mode_candidate(
    candidates: Sequence[Tuple[int, DisplayModeInfo]],
    target_hz: Optional[float] = None,
) -> Tuple[int, DisplayModeInfo]:
    if not candidates:
        raise ValueError("未找到匹配的分辨率模式")

    filtered = list(candidates)
    if target_hz is not None:
        hz_matches = [c for c in filtered if abs(c[1].refresh_rate - target_hz) < 1.5]
        if hz_matches:
            filtered = hz_matches

    filtered.sort(
        key=lambda item: (
            item[1].usable_for_desktop,
            item[1].refresh_rate,
            item[1].pixel_width,
        ),
        reverse=True,
    )
    return filtered[0]


def query_display_names() -> Dict[int, str]:
    names: Dict[int, str] = {}
    try:
        proc = subprocess.run(
            ["system_profiler", "SPDisplaysDataType", "-json"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        if proc.returncode != 0:
            return names
        payload = json.loads(proc.stdout)
        for gpu in payload.get("SPDisplaysDataType", []):
            for drv in gpu.get("spdisplays_ndrvs", []):
                did_raw = drv.get("_spdisplays_displayID")
                name = drv.get("_name")
                if did_raw is not None and name:
                    try:
                        names[int(str(did_raw), 0)] = str(name)
                    except ValueError:
                        pass
    except Exception:
        pass
    return names


def pick_target_display(displays: Sequence[DisplayInfo], display_id: Optional[int]) -> DisplayInfo:
    if not displays:
        raise RuntimeError("未检测到任何活动显示器")
    if display_id is not None:
        for d in displays:
            if d.display_id == display_id:
                return d
        raise ValueError(f"找不到 DisplayID={display_id}，当前可用: {[d.display_id for d in displays]}")
    externals = [d for d in displays if not d.is_builtin]
    for d in externals:
        if d.is_main:
            return d
    if externals:
        return externals[0]
    for d in displays:
        if d.is_main:
            return d
    return displays[0]


def backup_overrides(
    overrides_root: Path = OVERRIDES_ROOT,
    backup_root: Path = DEFAULT_BACKUP_ROOT,
) -> Path:
    if not overrides_root.exists():
        raise FileNotFoundError(f"系统目录不存在: {overrides_root}")

    vendor_dirs = sorted(p for p in overrides_root.glob("DisplayVendorID-*") if p.is_dir())
    if not vendor_dirs:
        raise FileNotFoundError(f"{overrides_root} 下没有任何 DisplayVendorID-* 配置文件可备份")

    ts = _dt.datetime.now().strftime("%Y%m%d-%H%M%S")
    dest_dir = backup_root / ts
    dest_dir.mkdir(parents=True, exist_ok=True)

    backed_up_files: List[Dict[str, object]] = []
    for vdir in vendor_dirs:
        target_vdir = dest_dir / vdir.name
        target_vdir.mkdir(parents=True, exist_ok=True)
        for item in sorted(vdir.iterdir()):
            if item.is_file():
                dst = target_vdir / item.name
                shutil.copy2(item, dst)
                entry_info: Dict[str, object] = {
                    "relative_path": f"{vdir.name}/{item.name}",
                    "source": str(item),
                    "size_bytes": dst.stat().st_size,
                }
                try:
                    with dst.open("rb") as f:
                        pl = plistlib.load(f)
                    decoded = decode_scale_resolutions(pl.get("scale-resolutions", []))
                    entry_info["vendor_id"] = pl.get("DisplayVendorID")
                    entry_info["product_id"] = pl.get("DisplayProductID")
                    entry_info["hidpi_count"] = len(decoded["hidpi"])
                except Exception:
                    pass
                backed_up_files.append(entry_info)

    manifest = {
        "created_at": _dt.datetime.now().isoformat(timespec="seconds"),
        "overrides_root": str(overrides_root),
        "files": backed_up_files,
    }
    (dest_dir / "manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    latest_link = backup_root / "latest"
    if latest_link.is_symlink() or latest_link.exists():
        if latest_link.is_dir() and not latest_link.is_symlink():
            shutil.rmtree(latest_link)
        else:
            latest_link.unlink()
    latest_link.symlink_to(dest_dir.name)
    return dest_dir


def cmd_status(args: argparse.Namespace) -> int:
    bridge = CoreGraphicsBridge()
    displays = bridge.get_displays()
    for d in displays:
        role = []
        if d.is_main:
            role.append("主屏")
        role.append("内置屏" if d.is_builtin else "外接屏")
        print(f"[{d.display_id}] {d.name} ({', '.join(role)})")
        print(f"    VendorID / ProductID : 0x{d.vendor_hex} ({d.vendor_id}) / 0x{d.product_hex} ({d.product_id})")
        if d.diagonal_inches > 0:
            print(f"    物理尺寸             : {d.width_mm:.1f}mm × {d.height_mm:.1f}mm (约 {d.diagonal_inches:.1f} 英寸)")
        if d.current_mode:
            cm = d.current_mode
            tag = f"HiDPI {cm.scale_factor:g}x" if cm.is_hidpi else "LoDPI 1x"
            print(f"    当前逻辑分辨率       : {cm.width} × {cm.height} @ {cm.refresh_rate:g}Hz [{tag}]")
            print(f"    实际渲染画布像素     : {cm.pixel_width} × {cm.pixel_height}")
        exists = d.override_path.exists()
        status_str = "已存在" if exists else "未配置"
        print(f"    系统原生 Override    : {status_str} ({d.override_path})")
    return 0


def cmd_list(args: argparse.Namespace) -> int:
    bridge = CoreGraphicsBridge()
    d = pick_target_display(bridge.get_displays(), args.display)
    current = d.current_mode
    modes = bridge.list_modes(d.display_id)
    if not args.all:
        modes = [m for m in modes if m.is_hidpi and m.usable_for_desktop and m.width >= 1280]

    print(f"显示器 [{d.display_id}] {d.name} 可用模式（共 {len(modes)} 项）:")
    if not modes:
        print("  （未找到符合条件的 HiDPI 模式；可加 --all 查看全部模式，或先运行 generate --smooth --install）")
        return 0
    for m in modes:
        mark = "*" if current == m else " "
        tag = "HiDPI" if m.is_hidpi else "LoDPI"
        safe = "" if m.usable_for_desktop else " [Unsafe]"
        print(
            f" {mark} {m.width:4d}x{m.height:<4d}  @{m.refresh_rate:5.1f}Hz  "
            f"[{tag}]  (画布 {m.pixel_width}x{m.pixel_height}){safe}"
        )
    return 0


def cmd_set(args: argparse.Namespace) -> int:
    width, height = parse_resolution(args.resolution)
    want_hidpi = not args.lodpi
    bridge = CoreGraphicsBridge()
    d = pick_target_display(bridge.get_displays(), args.display)

    chosen = bridge.set_mode(
        d.display_id,
        width=width,
        height=height,
        hidpi=want_hidpi,
        refresh_rate=args.hz,
        dry_run=args.dry_run,
    )
    tag = "HiDPI" if chosen.is_hidpi else "LoDPI"
    if args.dry_run:
        print(
            f"[Dry-Run] 匹配到 [{d.display_id}] {d.name}: "
            f"{chosen.width}x{chosen.height} @{chosen.refresh_rate:g}Hz [{tag}] "
            f"(画布 {chosen.pixel_width}x{chosen.pixel_height})"
        )
        return 0

    after = bridge.get_current_mode(d.display_id)
    print(f"已切换 [{d.display_id}] {d.name} -> {chosen.width}x{chosen.height} @{chosen.refresh_rate:g}Hz [{tag}]")
    if after:
        after_tag = "HiDPI" if after.is_hidpi else "LoDPI"
        print(
            f"回读确认: UI {after.width}x{after.height} @{after.refresh_rate:g}Hz "
            f"[{after_tag}] (画布 {after.pixel_width}x{after.pixel_height})"
        )
    return 0


def cmd_backup(args: argparse.Namespace) -> int:
    dest = backup_overrides(
        overrides_root=Path(args.source),
        backup_root=Path(args.dir),
    )
    manifest = json.loads((dest / "manifest.json").read_text(encoding="utf-8"))
    print(f"备份完成: {dest}")
    for item in manifest["files"]:
        extra = f" (含 {item['hidpi_count']} 个 HiDPI 档位)" if "hidpi_count" in item else ""
        print(f"  - {item['relative_path']} ({item['size_bytes']} bytes){extra}")
    return 0


def cmd_generate(args: argparse.Namespace) -> int:
    display_name: Optional[str] = args.name
    aspect = args.aspect

    if args.vendor and args.product:
        vendor_id = parse_hex_or_int(args.vendor)
        product_id = parse_hex_or_int(args.product)
        if aspect == "auto":
            aspect = "16:9"
    else:
        bridge = CoreGraphicsBridge()
        d = pick_target_display(bridge.get_displays(), args.display)
        vendor_id = d.vendor_id
        product_id = d.product_id
        if not display_name:
            display_name = d.name
        if aspect == "auto":
            if d.width_mm > 0 and d.height_mm > 0:
                aspect = infer_aspect_ratio(d.width_mm, d.height_mm)
            elif d.current_mode:
                aspect = infer_aspect_ratio(d.current_mode.width, d.current_mode.height)
            else:
                aspect = "16:9"

    if args.resolutions:
        res_list = [parse_resolution(part) for part in args.resolutions.split(",") if part.strip()]
    elif args.smooth:
        res_list = smooth_resolutions_for_aspect(aspect)
    else:
        res_list = list(ASPECT_PRESETS[aspect])

    pl = build_override_plist(
        vendor_id=vendor_id,
        product_id=product_id,
        hidpi_resolutions=res_list,
        display_name=display_name,
    )

    if args.output:
        out_path = Path(args.output)
    else:
        out_path = override_plist_path(vendor_id, product_id, root=DEFAULT_GENERATED_ROOT)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("wb") as f:
        plistlib.dump(pl, f, fmt=plistlib.FMT_XML, sort_keys=True)

    sys_target = override_plist_path(vendor_id, product_id, root=OVERRIDES_ROOT)
    print(f"已生成 macOS 原生 HiDPI 配置文件: {out_path}")
    print(f"  目标显示器 : {display_name or 'Custom'} (Vendor=0x{vendor_id:x}, Product=0x{product_id:x})")
    print(f"  比例与模式 : {aspect} ({'精细平滑' if args.smooth else '精选预设'})，包含 {len(res_list)} 组 HiDPI 分辨率")

    if args.install:
        install_plist_with_sudo(out_path, sys_target)
    else:
        print("\n如需安装到系统目录（需输入管理员密码），在终端执行：")
        print(f"  sudo mkdir -p '{sys_target.parent}' && sudo cp '{out_path}' '{sys_target}' && sudo chmod 644 '{sys_target}'")
        print("安装后重新插拔显示器或重启 Mac 即可在「系统设置 → 显示器」中看到所有 HiDPI 档位。")
    return 0


def install_plist_with_sudo(src: Path, dst: Path) -> None:
    subprocess.run(["sudo", "mkdir", "-p", str(dst.parent)], check=True)
    subprocess.run(["sudo", "cp", str(src), str(dst)], check=True)
    subprocess.run(["sudo", "chown", "root:wheel", str(dst)], check=True)
    subprocess.run(["sudo", "chmod", "644", str(dst)], check=True)
    print(f"已安装到系统目录: {dst}")
    print("请重新插拔显示器或重启 Mac 使配置生效。")


def cmd_restore(args: argparse.Namespace) -> int:
    backup_dir = Path(args.backup) if args.backup else (DEFAULT_BACKUP_ROOT / "latest")
    if not backup_dir.exists():
        raise FileNotFoundError(f"找不到备份目录: {backup_dir}（请先运行 backup）")
    resolved = backup_dir.resolve()
    files = sorted(p for p in resolved.glob("DisplayVendorID-*/DisplayProductID-*") if p.is_file())
    if not files:
        raise FileNotFoundError(f"备份目录 {resolved} 中未找到 DisplayProductID-* 文件")

    for src in files:
        rel = src.relative_to(resolved)
        dst = OVERRIDES_ROOT / rel
        if args.apply:
            install_plist_with_sudo(src, dst)
        else:
            print(f"可恢复文件: {src}")
            print(f"  sudo mkdir -p '{dst.parent}' && sudo cp '{src}' '{dst}' && sudo chmod 644 '{dst}'")
    if not args.apply:
        print("\n（当前为预览模式；加 --apply 可直接通过 sudo 恢复到系统目录）")
    return 0


def cmd_remove(args: argparse.Namespace) -> int:
    if args.vendor and args.product:
        vendor_id = parse_hex_or_int(args.vendor)
        product_id = parse_hex_or_int(args.product)
    else:
        bridge = CoreGraphicsBridge()
        d = pick_target_display(bridge.get_displays(), args.display)
        vendor_id = d.vendor_id
        product_id = d.product_id

    target = override_plist_path(vendor_id, product_id, root=OVERRIDES_ROOT)
    if not target.exists():
        print(f"系统目录下不存在该显示器的 Override 文件: {target}")
        return 0

    if args.apply:
        subprocess.run(["sudo", "rm", "-f", str(target)], check=True)
        print(f"已移除: {target}")
        print("重新插拔显示器或重启 Mac 后将恢复 macOS 默认分辨率。")
    else:
        print(f"将移除文件: {target}")
        print(f"  sudo rm -f '{target}'")
        print("（当前为预览模式；加 --apply 可直接通过 sudo 执行移除）")
    return 0


def cmd_inspect(args: argparse.Namespace) -> int:
    path = Path(args.path)
    with path.open("rb") as f:
        pl = plistlib.load(f)
    vendor = pl.get("DisplayVendorID")
    product = pl.get("DisplayProductID")
    decoded = decode_scale_resolutions(pl.get("scale-resolutions", []))
    print(f"文件: {path}")
    if isinstance(vendor, int) and isinstance(product, int):
        print(f"VendorID: {vendor} (0x{vendor:x}) | ProductID: {product} (0x{product:x})")
    if "DisplayProductName" in pl:
        print(f"DisplayProductName: {pl['DisplayProductName']}")
    print(f"HiDPI 逻辑分辨率（共 {len(decoded['hidpi'])} 个）:")
    if decoded["hidpi"]:
        print("  " + ", ".join(f"{w}x{h}" for w, h in decoded["hidpi"]))
    print(f"LoDPI / 画布条目（共 {len(decoded['lodpi'])} 个）")
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="hidpi.py",
        description="零第三方依赖的 macOS 原生外接显示器 HiDPI 管理工具",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_status = sub.add_parser("status", help="查看当前显示器状态、HiDPI 状态与系统 Override 路径")
    p_status.set_defaults(func=cmd_status)

    p_list = sub.add_parser("list", help="列出当前显示器可用分辨率模式")
    p_list.add_argument("-d", "--display", type=int, default=None, help="指定 DisplayID（默认选外接主屏）")
    p_list.add_argument("--all", action="store_true", help="显示所有模式（包含 LoDPI 与非桌面模式）")
    p_list.set_defaults(func=cmd_list)

    p_set = sub.add_parser("set", help="一键切换显示器分辨率（默认优先 HiDPI）")
    p_set.add_argument("resolution", help="目标逻辑分辨率，例如 2048x1152 或 1920x1080")
    p_set.add_argument("-d", "--display", type=int, default=None, help="指定 DisplayID")
    p_set.add_argument("--lodpi", action="store_true", help="切换到非 HiDPI (LoDPI) 模式")
    p_set.add_argument("--hz", type=float, default=None, help="优先匹配的刷新率，例如 60")
    p_set.add_argument("--dry-run", action="store_true", help="仅检查匹配模式，不实际切换屏幕")
    p_set.set_defaults(func=cmd_set)

    p_backup = sub.add_parser("backup", help="备份当前 /Library/Displays/Contents/Resources/Overrides/")
    p_backup.add_argument("--source", default=str(OVERRIDES_ROOT), help="源 Overrides 目录")
    p_backup.add_argument("--dir", default=str(DEFAULT_BACKUP_ROOT), help="备份保存根目录")
    p_backup.set_defaults(func=cmd_backup)

    p_gen = sub.add_parser("generate", help="按 macOS 原生标准格式从零生成 HiDPI plist 配置")
    p_gen.add_argument("-d", "--display", type=int, default=None, help="自动读取指定 DisplayID 的 Vendor/Product")
    p_gen.add_argument("--vendor", default=None, help="手动指定 VendorID（十六进制，如 5e3）")
    p_gen.add_argument("--product", default=None, help="手动指定 ProductID（十六进制，如 2490）")
    p_gen.add_argument("--name", default=None, help="可选写入 DisplayProductName")
    p_gen.add_argument(
        "--aspect",
        choices=["auto", "16:9", "16:10", "21:9", "32:9"],
        default="auto",
        help="分辨率预设比例（默认自动根据当前显示器推断）",
    )
    p_gen.add_argument("--smooth", action="store_true", help="生成精细步进的多档位平滑 HiDPI 列表")
    p_gen.add_argument(
        "--resolutions",
        default=None,
        help="自定义逗号分隔的 HiDPI 逻辑分辨率，如 1712x963,1920x1080,2048x1152",
    )
    p_gen.add_argument("-o", "--output", default=None, help="指定输出 plist 路径")
    p_gen.add_argument("--install", action="store_true", help="生成后直接通过 sudo 安装到系统目录")
    p_gen.set_defaults(func=cmd_generate)

    p_restore = sub.add_parser("restore", help="查看或从备份还原系统 HiDPI Override 配置")
    p_restore.add_argument("--backup", default=None, help="指定备份目录（默认 latest）")
    p_restore.add_argument("--apply", action="store_true", help="直接执行 sudo 恢复（不加则仅打印命令）")
    p_restore.set_defaults(func=cmd_restore)

    p_remove = sub.add_parser("remove", help="移除指定显示器的系统 Override 配置以恢复 macOS 默认")
    p_remove.add_argument("-d", "--display", type=int, default=None, help="指定 DisplayID")
    p_remove.add_argument("--vendor", default=None, help="手动指定 VendorID（十六进制）")
    p_remove.add_argument("--product", default=None, help="手动指定 ProductID（十六进制）")
    p_remove.add_argument("--apply", action="store_true", help="直接执行 sudo 移除（不加则仅预览）")
    p_remove.set_defaults(func=cmd_remove)

    p_inspect = sub.add_parser("inspect", help="解码查看任意 Display Override plist 包含的 HiDPI 档位")
    p_inspect.add_argument("path", help="plist 文件路径")
    p_inspect.set_defaults(func=cmd_inspect)

    return parser


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        return int(args.func(args))
    except Exception as exc:
        print(f"错误: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
