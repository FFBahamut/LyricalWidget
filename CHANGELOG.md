# Changelog

## v2.5.1 (macOS Hotfix Port)

Based on upstream [9headache/LyricalWidget](https://github.com/9headache/LyricalWidget) `v2.5.1` (`44460e6...v2.5.1`), adapted cleanly for macOS (Swift / AppKit / CoreAnimation).

### Ported (Core Logic)
- **Version metadata:** Updated `AppVersionInfo` (`2.5.1`, `v2.5.1`, `Version 2.5.1`), `Info.plist`, and `ReleaseNotesService` fallback notes while keeping `9headache` author attribution and repository links intact.
- **Presets data model (`WidgetPreset` / `WidgetState`):** Ported full snapshot capture, selective apply, `matches(_:)` comparison (ignoring widget/Vibe geometry), control-character stripping, 24-char truncation, case-insensitive deduplication, and 12-preset cap.
- **Settings schema & migration (`AppSettings` / `SettingsService`):** Added schema version `2` plus `hasCompletedOnboarding`, `dismissedFullscreenPill`, `dismissedVibeGpuNotice`, `dismissedFisheyeGameModeWarning`, `restoreVibeLayout`, `widgetFisheyeEnabled`, and `presets`, migrating `v2.5.0` settings JSON without clobbering existing bounds, `syncOffsetMs`, or `moonlightWordLeadMs`.
- **Gaming Mode 30 FPS cap:** Added `AppSettings.effectiveWidgetFps(fpsCap:gamingMode:)` clamping active widget rendering to 30 FPS when Gaming Mode is on while preserving the user's `60 FPS` setting.
- **Startup bounds & debounced layout/settings persistence:** Added multi-screen visibility checks (`placeWidgetOnConnectedDisplay`), debounced live-resize lyric wrapping (`scheduleLayoutRefresh`), and debounced settings flushes (`scheduleSettingsSave` / `flushSettingsSave`).

### Adapted (AppKit & CoreAnimation UI)
- **`MoonlightTint` & Moonlight Bloom album tinting:** Ported HSL color lifting from `VibePalette` into `MoonlightTint.swift`, integrated into `MoonlightBloomRenderer.setTint(_:)` (words, inner/outer glow, climax surge, and sparkles) without disrupting the monotonic playback clock or in-place late word-sync upgrades.
- **Transparent Midnight Bloom:** `usesMoonlightCard` now renders the obsidian `#050608` card only when `backgroundStyle == "Glass"`, allowing Moonlight Bloom words to float directly over the desktop on `Transparent`.
- **Presets toolbar & Menu Bar submenu:** Added user-only preset pills, active preset highlighting, two-click `✕`/`?` confirm delete, inline Save/Replace input in `MainOverlayWindow`, and a `Presets` submenu in `StatusBarService`, plus `applyPreset(_:)` synchronization and `restoreVibeLayout` handling in `FullscreenVibeWindow`.
- **Onboarding & Fullscreen discovery pill:** Added AppKit `OnboardingWindow` for first-run/upgraded onboarding (`Got it, thanks` / `Not required`), clickable `github.com/9headache/LyricalWidget` attribution in `WelcomeWindow` and Menu Bar About, and an unlock-toolbar Vibe Mode discovery pill.
- **Vibe GPU performance notice:** Adapted dismissible GPU acceleration notice card in `FullscreenVibeWindow` with `0.7s` entry delay, hover-aware `12s` auto-fade, and persistent `Don't show again`.
- **Idle Clock minute optimization:** Skips redundant per-frame date formatting and digit passes when the minute has not changed and no digit slot is rolling.

### Skipped (Windows-Only)
- `Rendering/WidgetFisheyeEffect.cs`, `Shaders/WidgetFisheye.fx`, `Shaders/WidgetFisheye.ps`, `MainWindow.Fisheye.cs`: Windows WPF DX9 HLSL pixel shader effect (`FisheyeLens` on macOS already uses CoreImage `CIBumpDistortion` for Vibe Mode; desktop widget HLSL shader skipped).
- `Rendering/BakedImage.cs`: WPF `DrawingVisual`/`RenderTargetBitmap` CPU software rasterizer (macOS CoreGraphics `CGImage` + CoreAnimation layers are already pre-baked and GPU-composited).
- `MainWindow.Performance.cs`, `MainWindow.Responsiveness.cs`, `MainWindow.DragOutline.cs`, `Services/DragOutline.cs`, `MainWindow.Snapping.cs`: Win32 `HWND` drag outline overlay, `WM_ENTERSIZEMOVE`/`WM_EXITSIZEMOVE` hooks, and WPF `DispatcherTimer`/`ProcessRenderMode` boilerplate (`MainOverlayWindow.swift` uses AppKit resize debouncing and Cocoa frame handling directly).
- `LyricalWidget.csproj`, `MainWindow.xaml`, `FullscreenVibeWindow.xaml`, `OnboardingWindow.xaml`, `FullscreenVibeWindow.Presets.cs` (XAML event glue): Windows `.NET 10` WPF project & XAML definitions.
- `Services/TrayIconService.cs`: Windows Forms `NotifyIcon` tray wrapper (equivalent presets & links adapted in `StatusBarService.swift`).
