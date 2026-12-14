# mac-hidpi-manager

<p align="center">
  <img src="docs/assets/hero-banner.png" alt="HiDPI Manager Hero Banner" width="100%" />
</p>

<p align="center">
  <a href="README_zh.md">简体中文</a> · <strong>English</strong> ·
  <a href="https://github.com/xyizhan/mac-hidpi-manager/releases">Download DMG</a> ·
  <a href="LICENSE">MIT License</a>
</p>

A **zero-dependency, open-source macOS native app and CLI** for enabling and managing **HiDPI (Retina) scaling** on external monitors (especially 2K / QHD 2560×1440 and ultrawide displays on Apple Silicon & Intel Macs).

Built purely with **Swift / SwiftUI / CoreGraphics** and **Python 3 stdlib** — no subscriptions, no closed-source helpers, no background daemons required to keep HiDPI active.

---

## Why?

<p align="center">
  <img src="docs/assets/before-after-comparison.png" alt="Before vs After HiDPI Comparison" width="100%" />
</p>

When connecting a 2K (2560×1440) or ultrawide external monitor to macOS:
- Native 1:1 resolution (`LoDPI`) makes text and UI elements physically small and thin/aliased.
- Lowering the resolution in System Settings without HiDPI stretches low-res frames across the panel, making everything blurry.

macOS natively supports **Display Overrides** (`/Library/Displays/Contents/Resources/Overrides/`), which unlock true **2× HiDPI supersampled scaling** (for example rendering a crisp `4096×2304` internal canvas scaled to `UI 2048×1152`, or `3424×1926` scaled to `UI 1712×963`). Once written, macOS maintains these HiDPI resolutions natively even if you quit or uninstall this app.

---

## Features

<p align="center">
  <img src="docs/assets/app-and-cli-overview.png" alt="Native GUI App and Zero-Dependency CLI Overview" width="100%" />
</p>

- **Native macOS Desktop App (`HiDPI Manager.app`)**
  - Live display inspector: model name, Vendor/Product ID, physical dimensions, active UI resolution, render canvas pixels, and HiDPI status badge.
  - **One-click quick presets** + **Pin current resolution** as your favorite preset.
  - **Fine-grained HiDPI slider** across all desktop-safe HiDPI modes.
  - **System Override generator**:
    - Built-in presets for `16:9`, `16:10`, `21:9`, `32:9`, plus optional **smooth step generation** (generates dozens of intermediate HiDPI steps for slider tuning) or **custom resolutions**.
    - Installs directly via native macOS administrator authorization dialog (no Terminal needed).
  - **Backup / Restore / Remove Override**: one-click backup, restore, or clean removal back to macOS defaults.
  - **Menu bar companion**: closing the window keeps a lightweight display icon in the top menu bar for instant switching.
  - **Launch at Login** toggle (native macOS `SMAppService`).
- **Zero-dependency Python 3 CLI (`cli/hidpi.py`)**
  - `status`, `list`, `set`, `generate`, `backup`, `restore`, `remove`, `inspect`.
  - Uses only Python 3 standard library + `ctypes` bindings to macOS `CoreGraphics` / `CoreFoundation`.

---

## Requirements

- macOS 14.0 (Sonoma) or newer for the SwiftUI App (Apple Silicon & Intel Universal Binary).
- macOS 12+ with built-in `python3` for the CLI.
- Building from source requires Xcode Command Line Tools (`xcode-select --install`).

---

## Quick Start

### Option 1: Download Prebuilt App (Releases)
1. Download `HiDPI-Manager-v1.0.0-universal.dmg` from [GitHub Releases](https://github.com/xyizhan/mac-hidpi-manager/releases).
2. Drag **HiDPI Manager.app** into `/Applications`.
3. Open **HiDPI Manager**. Because this open-source build is ad-hoc signed unless notarized by a maintainer, right-click → **Open** on first launch (or allow it in **System Settings → Privacy & Security**).

### Option 2: Build from Source
```bash
git clone https://github.com/xyizhan/mac-hidpi-manager.git
cd mac-hidpi-manager

# Build Universal Binary (arm64 + x86_64) into dist/HiDPI Manager.app
./scripts/build-app.sh --universal

# Optional: package a distributable DMG + SHA256 into dist/
./scripts/package-dmg.sh
```

### Option 3: Use the CLI Directly
```bash
# Inspect connected displays & HiDPI status
python3 cli/hidpi.py status

# List available desktop-safe HiDPI modes
python3 cli/hidpi.py list

# Switch resolution immediately (persisted by macOS)
python3 cli/hidpi.py set 2048x1152

# Generate & install native HiDPI Override for the connected external display
python3 cli/hidpi.py generate --smooth --install

# Backup / restore / inspect override plists
python3 cli/hidpi.py backup
python3 cli/hidpi.py restore --apply
python3 cli/hidpi.py inspect /Library/Displays/Contents/Resources/Overrides/DisplayVendorID-<hex>/DisplayProductID-<hex>
```

---

## How It Works

For each target HiDPI logical resolution `(W, H)`, macOS Apple Silicon recognizes the complete trio inside `scale-resolutions` of `/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-<hex>/DisplayProductID-<hex>`:

1. 8-byte big-endian `(W, H)`
2. 8-byte big-endian `(2*W, 2*H)`
3. 16-byte big-endian `(2*W, 2*H, 0x00000009, 0x00200000)`

Resolution switching uses public `CoreGraphics` APIs (`CGDisplayCopyAllDisplayModes`, `CGBeginDisplayConfiguration`, `CGConfigureDisplayWithDisplayMode`, `CGCompleteDisplayConfiguration`).

---

## Notes & Limitations

- After installing or removing a System Override plist, **reconnect your monitor or reboot macOS** for the OS to reload the display mode list.
- Fractional HiDPI supersampling on a 2K panel greatly improves UI sizing and font clarity compared to LoDPI, though physical pixel density still limits sharpness compared to a native 4K/5K Retina panel.
- If an HDMI connection defaults to washed-out `YCbCr Limited` color output, switching to a direct **USB-C to DisplayPort** cable is recommended for native `RGB Full`.
- Backups and generated plists are stored locally in:
  - App: `~/Library/Application Support/HiDPI Manager/`
  - CLI: `~/.config/mac-hidpi-manager/` (override via `MAC_HIDPI_HOME`)

---

## Development & Tests

```bash
# Run CLI unit tests
python3 -m unittest discover -s cli -v

# Build for current host architecture only (faster local iteration)
./scripts/build-app.sh
```

---

## License

[MIT](LICENSE)
