import Foundation

/// How media playing in a web browser (YouTube etc.) is treated.
enum BrowserMediaBehavior: Int, Codable {
    case youTubeLyricsWithClockFallback = 0
    case showClock = 1
    case alwaysShowPlayer = 2
}

/// Screen rectangle of the Vibe window when it is neither maximized nor fullscreen (top-down virtual coordinates).
struct VibeWindowBounds: Codable, Equatable {
    var left: Double
    var top: Double
    var width: Double
    var height: Double
}

final class AppSettings: Codable, @unchecked Sendable {
    static let currentSchemaVersion = 2
    static let moonlightBloomStyle = "Moonlight Bloom"
    static let defaultAlbumArtSize: Double = 150.0
    static let minAlbumArtSize: Double = 36.0
    static let maxAlbumArtSize: Double = 180.0

    var settingsVersion: Int = AppSettings.currentSchemaVersion
    var left: Double = 100
    var top: Double = 100
    var width: Double = 640
    var height: Double = 280
    var isLocked: Bool = false
    var isHidden: Bool = false
    var opacity: Double = 0.95

    // Display & Styling
    var displayMode: String = "AlbumAndLyrics" // "LyricsOnly", "AlbumAndLyrics", "AlbumOnly"
    var backgroundStyle: String = "Glass" // "Transparent", "Glass"
    var lyricAlignment: String = "Center" // "Center", "Left"
    var visibleLinesMode: String = "Auto" // "Auto", "2", "3", "5"
    var animationStyle: String = "Fluid Wave"
    var themeColoredLyrics: Bool = true

    var isMoonlightBloom: Bool {
        animationStyle == Self.moonlightBloomStyle
    }

    var fontSize: Double = 22.0
    var syncOffsetMs: Int = 150
    var moonlightWordLeadMs: Double = 60.0
    var autoHideWhenPaused: Bool = false
    var browserMediaBehavior: BrowserMediaBehavior = .youTubeLyricsWithClockFallback
    var widgetAlbumArtSize: Double = AppSettings.defaultAlbumArtSize
    var showTrackSwitchBanner: Bool = true

    // Performance & Gaming Mode
    var gamingMode: Bool = false // CoreAnimation is GPU-accelerated on macOS; toggle disables extra glow/liquid shaders
    var fpsCap: Int = 60 // 60 or 30 (Eco Cap)

    // Startup & Onboarding
    var hasSeenWelcome: Bool = false
    var hasCompletedOnboarding: Bool = false
    var dismissedFullscreenPill: Bool = false
    var dismissedVibeGpuNotice: Bool = false
    var dismissedFisheyeGameModeWarning: Bool = false
    var lastSeenVersion: String?
    var hasCustomPosition: Bool = false

    // UX Features
    var showSubLines: Bool = true
    var showIdleClock: Bool = false
    var audioReactiveGlow: Bool = true

    // Fullscreen Vibe & Kinetic Typography
    var fullscreenLayoutMode: String = "Split" // "Split", "Kinetic"
    var restoreVibeLayout: Bool = false // A preset chose the layout; otherwise Vibe follows normal entry
    var fullscreenKineticVibe: String = "Auto" // "Auto", "Calm", "Rap", "Pop"
    var fullscreenKineticPreset: String = "MoonlightBloom" // "MoonlightBloom", "LiveCode", "Editorial", "Poster", "SpotlightFog"
    var showKineticPacingPill: Bool = true
    var moonlightFisheyeEnabled: Bool = false
    var widgetFisheyeEnabled: Bool = false
    var vibeWindowBounds: VibeWindowBounds?
    var vibeWindowState: String = "Normal" // "Normal", "Maximized"
    var vibeIsFullscreen: Bool = false
    var preferredVibeMonitor: String?
    var spotlightBackdropMode: String = "HdArtwork" // "HdArtwork", "FluidColor"
    var fullscreenKineticIcons: Bool = true
    var posterDimMode: Bool = true

    var presets: [WidgetPreset] = []

    /// Gaming Mode caps effective widget render rate at 30 FPS without clobbering the user's saved `fpsCap`.
    static func effectiveWidgetFps(fpsCap: Int, gamingMode: Bool) -> Int {
        let base = fpsCap <= 30 ? 30 : 60
        return gamingMode ? min(base, 30) : base
    }

    static func normalizeAnimationStyle(_ style: String?) -> String {
        if let s = style, s.caseInsensitiveCompare(moonlightBloomStyle) == .orderedSame {
            return moonlightBloomStyle
        }
        return "Fluid Wave"
    }

    static func clampAlbumArtSize(_ size: Double) -> Double {
        guard size.isFinite else { return defaultAlbumArtSize }
        return min(maxAlbumArtSize, max(minAlbumArtSize, size))
    }

    static func normalizeKineticPreset(_ val: String?) -> String {
        guard let val else { return "MoonlightBloom" }
        if val.caseInsensitiveCompare("Poster") == .orderedSame { return "Poster" }
        if val.caseInsensitiveCompare("SpotlightFog") == .orderedSame { return "SpotlightFog" }
        if val.caseInsensitiveCompare("LiveCode") == .orderedSame { return "LiveCode" }
        if val.caseInsensitiveCompare("Editorial") == .orderedSame { return "Editorial" }
        return "MoonlightBloom"
    }

    enum CodingKeys: String, CodingKey {
        case settingsVersion
        case left, top, width, height, isLocked, isHidden, opacity
        case displayMode, backgroundStyle, lyricAlignment, visibleLinesMode, animationStyle
        case themeColoredLyrics, fontSize, syncOffsetMs, moonlightWordLeadMs, autoHideWhenPaused
        case browserMediaBehavior, widgetAlbumArtSize, showTrackSwitchBanner
        case gamingMode, fpsCap, hasSeenWelcome, hasCompletedOnboarding
        case dismissedFullscreenPill, dismissedVibeGpuNotice, dismissedFisheyeGameModeWarning
        case lastSeenVersion, hasCustomPosition
        case showSubLines, showIdleClock, audioReactiveGlow
        case fullscreenLayoutMode, restoreVibeLayout, fullscreenKineticVibe, fullscreenKineticPreset
        case showKineticPacingPill, moonlightFisheyeEnabled, widgetFisheyeEnabled
        case vibeWindowBounds, vibeWindowState, vibeIsFullscreen, preferredVibeMonitor
        case spotlightBackdropMode, fullscreenKineticIcons, posterDimMode
        case presets
        // Legacy compatibility keys
        case lyricAnimationStyle, animationIntensity
        case idleClockEnabled, audioReactiveEnabled, kineticStyleOverride, kineticPreset
    }

    init() {}

    required init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try c.decodeIfPresent(Int.self, forKey: .settingsVersion)
        left = try c.decodeIfPresent(Double.self, forKey: .left) ?? 100
        top = try c.decodeIfPresent(Double.self, forKey: .top) ?? 100
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 640
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 280
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        isHidden = try c.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.95

        displayMode = try c.decodeIfPresent(String.self, forKey: .displayMode) ?? "AlbumAndLyrics"
        backgroundStyle = try c.decodeIfPresent(String.self, forKey: .backgroundStyle) ?? "Glass"
        lyricAlignment = try c.decodeIfPresent(String.self, forKey: .lyricAlignment) ?? "Center"
        visibleLinesMode = try c.decodeIfPresent(String.self, forKey: .visibleLinesMode) ?? "Auto"
        let rawAnim = try c.decodeIfPresent(String.self, forKey: .animationStyle)
            ?? (try c.decodeIfPresent(String.self, forKey: .lyricAnimationStyle))
            ?? (try c.decodeIfPresent(String.self, forKey: .animationIntensity))
        animationStyle = Self.normalizeAnimationStyle(rawAnim)
        themeColoredLyrics = try c.decodeIfPresent(Bool.self, forKey: .themeColoredLyrics) ?? true

        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 22.0
        syncOffsetMs = try c.decodeIfPresent(Int.self, forKey: .syncOffsetMs) ?? 150
        moonlightWordLeadMs = try c.decodeIfPresent(Double.self, forKey: .moonlightWordLeadMs) ?? 60.0
        autoHideWhenPaused = try c.decodeIfPresent(Bool.self, forKey: .autoHideWhenPaused) ?? false
        if let rawBehavior = try c.decodeIfPresent(Int.self, forKey: .browserMediaBehavior),
           let parsed = BrowserMediaBehavior(rawValue: rawBehavior) {
            browserMediaBehavior = parsed
        } else {
            browserMediaBehavior = .youTubeLyricsWithClockFallback
        }
        widgetAlbumArtSize = Self.clampAlbumArtSize(
            try c.decodeIfPresent(Double.self, forKey: .widgetAlbumArtSize) ?? Self.defaultAlbumArtSize
        )
        showTrackSwitchBanner = try c.decodeIfPresent(Bool.self, forKey: .showTrackSwitchBanner) ?? true

        gamingMode = try c.decodeIfPresent(Bool.self, forKey: .gamingMode) ?? false
        fpsCap = try c.decodeIfPresent(Int.self, forKey: .fpsCap) ?? 60

        hasSeenWelcome = try c.decodeIfPresent(Bool.self, forKey: .hasSeenWelcome) ?? false
        hasCompletedOnboarding = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? false
        dismissedFullscreenPill = try c.decodeIfPresent(Bool.self, forKey: .dismissedFullscreenPill) ?? false
        dismissedVibeGpuNotice = try c.decodeIfPresent(Bool.self, forKey: .dismissedVibeGpuNotice) ?? false
        dismissedFisheyeGameModeWarning = try c.decodeIfPresent(Bool.self, forKey: .dismissedFisheyeGameModeWarning) ?? false
        lastSeenVersion = try c.decodeIfPresent(String.self, forKey: .lastSeenVersion)
        hasCustomPosition = try c.decodeIfPresent(Bool.self, forKey: .hasCustomPosition) ?? false

        showSubLines = try c.decodeIfPresent(Bool.self, forKey: .showSubLines) ?? true
        showIdleClock = try c.decodeIfPresent(Bool.self, forKey: .showIdleClock)
            ?? (try c.decodeIfPresent(Bool.self, forKey: .idleClockEnabled))
            ?? false
        audioReactiveGlow = try c.decodeIfPresent(Bool.self, forKey: .audioReactiveGlow)
            ?? (try c.decodeIfPresent(Bool.self, forKey: .audioReactiveEnabled))
            ?? true

        fullscreenLayoutMode = try c.decodeIfPresent(String.self, forKey: .fullscreenLayoutMode) ?? "Split"
        restoreVibeLayout = try c.decodeIfPresent(Bool.self, forKey: .restoreVibeLayout) ?? false
        fullscreenKineticVibe = try c.decodeIfPresent(String.self, forKey: .fullscreenKineticVibe)
            ?? (try c.decodeIfPresent(String.self, forKey: .kineticStyleOverride))
            ?? "Auto"
        let rawPreset = try c.decodeIfPresent(String.self, forKey: .fullscreenKineticPreset)
            ?? (try c.decodeIfPresent(String.self, forKey: .kineticPreset))
        fullscreenKineticPreset = Self.normalizeKineticPreset(rawPreset)
        showKineticPacingPill = try c.decodeIfPresent(Bool.self, forKey: .showKineticPacingPill) ?? true
        moonlightFisheyeEnabled = try c.decodeIfPresent(Bool.self, forKey: .moonlightFisheyeEnabled) ?? false
        widgetFisheyeEnabled = try c.decodeIfPresent(Bool.self, forKey: .widgetFisheyeEnabled) ?? false
        vibeWindowBounds = try c.decodeIfPresent(VibeWindowBounds.self, forKey: .vibeWindowBounds)
        vibeWindowState = try c.decodeIfPresent(String.self, forKey: .vibeWindowState) ?? "Normal"
        vibeIsFullscreen = try c.decodeIfPresent(Bool.self, forKey: .vibeIsFullscreen) ?? false
        preferredVibeMonitor = try c.decodeIfPresent(String.self, forKey: .preferredVibeMonitor)
        spotlightBackdropMode = try c.decodeIfPresent(String.self, forKey: .spotlightBackdropMode) ?? "HdArtwork"
        fullscreenKineticIcons = try c.decodeIfPresent(Bool.self, forKey: .fullscreenKineticIcons) ?? true
        posterDimMode = try c.decodeIfPresent(Bool.self, forKey: .posterDimMode) ?? true
        presets = (try c.decodeIfPresent([WidgetPreset].self, forKey: .presets)) ?? []

        // Migrate v2.5.0 (schema-less) or earlier payloads forward while preserving all existing user values & timing offsets.
        if (decodedVersion ?? 1) < Self.currentSchemaVersion {
            restoreVibeLayout = false
        }
        settingsVersion = Self.currentSchemaVersion

        sanitize()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(settingsVersion, forKey: .settingsVersion)
        try c.encode(left, forKey: .left)
        try c.encode(top, forKey: .top)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(isLocked, forKey: .isLocked)
        try c.encode(isHidden, forKey: .isHidden)
        try c.encode(opacity, forKey: .opacity)
        try c.encode(displayMode, forKey: .displayMode)
        try c.encode(backgroundStyle, forKey: .backgroundStyle)
        try c.encode(lyricAlignment, forKey: .lyricAlignment)
        try c.encode(visibleLinesMode, forKey: .visibleLinesMode)
        try c.encode(animationStyle, forKey: .animationStyle)
        try c.encode(themeColoredLyrics, forKey: .themeColoredLyrics)
        try c.encode(fontSize, forKey: .fontSize)
        try c.encode(syncOffsetMs, forKey: .syncOffsetMs)
        try c.encode(moonlightWordLeadMs, forKey: .moonlightWordLeadMs)
        try c.encode(autoHideWhenPaused, forKey: .autoHideWhenPaused)
        try c.encode(browserMediaBehavior.rawValue, forKey: .browserMediaBehavior)
        try c.encode(widgetAlbumArtSize, forKey: .widgetAlbumArtSize)
        try c.encode(showTrackSwitchBanner, forKey: .showTrackSwitchBanner)
        try c.encode(gamingMode, forKey: .gamingMode)
        try c.encode(fpsCap, forKey: .fpsCap)
        try c.encode(hasSeenWelcome, forKey: .hasSeenWelcome)
        try c.encode(hasCompletedOnboarding, forKey: .hasCompletedOnboarding)
        try c.encode(dismissedFullscreenPill, forKey: .dismissedFullscreenPill)
        try c.encode(dismissedVibeGpuNotice, forKey: .dismissedVibeGpuNotice)
        try c.encode(dismissedFisheyeGameModeWarning, forKey: .dismissedFisheyeGameModeWarning)
        try c.encodeIfPresent(lastSeenVersion, forKey: .lastSeenVersion)
        try c.encode(hasCustomPosition, forKey: .hasCustomPosition)
        try c.encode(showSubLines, forKey: .showSubLines)
        try c.encode(showIdleClock, forKey: .showIdleClock)
        try c.encode(audioReactiveGlow, forKey: .audioReactiveGlow)
        try c.encode(fullscreenLayoutMode, forKey: .fullscreenLayoutMode)
        try c.encode(restoreVibeLayout, forKey: .restoreVibeLayout)
        try c.encode(fullscreenKineticVibe, forKey: .fullscreenKineticVibe)
        try c.encode(fullscreenKineticPreset, forKey: .fullscreenKineticPreset)
        try c.encode(showKineticPacingPill, forKey: .showKineticPacingPill)
        try c.encode(moonlightFisheyeEnabled, forKey: .moonlightFisheyeEnabled)
        try c.encode(widgetFisheyeEnabled, forKey: .widgetFisheyeEnabled)
        try c.encodeIfPresent(vibeWindowBounds, forKey: .vibeWindowBounds)
        try c.encode(vibeWindowState, forKey: .vibeWindowState)
        try c.encode(vibeIsFullscreen, forKey: .vibeIsFullscreen)
        try c.encodeIfPresent(preferredVibeMonitor, forKey: .preferredVibeMonitor)
        try c.encode(spotlightBackdropMode, forKey: .spotlightBackdropMode)
        try c.encode(fullscreenKineticIcons, forKey: .fullscreenKineticIcons)
        try c.encode(posterDimMode, forKey: .posterDimMode)
        try c.encode(presets, forKey: .presets)
    }

    func sanitize() {
        if width < 260 { width = 640 }
        if height < 140 { height = 280 }
        if fontSize < 14 || fontSize > 36 { fontSize = 22.0 }
        if opacity < 0.2 || opacity > 1.0 { opacity = 0.95 }
        if syncOffsetMs < -500 || syncOffsetMs > 500 { syncOffsetMs = 0 }
        if moonlightWordLeadMs < 0 || moonlightWordLeadMs > 300 { moonlightWordLeadMs = 60.0 }
        if displayMode.trimmingCharacters(in: .whitespaces).isEmpty { displayMode = "AlbumAndLyrics" }
        if backgroundStyle.trimmingCharacters(in: .whitespaces).isEmpty { backgroundStyle = "Glass" }
        if lyricAlignment.trimmingCharacters(in: .whitespaces).isEmpty { lyricAlignment = "Center" }
        animationStyle = Self.normalizeAnimationStyle(animationStyle)
        widgetAlbumArtSize = Self.clampAlbumArtSize(widgetAlbumArtSize)
        if fpsCap != 30 && fpsCap != 60 { fpsCap = 60 }
        if fullscreenLayoutMode != "Kinetic" { fullscreenLayoutMode = "Split" }
        if fullscreenKineticVibe.trimmingCharacters(in: .whitespaces).isEmpty { fullscreenKineticVibe = "Auto" }
        fullscreenKineticPreset = Self.normalizeKineticPreset(fullscreenKineticPreset)
        if vibeWindowState != "Maximized" { vibeWindowState = "Normal" }
        if spotlightBackdropMode != "FluidColor" { spotlightBackdropMode = "HdArtwork" }
        presets = WidgetPreset.clean(presets)
    }
}

enum SettingsService {
    private static let lock = NSLock()

    static func load(from url: URL = AppPaths.settingsFileURL) -> AppSettings {
        lock.lock()
        defer { lock.unlock() }

        guard FileManager.default.fileExists(atPath: url.path) else {
            return AppSettings()
        }

        do {
            let data = try Data(contentsOf: url)
            return try decodeAndMigrate(data: data)
        } catch {
            return AppSettings()
        }
    }

    static func decodeAndMigrate(data: Data) throws -> AppSettings {
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        decoded.sanitize()
        return decoded
    }

    static func save(_ settings: AppSettings, to url: URL = AppPaths.settingsFileURL) {
        lock.lock()
        defer { lock.unlock() }

        let dir = url.deletingLastPathComponent()
        do {
            if !FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            let tmpURL = url.appendingPathExtension("tmp")
            try data.write(to: tmpURL, options: .atomic)
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tmpURL)
            } else {
                try FileManager.default.moveItem(at: tmpURL, to: url)
            }
        } catch {
            // Silently ignore transient write failures
        }
    }
}
