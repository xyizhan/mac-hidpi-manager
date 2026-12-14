# Contributing to mac-hidpi-manager

Thank you for your interest in contributing!

## Project Layout

- `app/Sources/DisplayEngine.swift` — Pure native macOS CoreGraphics + Display Override engine.
- `app/Sources/AppViews.swift` — SwiftUI main window, menu bar status item, and app lifecycle.
- `app/make_icon.swift` — Programmatic macOS `.icns` icon generator.
- `cli/hidpi.py` — Zero-dependency Python 3 CLI.
- `cli/test_hidpi.py` — Python `unittest` suite.
- `scripts/build-app.sh` — Builds `dist/HiDPI Manager.app` (host arch or `--universal`).
- `scripts/package-dmg.sh` — Packages `dist/HiDPI-Manager-*.dmg` and `.sha256`.

## Guidelines

1. Keep the project **zero third-party runtime dependencies** (Apple system frameworks and Python 3 standard library only).
2. Never hardcode personal paths, usernames, or machine-specific display IDs.
3. Run tests and verify a clean build before opening a pull request:
   ```bash
   python3 -m unittest discover -s cli -v
   ./scripts/build-app.sh --universal
   ```
