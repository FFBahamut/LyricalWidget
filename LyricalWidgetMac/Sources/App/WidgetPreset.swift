import Foundation

/// A snapshot of how the widget and Vibe window look and behave. A nil property leaves that setting unchanged.
struct WidgetState: Codable, Equatable {
    var displayMode: String?
    var backgroundStyle: String?
    var animationStyle: String?
    var lyricAlignment: String?
    var visibleLinesMode: String?
    var themeColoredLyrics: Bool?
    var fontSize: Double?
    var opacity: Double?
    var syncOffsetMs: Int?
    var moonlightWordLeadMs: Double?
    var albumArtSize: Double?
    var gamingMode: Bool?
    var fpsCap: Int?
    var showTrackSwitchBanner: Bool?
    var autoHideWhenPaused: Bool?
    var showIdleClock: Bool?
    var showSubLines: Bool?
    var audioReactiveGlow: Bool?
    var showKineticPacingPill: Bool?
    var widgetFisheye: Bool?
    var widgetLeft: Double?
    var widgetTop: Double?
    var widgetWidth: Double?
    var widgetHeight: Double?
    var browserMedia: BrowserMediaBehavior?

    var vibeLayoutMode: String?
    var vibeKineticVibe: String?
    var vibeKineticPreset: String?
    var vibeFisheye: Bool?
    var vibeSpotlightBackdrop: String?
    var vibePosterDim: Bool?
    var vibeFullscreen: Bool?
    var vibeWindowState: String?
    var vibeMonitor: String?
    var vibeBounds: VibeWindowBounds?

    static func capture(_ s: AppSettings) -> WidgetState {
        WidgetState(
            displayMode: s.displayMode,
            backgroundStyle: s.backgroundStyle,
            animationStyle: s.animationStyle,
            lyricAlignment: s.lyricAlignment,
            visibleLinesMode: s.visibleLinesMode,
            themeColoredLyrics: s.themeColoredLyrics,
            fontSize: s.fontSize,
            opacity: s.opacity,
            syncOffsetMs: s.syncOffsetMs,
            moonlightWordLeadMs: s.moonlightWordLeadMs,
            albumArtSize: s.widgetAlbumArtSize,
            gamingMode: s.gamingMode,
            fpsCap: s.fpsCap,
            showTrackSwitchBanner: s.showTrackSwitchBanner,
            autoHideWhenPaused: s.autoHideWhenPaused,
            showIdleClock: s.showIdleClock,
            showSubLines: s.showSubLines,
            audioReactiveGlow: s.audioReactiveGlow,
            showKineticPacingPill: s.showKineticPacingPill,
            widgetFisheye: s.widgetFisheyeEnabled,
            widgetLeft: s.left,
            widgetTop: s.top,
            widgetWidth: s.width,
            widgetHeight: s.height,
            browserMedia: s.browserMediaBehavior,
            vibeLayoutMode: s.fullscreenLayoutMode,
            vibeKineticVibe: s.fullscreenKineticVibe,
            vibeKineticPreset: s.fullscreenKineticPreset,
            vibeFisheye: s.moonlightFisheyeEnabled,
            vibeSpotlightBackdrop: s.spotlightBackdropMode,
            vibePosterDim: s.posterDimMode,
            vibeFullscreen: s.vibeIsFullscreen,
            vibeWindowState: s.vibeWindowState,
            vibeMonitor: s.preferredVibeMonitor,
            vibeBounds: s.vibeWindowBounds
        )
    }

    func apply(to s: AppSettings) {
        if let v = displayMode { s.displayMode = v }
        if let v = backgroundStyle { s.backgroundStyle = v }
        if let v = animationStyle { s.animationStyle = v }
        if let v = lyricAlignment { s.lyricAlignment = v }
        if let v = visibleLinesMode { s.visibleLinesMode = v }
        if let v = themeColoredLyrics { s.themeColoredLyrics = v }
        if let v = fontSize { s.fontSize = v }
        if let v = opacity { s.opacity = v }
        if let v = syncOffsetMs { s.syncOffsetMs = v }
        if let v = moonlightWordLeadMs { s.moonlightWordLeadMs = v }
        if let v = albumArtSize { s.widgetAlbumArtSize = v }
        if let v = gamingMode { s.gamingMode = v }
        if let v = fpsCap { s.fpsCap = v }
        if let v = showTrackSwitchBanner { s.showTrackSwitchBanner = v }
        if let v = autoHideWhenPaused { s.autoHideWhenPaused = v }
        if let v = showIdleClock { s.showIdleClock = v }
        if let v = showSubLines { s.showSubLines = v }
        if let v = audioReactiveGlow { s.audioReactiveGlow = v }
        if let v = showKineticPacingPill { s.showKineticPacingPill = v }
        if let v = widgetFisheye { s.widgetFisheyeEnabled = v }
        if let v = widgetLeft { s.left = v }
        if let v = widgetTop { s.top = v }
        if let v = widgetWidth { s.width = v }
        if let v = widgetHeight { s.height = v }
        if let v = browserMedia { s.browserMediaBehavior = v }
        if let v = vibeLayoutMode { s.fullscreenLayoutMode = v }
        if let v = vibeKineticVibe { s.fullscreenKineticVibe = v }
        if let v = vibeKineticPreset { s.fullscreenKineticPreset = v }
        if let v = vibeFisheye { s.moonlightFisheyeEnabled = v }
        if let v = vibeSpotlightBackdrop { s.spotlightBackdropMode = v }
        if let v = vibePosterDim { s.posterDimMode = v }
        if let v = vibeFullscreen { s.vibeIsFullscreen = v }
        if let v = vibeWindowState { s.vibeWindowState = v }
        if let v = vibeMonitor { s.preferredVibeMonitor = v }
        if let v = vibeBounds { s.vibeWindowBounds = v }
    }

    /// True when applying this snapshot would change nothing outside saved window coordinates/states.
    func matches(_ settings: AppSettings) -> Bool {
        let current = WidgetState.capture(settings)
        let applied = AppSettings()
        current.apply(to: applied)
        apply(to: applied)
        applied.sanitize()

        var normalizedApplied = WidgetState.capture(applied)
        normalizedApplied.vibeBounds = current.vibeBounds
        normalizedApplied.vibeWindowState = current.vibeWindowState
        normalizedApplied.widgetLeft = current.widgetLeft
        normalizedApplied.widgetTop = current.widgetTop
        normalizedApplied.widgetWidth = current.widgetWidth
        normalizedApplied.widgetHeight = current.widgetHeight
        return normalizedApplied == current
    }
}

struct WidgetPreset: Codable, Equatable {
    static let maxNameLength = 24
    static let maxUserPresets = 12

    var name: String = ""
    var state: WidgetState = WidgetState()

    static func sameName(_ a: String, _ b: String) -> Bool {
        a.caseInsensitiveCompare(b) == .orderedSame
    }

    /// Drops malformed, blank, or duplicate entries and caps count at `maxUserPresets`.
    static func clean(_ presets: [WidgetPreset]?) -> [WidgetPreset] {
        var result: [WidgetPreset] = []
        for preset in presets ?? [] {
            let name = cleanName(preset.name)
            guard !name.isEmpty else { continue }
            guard !result.contains(where: { sameName($0.name, name) }) else { continue }
            var copy = preset
            copy.name = name
            result.append(copy)
            if result.count == maxUserPresets { break }
        }
        return result
    }

    static func cleanName(_ raw: String?) -> String {
        let filtered = (raw ?? "").filter { ch in
            !ch.unicodeScalars.allSatisfy { CharacterSet.controlCharacters.contains($0) }
        }.trimmingCharacters(in: .whitespacesAndNewlines)
        if filtered.count <= maxNameLength { return filtered }
        return String(filtered.prefix(maxNameLength)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
