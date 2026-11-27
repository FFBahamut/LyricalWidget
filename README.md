<div align="center">

<img src="LyricalWidgetMac/Resources/app_icon.png" width="84" alt="LyricalWidget macOS Icon" />

# LyricalWidget for macOS

**An unofficial native Swift / AppKit macOS port of LyricalWidget — a lightweight desktop lyrics overlay and fullscreen music visualizer for Spotify, Apple Music, and supported browsers.**

![Platform](https://img.shields.io/badge/macOS-14.0%2B-A1A1AA?style=for-the-badge&logo=apple&logoColor=E4E4E7&labelColor=0E1016)
![Swift](https://img.shields.io/badge/Swift-AppKit%20%2F%20CoreAnimation-A1A1AA?style=for-the-badge&logo=swift&logoColor=E4E4E7&labelColor=0E1016)
![Version](https://img.shields.io/badge/Version-v2.5.1-E4E4E7?style=for-the-badge&labelColor=0E1016)

> **Attribution & License Notice:** This repository is an **unofficial macOS port**. The original Windows WPF app is created by **Rishabh Verma (`9headache`)** — [**Original GitHub Repository**](https://github.com/9headache/LyricalWidget) · [**Original Project Website**](https://9headache.github.io/LyricalWidget/). Both the original software and this port are shared for personal, educational, and **non-commercial use only**; see [LICENSE](LICENSE).

</div>

---

## Features (macOS Port)

* **Native media sync:** Reads current track metadata and playback position from **Spotify**, **Apple Music**, and supported browsers with monotonic clock interpolation for low-drift lyric timing.
* **Browser media behavior:** Choose `Idle Clock`, `YouTube Lyrics + Clock Fallback`, or `Always Show Player` from the Menu Bar (`♪`) icon.
* **Desktop widget modes & themes:** Switch between **Lyrics Only**, **Album Art + Lyrics**, and **Album Only**, styled with **Midnight Bloom** (`Moonlight Bloom` + optional Retina **Fisheye** lens), **Glassify**, or **Transparent**, plus **Theme Lyrics** album-palette color tinting.
* **Quick-access toolbar & presets:** Unlock the overlay (`⌥ + L`) to drag, resize live (with layout hold during drag), resize album art (`36px`–`180px`, `150px` default) via slider or presets, toggle Gaming Mode / Eco `30 FPS`, and save up to 12 custom widget presets.
* **Click-through Gaming Lock & performance:** Lock for click-through overlays (`⌥ + L`), hide/show instantly (`⌥ + H`), enable **Gaming Mode** (`30 FPS` cap), or pause into the **Ambient Idle Clock** (`rests` between minutes when idle).
* **Fullscreen & Windowed Vibe Mode (`⌥ + F`):** Borderless/fullscreen visualizer (`Cmd + Ctrl + F` fullscreen, `Esc` exit) with display picker, **Moonlight Bloom** (with optional GPU **Fisheye** lens), **Live Code**, **Spotlight Fog**, **Editorial**, **Poster**, **Split Mode** (`K`), **Ambient Idle**, and a dismissible GPU performance notice.
* **Audio-reactive glow:** Optional CoreAudio system audio tap samples local beat energy to drive album border glow and Vibe Mode animations.
* **1200×1200 artwork & 30-day lyrics cache:** Queries **LRCLIB** and **NetEase** (word-level synced lyrics when available) in parallel, caches locally on disk, and supports live per-song timing nudges (`⌥ + [` / `⌥ + ]`) plus an optional `--debug-sync` HUD flag.
* **Menu Bar utilities:** Includes **Launch at Login** (`LaunchAgent`), **What's New**, **Quick Guide**, **About LyricalWidget**, lyrics cache cleanup, and GitHub Releases update checking.

---

## Build & Run from Source

### Requirements
* macOS 14.0 (Sonoma) or later
* Xcode Command Line Tools (`swiftc` and macOS SDK)

### Build the App Bundle
```bash
git clone https://github.com/FFBahamut/LyricalWidget.git
cd LyricalWidget
bash LyricalWidgetMac/build.sh
open LyricalWidget.app
```

> **First-Launch Note (Unsigned App):** Local builds are ad-hoc signed rather than notarized with an Apple Developer ID. If macOS displays *"LyricalWidget cannot be opened because the developer cannot be verified"* or blocks launch on first open:
> 1. Right-click (or Control-click) **`LyricalWidget.app`** in Finder and choose **Open**, then click **Open**; **or**
> 2. Open **System Settings → Privacy & Security → Open Anyway**.
> 3. If you downloaded an archive from GitHub and macOS quarantined it, you can also clear quarantine from the repo folder with `xattr -cr LyricalWidget.app` before opening.

### macOS Permissions
* **Automation (`Spotify` / `Music` / browser):** Prompted by macOS so LyricalWidget can read the active track, playback timestamp, and media controls.
* **System Audio Recording (optional):** Prompted only if you use audio-reactive glow / beat-synced Vibe Mode effects.

---

## Running the Verification Suite

```bash
bash LyricalWidgetMac/build.sh
cd LyricalWidgetMac
swiftc -O -framework AppKit -framework QuartzCore -framework CoreGraphics -framework CoreImage -framework CoreText -framework CoreAudio -framework AudioToolbox -framework Carbon -framework CryptoKit \
  Sources/App/*.swift Sources/Services/*.swift Sources/Lyrics/*.swift Sources/Media/*.swift Sources/Audio/*.swift Sources/Rendering/*.swift Sources/UI/*.swift Tests/VerifyMacPort.swift \
  -o /tmp/verify_mac_port
/tmp/verify_mac_port
```

Debug sync HUD:
```bash
./LyricalWidget.app/Contents/MacOS/LyricalWidget --debug-sync
```

See [CHANGELOG.md](CHANGELOG.md) for v2.5.1 macOS port details.

---

## Credits & License

* **Original Windows Application:** Rishabh Verma (`9headache`) — [**github.com/9headache/LyricalWidget**](https://github.com/9headache/LyricalWidget) · [**9headache.github.io/LyricalWidget**](https://9headache.github.io/LyricalWidget/)
* **License:** Personal, educational, and non-commercial use only under the terms in [LICENSE](LICENSE).
