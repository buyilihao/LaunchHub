<p align="center">
  <img src="assets/banner.png" alt="LaunchHub — Bring your Launchpad back" width="100%" />
</p>

<h1 align="center">LaunchHub</h1>

<p align="center">
  <strong>Bring your Launchpad back in macOS 26+ — native, lightweight, free.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-26%2B-107EC3?style=flat-square" alt="macOS 26+" />
  <img src="https://img.shields.io/badge/SwiftUI_%2B_AppKit-Native-DF486A?style=flat-square" alt="SwiftUI + AppKit" />
  <img src="https://img.shields.io/badge/Dependencies-Zero-F08837?style=flat-square" alt="Zero Dependencies" />
  <img src="https://img.shields.io/badge/Version-0.1.0-4B9BFF?style=flat-square" alt="Version 0.1.0" />
  <img src="https://img.shields.io/badge/License-GPL--3.0-3DA639?style=flat-square" alt="GPL-3.0" />
</p>

<p align="center">
  <a href="README.md">简体中文</a>
</p>

---

## Introduction

**LaunchHub** is a native launcher built for macOS 26 and later with SwiftUI + AppKit and zero third-party runtime dependencies. It brings the familiar Launchpad experience back to your Mac — grid, folders, search, keyboard navigation, clean uninstall, and layout backup — fast and lightweight.

> This project is a derivative of the open-source project **Back2Launch** on GitHub. Sincere thanks to the original author (Spencer wong) for open-sourcing it.
> Original repository: https://github.com/digitalClone/back2launch

## Features

- **Summon & search**: trackpad pinch gesture, `F4`, custom global hotkey, hot corner, or menu bar; search by Chinese, Pinyin, initials, or custom aliases and press Return to launch.
- **Grid & folders**: Fullscreen launcher with paging or scrolling; drag to reorder, cross-page moves, per-folder paging, `⌘` multi-select, and in-place renaming.
- **One-click arrange**: Sorts by name with system apps first by default, with configurable system app/folder placement; automatic snapshot before arranging and one-step undo.
- **Clean uninstall**: Long-press or hold `Option` to enter uninstall mode, pick related files by category to move to Trash, and automatically clean up leftover Dock items.
- **Appearance & multi-display**: Customize rows/columns, icon size, and background depth (which drives wallpaper blur); Liquid Glass folders and search bar; hide the Dock; choose the summon target on multiple displays.
- **Backup & migration**: JSON layout export/import, plus importing legacy Launchpad layouts from the system's leftover database (or a manually chosen database file) to restore apps, folders, and pages.

## What's New

- One-click import of legacy Launchpad layouts, with automatic backup of the current layout.
- Liquid Glass folders and search bar; optional Dock hiding while the launcher is presented.
- Fullscreen-only and system-wallpaper-only for a cleaner, focused experience; simpler sort and menu options.
- More solid interactions: fixed rename focus loss and Dock icon re-click toggle; dragging freezes the current sort into a custom order.
- Renamed to **LaunchHub**; three macOS 27-style icons (Classic, Apps, Rocket) with automatic light/dark adaptation for Classic and Apps.

## Install & Run

### Requirements

- macOS 26 or later
- Apple Silicon (`arm64`)
- For building from source: Xcode with Swift 6.2+ toolchain; packaging also requires system Python 3, OpenSSL, and macOS packaging tools

### Build from Source

```sh
# One-time setup: create this machine's persistent self-signed identity
python3 -B scripts/release_builder/builder.py --root "$PWD" --action init-signing

# Build, generate icon assets, sign, and output dist/LaunchHub.app
bash scripts/build.sh
open dist/LaunchHub.app
```

The version is read from `config/release/version.json` (currently `0.1.0`).

### Security Note & First Launch

LaunchHub uses a **local persistent self-signed identity** — it is not signed with an Apple Developer ID or notarized. If macOS reports the app is damaged or cannot be opened, confirm the source is trusted, then click "Open Anyway" in System Settings → Privacy & Security, or remove the quarantine attribute:

```sh
sudo xattr -rd com.apple.quarantine /Applications/LaunchHub.app
```

- A fresh install registers login startup by default; approve it in System Settings → General → Login Items if prompted.
- Taking over the system `F4` key requires Accessibility permission; Finder "Show Info" requires Automation permission.
- The trackpad pinch gesture must be enabled in Settings → Behavior and requires Accessibility or Input Monitoring permission.

### Common Operations

| Action | How |
| --- | --- |
| Search | Type app name, Pinyin, initials, or alias |
| Keyboard navigation | Arrow keys to select, `Return` to open; `Esc` to cancel, clear search, or dismiss |
| Paging | Click page dots or use the scroll wheel |
| Trackpad pinch | After enabling four-finger pinch in Settings → Behavior, pinch inward with thumb and three fingers to open LaunchHub and outward to dismiss it |
| Multi-select & arrange | `⌘`-click to multi-select; drag to move or group; open "Arrange Layout…" from the main menu |
| Rename | Edit the icon or folder title in place (saves a display alias only, never renames files on disk) |
| Uninstall | Long-press an icon to enter uninstall mode, or hold `Option` to reveal uninstall badges; also available from the context menu |
| Import legacy layout | Settings → Backup → "Import Legacy Launchpad Layout…" |

## Data & Backup

Application data lives in `~/Library/Application Support/LaunchHub/`:

| File | Purpose |
| --- | --- |
| `layout.json` | App order, folders, aliases, and all settings (current layout format v4) |
| `layout.before-import.json` | Automatic snapshot before importing a layout |
| `layout.before-reorganize.json` | Automatic snapshot before one-click arrange |

JSON backups remain compatible with legacy v1/v2/v3 layouts and migrate automatically, converging old sort and background settings to the new defaults.

## Known Limitations

- Requires **macOS 26 or later**; fullscreen is the only display mode.
- Release builds are locally self-signed without Developer ID notarization; Gatekeeper may block the first launch (see the security note above).
- Uninstall does not escalate privileges; shared or name-only matched related files are unselected by default.
- Auto-update, membership, and device management are not implemented.

## Credits & License

- Thanks to the original author (Spencer wong) of the open-source project **Back2Launch** for sharing their work. This project is built on top of it; original repository: https://github.com/digitalClone/back2launch.
- Released under the [GPL-3.0](LICENSE) license.
