<div align="center">

<img src="Resources/app_icon.png" width="84" alt="LyricalWidget macOS Icon" />

# LyricalWidget for macOS

**An unofficial native Swift / AppKit macOS port of LyricalWidget — a lightweight desktop lyrics overlay and fullscreen music visualizer for Spotify, Apple Music, and supported browsers.**

![Platform](https://img.shields.io/badge/macOS-14.0%2B-A1A1AA?style=for-the-badge&logo=apple&logoColor=E4E4E7&labelColor=0E1016)
![Swift](https://img.shields.io/badge/Swift-AppKit%20%2F%20CoreAnimation-A1A1AA?style=for-the-badge&logo=swift&logoColor=E4E4E7&labelColor=0E1016)
![Version](https://img.shields.io/badge/Version-v2.5.1-E4E4E7?style=for-the-badge&labelColor=0E1016)

> **Attribution & License Notice:** This repository is an **unofficial macOS port**. The original Windows WPF app is created by **Rishabh Verma (`9headache`)** — [**Original GitHub Repository**](https://github.com/9headache/LyricalWidget) · [**Original Project Website**](https://9headache.github.io/LyricalWidget/). Both the original software and this port are shared for personal, educational, and **non-commercial use only**; see [LICENSE](LICENSE).

</div>

---

## Repository Guide

**What you download:** this repository contains the app's source code—not a prebuilt `.app` bundle—including 37 Swift source files, app resources, a build script, and a macOS verification suite. Feature folders such as `App/`, `Audio/`, `Lyrics/`, and `Rendering/` are visible directly at the repository root. The inventory below names every source file and explains what it is for, so you can inspect the project from this page without opening every folder. Build instructions are further down.

```text
LyricalWidget/
├── App/                              # App startup, settings, version, and presets
├── Audio/                            # System-volume and audio-reactive services
├── Lyrics/                           # Lyrics models, parser, formatter, lookup/cache
├── Media/                            # Player metadata, artwork, palette extraction
├── Rendering/                        # Widget/Vibe Mode renderers and animation
├── Services/                         # Menu bar, hotkeys, startup, updates, utilities
├── UI/                               # AppKit windows and overlay controllers
├── Resources/                        # Info.plist and app/menu-bar icons
├── Tests/                            # macOS verification/regression checks
├── docs/                             # Improvement ideas and contributor-facing notes
├── build.sh                          # Builds and ad-hoc signs LyricalWidget.app
├── test.sh                           # Compiles and runs the verification suite
├── CHANGELOG.md                      # Port and release history
├── LICENSE                           # License and use terms
└── README.md                         # This project guide
```

### Where to look

| Area | Files | What lives there |
| --- | --- | --- |
| App | `App/AppPaths.swift`, `App/AppSettings.swift`, `App/AppVersionInfo.swift`, `App/WidgetPreset.swift` | App data, settings, version metadata, and saved presets |
| Audio | `Audio/AudioBeatService.swift`, `Audio/SystemVolumeService.swift` | Optional system-audio sampling and beat-reactive state |
| Lyrics | `Lyrics/CodeLyricFormatter.swift`, `Lyrics/LrcParser.swift`, `Lyrics/LyricModels.swift`, `Lyrics/LyricsWaterfallService.swift` | Lyric data/parsing, code-style rendering input, provider lookup, and cache |
| Media | `Media/ColorExtractor.swift`, `Media/HighResArtworkService.swift`, `Media/MacMediaService.swift` | Player metadata, high-resolution cover art, and artwork palette extraction |
| Rendering | `Rendering/FisheyeLens.swift`, `Rendering/FluidLyricEngine.swift`, `Rendering/KineticLiveCodeRenderer.swift`, `Rendering/KineticSpotlightFogRenderer.swift`, `Rendering/MoonlightBloomRenderer.swift`, `Rendering/MoonlightTint.swift`, `Rendering/SpringDamper.swift` | Widget/Vibe Mode drawing, animation, palette tinting, and lens effects |
| Services | `Services/HotkeyService.swift`, `Services/MetadataCleaner.swift`, `Services/MonitorService.swift`, `Services/ReleaseNotesService.swift`, `Services/StartupService.swift`, `Services/StatusBarService.swift`, `Services/UpdateService.swift` | Menu-bar behavior, shortcuts, display/startup utilities, update and release-note handling |
| UI | `UI/AppDialogWindow.swift`, `UI/BugReportWindow.swift`, `UI/FullscreenVibeWindow.swift`, `UI/KineticController.swift`, `UI/MainOverlayWindow.swift`, `UI/OnboardingWindow.swift`, `UI/UpdatePromptWindow.swift`, `UI/WelcomeWindow.swift`, `UI/WhatsNewWindow.swift` | AppKit windows, overlay interaction, onboarding, and visualizer presentation |
| App entry | `App/main.swift` | AppDelegate, launch flow, and service wiring |
| Resources | `Resources/Info.plist`, `Resources/AppIcon.icns`, `Resources/app_icon.png`, `Resources/tray_icon.png` | Bundle configuration and app/menu-bar artwork |
| Tests | `Tests/VerifyMacPort.swift` | Existing macOS behavior and rendering regression checks |

The verification checks currently live in one larger file; `test.sh` compiles the app’s supporting Swift files without `App/main.swift`, since the test runner provides its own entry point. See [improvement ideas](docs/IMPROVEMENTS.md) for possible next steps, including splitting that suite into focused test groups.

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
bash build.sh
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

Run the regression checks independently of the app-bundle build:

```bash
bash test.sh
```

The script compiles the supporting Swift files (excluding the app’s `@main` entry point), runs `Tests/VerifyMacPort.swift`, and removes its temporary executable when finished. It requires macOS and Xcode Command Line Tools.

Debug sync HUD:
```bash
./LyricalWidget.app/Contents/MacOS/LyricalWidget --debug-sync
```

See [CHANGELOG.md](CHANGELOG.md) for v2.5.1 macOS port details.

---

## Credits & License

* **Original Windows Application:** Rishabh Verma (`9headache`) — [**github.com/9headache/LyricalWidget**](https://github.com/9headache/LyricalWidget) · [**9headache.github.io/LyricalWidget**](https://9headache.github.io/LyricalWidget/)
* **License:** Personal, educational, and non-commercial use only under the terms in [LICENSE](LICENSE).
