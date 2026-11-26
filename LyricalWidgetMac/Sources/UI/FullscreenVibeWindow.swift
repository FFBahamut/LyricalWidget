import AppKit
import CoreGraphics
import QuartzCore

class HoverTrackingView: FlippedView {
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    var onScrollWheel: ((NSEvent) -> Void)?
    private(set) var isMouseOver = false
    private var trackingAreaRef: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isMouseOver = true
        onMouseEntered?()
    }
    override func mouseExited(with event: NSEvent) {
        isMouseOver = false
        onMouseExited?()
    }
    override func scrollWheel(with event: NSEvent) {
        if let handler = onScrollWheel {
            handler(event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

final class PassThroughView: FlippedView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class WindowControlButton: NSButton {
    var isCloseButton: Bool = false
    var debugName: String = ""
    var onHoverChanged: ((Bool) -> Void)?
    var onDebugLog: ((String) -> Void)?
    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        onHoverChanged?(true)
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        onHoverChanged?(false)
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        onDebugLog?("(a) mouseDown button=\(debugName) enabled=\(isEnabled) targetNil=\(target == nil) action=\(String(describing: action)) winKey=\(window?.isKeyWindow ?? false)")
        guard isEnabled else { return }
        isPressed = true
        updateAppearance()

        var inside = true
        window?.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: NSEvent.foreverDuration, mode: .eventTracking) { ev, stop in
            guard let ev else { stop.pointee = true; return }
            let pt = convert(ev.locationInWindow, from: nil)
            let nowInside = bounds.contains(pt)
            if nowInside != inside {
                inside = nowInside
                isPressed = nowInside
                updateAppearance()
            }
            if ev.type == .leftMouseUp {
                stop.pointee = true
            }
        }

        isPressed = false
        updateAppearance()
        onDebugLog?("(a2) mouseUp button=\(debugName) inside=\(inside) bounds=\(bounds) target=\(String(describing: target))")
        if inside {
            let sent = NSApp.sendAction(action!, to: target, from: self)
            onDebugLog?("(a3) sendAction button=\(debugName) returned=\(sent)")
        }
    }

    func updateAppearance() {
        wantsLayer = true
        layer?.cornerRadius = 13
        let neutralColor = NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0)
        if isPressed {
            layer?.backgroundColor = isCloseButton
                ? NSColor(srgbRed: 0.75, green: 0.18, blue: 0.22, alpha: 0.95).cgColor
                : NSColor.white.withAlphaComponent(0.28).cgColor
            contentTintColor = .white
            layer?.setAffineTransform(CGAffineTransform(scaleX: 0.92, y: 0.92))
        } else if isHovered {
            layer?.backgroundColor = isCloseButton
                ? NSColor(srgbRed: 0.88, green: 0.26, blue: 0.28, alpha: 0.88).cgColor
                : NSColor.white.withAlphaComponent(0.18).cgColor
            contentTintColor = .white
            layer?.setAffineTransform(.identity)
        } else {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
            contentTintColor = neutralColor
            layer?.setAffineTransform(.identity)
        }
    }
}

final class ClickSeekBarView: FlippedView {
    var onSeekRatio: ((Double) -> Void)?

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let ratio = bounds.width > 0 ? max(0.0, min(1.0, Double(pt.x / bounds.width))) : 0.0
        onSeekRatio?(ratio)
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let ratio = bounds.width > 0 ? max(0.0, min(1.0, Double(pt.x / bounds.width))) : 0.0
        onSeekRatio?(ratio)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

final class VerticalVolumeTrackView: FlippedView {
    var onVolumeRatioChanged: ((Double) -> Void)?
    var onDragStateChanged: ((Bool) -> Void)?

    override func mouseDown(with event: NSEvent) {
        onDragStateChanged?(true)
        report(event)
    }

    override func mouseDragged(with event: NSEvent) {
        report(event)
    }

    override func mouseUp(with event: NSEvent) {
        report(event)
        onDragStateChanged?(false)
    }

    private func report(_ event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let h = max(1.0, Double(bounds.height))
        let ratio = max(0.0, min(1.0, 1.0 - (Double(pt.y) / h)))
        onVolumeRatioChanged?(ratio)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

final class AmbientDustMote {
    let layer = CALayer()
    private let speedX: Double
    private let speedY: Double
    private let phase: Double
    private let brightness: Double
    private var x: Double
    private var y: Double
    private var time = 0.0

    init() {
        let u1 = Double.random(in: 0..<1)
        let u2 = Double.random(in: 0..<1)
        let size = 1.4 + (u1 * u2 * 3.4)
        self.x = Double.random(in: 0..<1)
        self.y = Double.random(in: 0..<1)
        self.speedX = (Double.random(in: 0..<1) - 0.5) * 9.0
        self.speedY = -(3.0 + (Double.random(in: 0..<1) * 9.0))
        self.phase = Double.random(in: 0..<(Double.pi * 2.0))
        self.brightness = 0.10 + (Double.random(in: 0..<1) * 0.34)

        let isWhite = Int.random(in: 0..<3) == 0
        let col = isWhite ? NSColor.white : NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)
        layer.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        layer.cornerRadius = size * 0.5
        layer.backgroundColor = col.cgColor
        layer.opacity = 0.0
    }

    func update(dt: Double, width w: Double, height h: Double) {
        guard w >= 1.0 && h >= 1.0 else { return }
        time += dt
        x += (speedX + (sin((time * 0.35) + phase) * 7.0)) * dt / w
        y += speedY * dt / h
        if y < -0.02 { y = 1.02 }
        if x < -0.02 { x = 1.02 } else if x > 1.02 { x = -0.02 }

        layer.position = CGPoint(x: x * w, y: y * h)
        let edge = max(0.0, min(1.0, min(y, 1.0 - y) / 0.12))
        let op = brightness * edge * (0.65 + (0.35 * sin((time * 0.8) + phase)))
        layer.opacity = Float(op)
    }
}

final class FullscreenVibeWindow: NSWindow, NSWindowDelegate {
    private let mediaService: MacMediaService
    private let lyricsService: LyricsWaterfallService
    private let audioBeatService: AudioBeatService
    private let settings: AppSettings
    private let volumeService = SystemVolumeService()
    private let highResArtworkService = HighResArtworkService()

    private var currentLyrics: LrcDocument
    private var currentPalette: VibePalette
    private var themedColors: ThemedLyricColors
    private var isClosingWindow = false
    private var isAudioReactiveEnabled = true

    private var renderTimer: Timer?
    private var lastFrameTimestamp: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var timeElapsedSec: Double = 0
    private var currentBassEnergy: Double = 0
    private var currentBeatImpulse: Double = 0
    private var lastDisplayedCurSec = -1
    private var lastDisplayedTotalSec = -1

    private var shakeOffsetX: Double = 0
    private var shakeOffsetY: Double = 0

    private var isPortraitMode = false
    private var isInstrumentalMode = false
    private var isKineticMode = false
    private var kineticVibe = "Auto"
    private var kineticPreset = "MoonlightBloom"
    private var isIntroHeroCardVisible = false
    private var isLyricsFetching = false
    private var lyricsFetchTask: Task<Void, Never>?
    private var artworkFetchTask: Task<Void, Never>?
    private var paletteUpdateId = 0

    // Windowed / Fullscreen placement state
    private var isFullscreen = false
    private var placementReady = false
    private var windowedIsMaximized = false
    private var normalRect: CGRect = .zero
    private var savedNonMaxRect: CGRect = .zero
    private var windowHairline = PassThroughView()

    // Background / Frosted / Orbs Layers
    private let rootView = FlippedView()
    private let tintedBackground = NSView()
    private let backgroundOrbsHost = FlippedView()
    private var orbs: [CAGradientLayer] = []
    private let frostedOverlay = NSView()
    private let vignetteLayer = CAGradientLayer()

    // Giant Outlined Marquee (Kinetic Mode)
    private let bottomMarqueeHost = FlippedView()
    private let marqueeTrackView = FlippedView()
    private var marqueeSingleWidth: Double = 1000.0

    // Split Layout Views
    private let landscapeLayout = FlippedView()
    private let albumHoverZone = HoverTrackingView()
    private let albumCardView = FlippedView()
    private let albumImageView = AspectFillImageView()
    private let albumFallbackView = NSImageView()
    private let albumScrim = NSView()
    private let mediaControlsOverlay = FlippedView()
    private let playPauseButton = NSButton()
    private let volumePopoutPill = FlippedView()
    private let volumePercentLabel = NSTextField(labelWithString: "100%")
    private let volumeTrackView = VerticalVolumeTrackView()
    private let volumeFillBar = NSView()
    private let volumeMuteBtn = NSButton()
    private let trackTitleLabel = NSTextField(labelWithString: "No Track Playing")
    private let trackArtistLabel = NSTextField(labelWithString: "Play music in Spotify, Apple Music, or browser")
    private let progressBarTrack = ClickSeekBarView()
    private let progressBarFill = CAGradientLayer()
    private let currentTimeLabel = NSTextField(labelWithString: "0:00")
    private let totalTimeLabel = NSTextField(labelWithString: "0:00")
    private let lyricsViewport = FluidLyricViewportView()

    // Split Lyrics State
    private var vibeVisuals: [LyricLineVisualItem] = []
    private var interludeSlot: InterludeSlotItem?
    private var currentActiveIndex = -1
    private var lastVibeEffectivePos: TimeInterval = 0

    // Kinetic Standard (Editorial / Poster) Views
    private let posterBackdrop = FlippedView()
    private let kineticViewportView = FlippedView()
    private let kineticWorldLayer = CALayer()
    private let cameraController = KineticCameraController()
    private let layoutDirector = KineticLayoutDirector()
    private var worldPhrases: [KineticPhraseVisual] = []
    private var currentKineticActiveIndex = -1
    private var lastKineticClockMs = 0.0
    private var kineticRenderEpoch = 0
    private var prebuiltNextPhrase: KineticPhraseVisual?
    private var prebuiltNextIndex = -1
    private var prebuiltEpoch = -1
    private var targetPosterBackdropColor: NSColor = .clear
    private var currentPosterBackdropColor: NSColor = .clear

    // Moonlight Bloom + Fisheye Host
    private let moonlightHost = FlippedView()
    private let moonlightGlowLayer = CAGradientLayer()
    private let moonlightStageWrap = FlippedView()
    private let moonlightCanvas = FlippedView()
    private let moonlightLensVignette = NSView()
    private let moonlightVignetteLayer = CAGradientLayer()
    private var moonlightRenderer: MoonlightBloomRenderer?
    private var fisheyeLens: FisheyeLens?

    // SpotlightFog & LiveCode Renderers
    private var spotlightFogRenderer: KineticSpotlightFogRenderer?
    private var liveCodeRenderer: KineticLiveCodeRenderer?

    // Intro Hero Card
    private let introHeroCard = FlippedView()
    private let introHeroTitle = NSTextField(wrappingLabelWithString: "TRACK TITLE")
    private let introHeroArtistPill = FlippedView()
    private let introHeroArtist = NSTextField(labelWithString: "ARTIST NAME")
    private var introShownTrackKey: String?
    private var introTimerDismissed: Bool = false
    private var introDismissTimer: Timer?
    private var introAppearTime: TimeInterval = 0
    private var currentTrackKey: String?

    // Kinetic Corner Badge
    private let kineticCornerBadge = FlippedView()
    private let kineticCornerImage = AspectFillImageView()
    private let kineticCornerTitle = NSTextField(labelWithString: "Track Title")
    private let kineticCornerArtist = NSTextField(labelWithString: "Artist Name")
    private let kineticCornerProgressFill = CAGradientLayer()

    // Dynamic Word Pacing Pill
    private let pacingPill = HoverTrackingView()
    private let pacingStarLayer = CAShapeLayer()
    private let pacingIconLabel = NSTextField(labelWithString: "")
    private let pacingHeadlineLabel = NSTextField(labelWithString: "Dynamic Word Pacing")
    private let pacingSubLabel = NSTextField(labelWithString: "Words glide across with tempo")
    private let pacingDontShowBtn = NSButton()
    private let pacingSheenLayer = CAGradientLayer()
    private let pacingProgressLayer = CALayer()
    private var pacingDismissTimer: Timer?
    private var pacingShownForKinetic = false
    private var pacingRun = 0

    // Performance GPU Notice (shown once per session until permanently dismissed)
    private static var gpuNoticeShownThisSession = false
    private let gpuNoticeView = HoverTrackingView()
    private var gpuNoticeTimer: Timer?
    private var gpuNoticeLeaving = false

    // Ambient Idle Stage (1.5s pause clock + dust)
    private let ambientHost = HoverTrackingView()
    private let ambientGlowLayer = CAGradientLayer()
    private let ambientDustView = FlippedView()
    private var dustMotes: [AmbientDustMote] = []
    private let ambientClockGlowLabel = NSTextField(labelWithString: "00:00")
    private let ambientClockLabel = NSTextField(labelWithString: "00:00")
    private let ambientDateLabel = NSTextField(labelWithString: "")
    private let ambientPausedPill = FlippedView()
    private let ambientPausedLabel = NSTextField(labelWithString: "")
    private var ambientDelayTimer: Timer?
    private var isAmbient = false
    private var ambientCoversStage = false
    private var ambientRun = 0
    private var ambientLastFrame: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var ambientShownMinute = -1

    // Top Chrome Bar & Hover Menus
    private let topChromeHost = FlippedView()
    private let topModeBar = FlippedView()
    private let btnToggleLayoutMode = HoverTrackingView()
    private let btnToggleLayoutLabel = NSTextField(labelWithString: "Mode: Split")
    private let kineticControlsPanel = FlippedView()
    private let btnToggleKineticPreset = HoverTrackingView()
    private let btnToggleKineticPresetLabel = NSTextField(labelWithString: "Style: Moonlight Bloom")
    private let btnToggleFisheye = NSButton()
    private let btnToggleSpotlightBackdrop = NSButton()
    private let btnTogglePosterDim = NSButton()
    private let btnToggleVibe = HoverTrackingView()
    private let btnToggleVibeLabel = NSTextField(labelWithString: "Vibe: Auto")
    private let btnToggleAudioReactive = NSButton()
    private let btnToggleThemeLyrics = NSButton()

    private let windowControlsBox = HoverTrackingView()
    private let btnWinFullscreen = WindowControlButton()
    private let btnWinMinimize = WindowControlButton()
    private let btnWinMaximize = WindowControlButton()
    private let btnWinClose = WindowControlButton()
    private var isHoveringWindowControls = false
    var onUnlockOverlayCallback: (() -> Void)?

    // Hover Menu Dropdown Overlay
    private let hoverMenuOverlay = FlippedView()
    private let hoverMenuBox = HoverTrackingView()
    private var menuLeaveTimer: Timer?
    private weak var openMenuPill: HoverTrackingView?
    private var menuOpenedAt: TimeInterval = 0

    // Timers & Window Dragging
    private var modeBarHideTimer: Timer?
    private var hoverLeaveTimer: Timer?
    private var isDraggingVolume = false
    private var isHoverActive = false
    private var isDraggingWindowChrome = false
    private var chromeDragStartMouse: NSPoint = .zero
    private var chromeDragStartOrigin: NSPoint = .zero
    private var mouseMoveMonitor: Any?

    var onClosedCallback: (() -> Void)?

    private var isMoonlightActive: Bool {
        isKineticMode && kineticPreset == "MoonlightBloom"
    }

    init(
        mediaService: MacMediaService,
        lyricsService: LyricsWaterfallService,
        audioBeatService: AudioBeatService,
        settings: AppSettings,
        initialLyrics: LrcDocument?,
        initialTrack: TrackInfo?,
        initialPalette: VibePalette?,
        targetScreen: NSScreen?
    ) {
        self.mediaService = mediaService
        self.lyricsService = lyricsService
        self.audioBeatService = audioBeatService
        self.settings = settings
        self.currentLyrics = (initialLyrics?.hasSyncedLyrics == true) ? initialLyrics! : .empty()
        self.currentPalette = initialPalette ?? .default()
        self.themedColors = Self.computeLyricColors(palette: self.currentPalette, enabled: settings.themeColoredLyrics)

        let monitors = MonitorService.getMonitors()
        let savedRect: CGRect? = {
            if let vb = settings.vibeWindowBounds, vb.width >= 200, vb.height >= 200 {
                return CGRect(x: vb.left, y: vb.top, width: vb.width, height: vb.height)
            }
            return nil
        }()
        let chosen = MonitorService.choosePlacement(monitors, preferredDevice: settings.preferredVibeMonitor, saved: savedRect)
        let fallbackScreen = targetScreen ?? NSScreen.main ?? NSScreen.screens.first
        let initialRect = chosen.width >= 200 ? chosen : (fallbackScreen?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1120, height: 680))

        self.normalRect = initialRect
        self.savedNonMaxRect = initialRect
        self.windowedIsMaximized = (settings.vibeWindowState == "Maximized")

        super.init(
            contentRect: initialRect,
            styleMask: [.borderless, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )

        isOpaque = true
        backgroundColor = NSColor(srgbRed: 0x07 / 255.0, green: 0x08 / 255.0, blue: 0x0B / 255.0, alpha: 1.0)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        minSize = NSSize(width: 640, height: 420)
        delegate = self

        kineticVibe = settings.fullscreenKineticVibe
        kineticPreset = AppSettings.normalizeKineticPreset(settings.fullscreenKineticPreset)
        layoutDirector.isPosterDimMode = settings.posterDimMode

        buildUI(size: initialRect.size)
        wireEvents()

        let trackToUse = initialTrack ?? mediaService.currentTrack
        applyTrackMetadata(trackToUse)
        if trackToUse.thumbnail != nil {
            applyPaletteImmediate(currentPalette)
        }
        updatePlayPauseIcon(mediaService.isPlaying)
        updateVolumeUI(volume: volumeService.volume, isMuted: volumeService.isMuted)

        if currentLyrics.hasSyncedLyrics {
            rebuildLyricsViews()
            setInstrumentalMode(false)
        } else if trackToUse.isValid {
            handleTrackChanged(trackToUse)
        } else {
            setInstrumentalMode(true)
        }

        let startKinetic = settings.restoreVibeLayout
            ? settings.fullscreenLayoutMode.caseInsensitiveCompare("Kinetic") == .orderedSame
            : (settings.isMoonlightBloom && kineticPreset == "MoonlightBloom")
        applyLayoutMode(isKinetic: startKinetic)

        if settings.vibeIsFullscreen {
            enterFullscreenCore(target: MonitorService.resolve(monitors, preferredDevice: settings.preferredVibeMonitor))
        } else if windowedIsMaximized, let mon = MonitorService.fromPoint(monitors, x: initialRect.midX, y: initialRect.midY) ?? monitors.first {
            setFrame(mon.workingArea, display: false)
        }
        placementReady = true
        updateWindowControls()
        initAmbient()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 13 && flags == .command { // Cmd+W -> return to main overlay
            closeVibe()
            return true
        }
        if event.keyCode == 46 && flags == .command { // Cmd+M -> minimize
            miniaturize(nil)
            return true
        }
        if (event.keyCode == 3 && flags == [.control, .command]) || event.keyCode == 103 { // Ctrl+Cmd+F or F11
            toggleFullscreen()
            return true
        }
        if event.keyCode == 37 && flags == .option { // Option+L -> unlock overlay
            onUnlockOverlayCallback?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            if !hoverMenuOverlay.isHidden {
                closeHoverMenu()
                return
            }
            if isFullscreen {
                exitFullscreen()
            } else {
                closeVibe()
            }
        } else if event.keyCode == 103 || (event.keyCode == 3 && event.modifierFlags.contains([.command, .control])) {
            toggleFullscreen()
        } else if event.keyCode == 3 && event.modifierFlags.contains(.option) { // Option+F
            closeVibe()
        } else if event.keyCode == 49 { // Space
            mediaService.tryTogglePlayPause()
        } else if event.keyCode == 40 { // K
            toggleLayoutMode()
        } else {
            super.keyDown(with: event)
        }
    }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        lastFrameTimestamp = ProcessInfo.processInfo.systemUptime
        startRenderLoop()
        audioBeatService.updateState(isPlaying: mediaService.isPlaying, isGamingMode: false, isAudioReactiveEnabled: isAudioReactiveEnabled)
        showTopChrome()
        scheduleGpuNotice()
    }

    // MARK: - NSWindowDelegate & Responsive Layout

    func windowDidResize(_ notification: Notification) {
        let sz = frame.size
        relayoutAll(size: sz)
        if placementReady && !isFullscreen {
            windowedIsMaximized = isZoomed
            if !windowedIsMaximized {
                normalRect = frame
                savedNonMaxRect = frame
            }
            updateWindowControls()
        }
    }

    func windowDidMove(_ notification: Notification) {
        if placementReady && !isFullscreen && !windowedIsMaximized {
            normalRect = frame
            savedNonMaxRect = frame
        }
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        updateWindowControls()
        showTopChrome()
    }

    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        if let mon = currentMonitor() ?? MonitorService.getMonitors().first {
            return mon.workingArea
        }
        return newFrame
    }

    // MARK: - Windowed / Fullscreen / Multi-Monitor Controls

    func toggleFullscreen() {
        if isFullscreen { exitFullscreen() } else { enterFullscreen() }
    }

    private func enterFullscreen() {
        guard !isFullscreen else { return }
        if isMiniaturized { deminiaturize(nil) }
        if !windowedIsMaximized { normalRect = frame }
        savedNonMaxRect = normalRect
        let target = currentMonitor()
        enterFullscreenCore(target: target)
        saveWindowPlacement()
    }

    private func enterFullscreenCore(target explicit: MonitorTarget? = nil) {
        isFullscreen = true
        let monitors = MonitorService.getMonitors()
        let target = explicit ?? currentMonitor() ?? MonitorService.resolve(monitors, preferredDevice: settings.preferredVibeMonitor)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 5)
        styleMask = [.borderless, .miniaturizable]
        windowHairline.isHidden = true
        if let t = target {
            setFrame(t.bounds, display: true)
        }
        updateWindowControls()
        relayoutAll(size: frame.size)
    }

    private func exitFullscreen() {
        guard isFullscreen else { return }
        isFullscreen = false
        level = .normal
        styleMask = [.borderless, .resizable, .miniaturizable]
        windowHairline.isHidden = windowedIsMaximized
        if windowedIsMaximized, let mon = currentMonitor() ?? MonitorService.getMonitors().first {
            setFrame(mon.workingArea, display: true)
        } else {
            let dest = savedNonMaxRect.width >= 200 ? savedNonMaxRect : normalRect
            setFrame(dest, display: true)
        }
        updateWindowControls()
        relayoutAll(size: frame.size)
        saveWindowPlacement()
    }

    func moveToMonitor(_ deviceName: String) {
        let monitors = MonitorService.getMonitors()
        guard let target = MonitorService.resolve(monitors, preferredDevice: deviceName) else { return }
        if isMiniaturized { deminiaturize(nil) }

        let placement = MonitorService.choosePlacement(monitors, preferredDevice: target.deviceName, saved: normalRect)
        if isFullscreen {
            normalRect = placement
            savedNonMaxRect = placement
            setFrame(target.bounds, display: true)
        } else if windowedIsMaximized {
            normalRect = placement
            savedNonMaxRect = placement
            setFrame(target.workingArea, display: true)
        } else {
            normalRect = placement
            savedNonMaxRect = placement
            setFrame(placement, display: true)
        }
        relayoutAll(size: frame.size)
        saveWindowPlacement()
    }

    private func currentMonitor() -> MonitorTarget? {
        let monitors = MonitorService.getMonitors()
        return MonitorService.fromPoint(monitors, x: frame.midX, y: frame.midY) ?? monitors.first
    }

    private func saveWindowPlacement() {
        guard placementReady else { return }
        let saveRect = (isFullscreen || windowedIsMaximized) ? savedNonMaxRect : frame
        if saveRect.width >= 200 && saveRect.height >= 200 {
            settings.vibeWindowBounds = VibeWindowBounds(
                left: Double(saveRect.origin.x),
                top: Double(saveRect.origin.y),
                width: Double(saveRect.width),
                height: Double(saveRect.height)
            )
        }
        settings.vibeWindowState = windowedIsMaximized ? "Maximized" : "Normal"
        settings.vibeIsFullscreen = isFullscreen

        let monitors = MonitorService.getMonitors()
        if monitors.count > 1,
           let preferred = settings.preferredVibeMonitor,
           MonitorService.resolve(monitors, preferredDevice: preferred)?.deviceName == preferred,
           let current = currentMonitor() {
            settings.preferredVibeMonitor = current.deviceName
        }
        SettingsService.save(settings)
    }

    private func updateWindowControls() {
        let fsSymbol = isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        if let img = NSImage(systemSymbolName: fsSymbol, accessibilityDescription: nil) {
            btnWinFullscreen.image = img.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold))
        }
        btnWinFullscreen.toolTip = isFullscreen ? "Exit Fullscreen (Ctrl+Cmd+F / F11 / Esc)" : "Fullscreen (Ctrl+Cmd+F / F11)"
        btnWinFullscreen.setAccessibilityLabel(isFullscreen ? "Exit Fullscreen" : "Fullscreen")

        btnWinMinimize.toolTip = "Minimize (Cmd+M)"
        btnWinMinimize.setAccessibilityLabel("Minimize")

        let maxSymbol = windowedIsMaximized ? "square.on.square" : "square"
        if let img = NSImage(systemSymbolName: maxSymbol, accessibilityDescription: nil) {
            btnWinMaximize.image = img.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold))
        }
        btnWinMaximize.toolTip = windowedIsMaximized ? "Restore" : "Maximize"
        btnWinMaximize.setAccessibilityLabel(windowedIsMaximized ? "Restore" : "Maximize")
        btnWinMaximize.isHidden = isFullscreen

        btnWinClose.toolTip = "Close Visualizer (Cmd+W / Esc)"
        btnWinClose.setAccessibilityLabel("Close Visualizer")

        windowHairline.isHidden = isFullscreen || windowedIsMaximized
        relayoutTopModeBar(windowWidth: frame.width)
    }

    // MARK: - Moonlight / Palette / Playback API for MainOverlay

    func enterMoonlightBloom() {
        if isMoonlightActive { return }
        setActiveKineticPreset("MoonlightBloom")
        applyLayoutMode(isKinetic: true)
    }

    func leaveMoonlightBloom() {
        if isMoonlightActive {
            applyLayoutMode(isKinetic: false)
        }
    }

    /// Synchronizes an open Vibe window with a newly loaded preset.
    func applyPreset(_ state: WidgetState) {
        setKineticVibe(settings.fullscreenKineticVibe)
        spotlightFogRenderer?.setBackdropMode(settings.spotlightBackdropMode)
        isAudioReactiveEnabled = settings.audioReactiveGlow
        setButtonTitle(btnToggleAudioReactive, isAudioReactiveEnabled ? "Audio Reactive: ON" : "Audio Reactive: OFF")
        setButtonTitle(btnToggleThemeLyrics, "Theme Lyrics: \(settings.themeColoredLyrics ? "ON" : "OFF")")
        setButtonTitle(btnTogglePosterDim, "Dim Cover: \(settings.posterDimMode ? "ON" : "OFF")")
        setButtonTitle(btnToggleSpotlightBackdrop, "Backdrop: \(settings.spotlightBackdropMode == "FluidColor" ? "Color" : "HD")")
        layoutDirector.isPosterDimMode = settings.posterDimMode
        applyThemeToMoonlight()

        let kinetic = state.vibeLayoutMode == "Kinetic"
        if let presetName = state.vibeKineticPreset {
            setActiveKineticPreset(AppSettings.normalizeKineticPreset(presetName))
        }
        applyLayoutMode(isKinetic: kinetic)
        applyFisheye()
        setButtonTitle(btnToggleFisheye, "Fisheye: \(settings.moonlightFisheyeEnabled ? "ON" : "OFF")")

        if let dev = state.vibeMonitor, currentMonitor()?.deviceName != dev {
            moveToMonitor(dev)
        }
        if state.vibeFullscreen == true && !isFullscreen {
            enterFullscreen()
        } else if state.vibeFullscreen == false && isFullscreen {
            exitFullscreen()
        }
        if !isFullscreen {
            if state.vibeWindowState == "Maximized" && !isZoomed {
                onWinMaximizeClicked()
            } else if state.vibeWindowState != "Maximized" && isZoomed {
                onWinMaximizeClicked()
            }
        }
        updateWindowControls()
    }

    func updateTrackFromMainWindow(_ track: TrackInfo) {
        handleTrackChanged(track)
    }

    func updateArtworkFromMainWindow(_ track: TrackInfo) {
        guard track.isValid, track.cacheKey == currentTrackKey else { return }
        if highResArtworkService.currentHdArtwork == nil, let thumb = track.thumbnail {
            albumImageView.image = thumb
            kineticCornerImage.image = thumb
            albumFallbackView.isHidden = true
            let pal = ColorExtractor.extractPalette(from: thumb)
            applyPaletteImmediate(pal)
            spotlightFogRenderer?.updateAlbumArt(thumb, palette: currentPalette)
            liveCodeRenderer?.updateAlbumArt(thumb, palette: currentPalette)
        }
    }

    func updateLyricsFromMainWindow(_ doc: LrcDocument, for track: TrackInfo) {
        guard track.isValid, track.cacheKey == currentTrackKey else { return }
        if !doc.hasSyncedLyrics && currentLyrics.hasSyncedLyrics { return }
        if !doc.hasSyncedLyrics && currentLyrics.lines.count >= doc.lines.count && !isLyricsFetching { return }
        let isUpgrade = currentLyrics.hasSyncedLyrics && doc.hasSyncedLyrics && doc.lines.count == currentLyrics.lines.count
        lyricsFetchTask?.cancel()
        isLyricsFetching = false
        currentLyrics = doc
        rebuildLyricsViews(isLateUpgrade: isUpgrade)
        setInstrumentalMode(!doc.hasSyncedLyrics)
        if !isUpgrade {
            applyLayoutMode(isKinetic: isKineticMode)
        }
    }

    func updatePlaybackStateFromMainWindow(_ isPlaying: Bool) {
        updatePlayPauseIcon(isPlaying)
        audioBeatService.updateState(isPlaying: isPlaying, isGamingMode: false, isAudioReactiveEnabled: isAudioReactiveEnabled)
        updateAmbientForPlayback(isPlaying)
    }

    func handleTimelineResyncedFromMainWindow() {
        moonlightRenderer?.notifySeek()
        if lastFrameTimestamp == 0 {
            lastFrameTimestamp = ProcessInfo.processInfo.systemUptime
        }
    }

    func handleBeatUpdatedFromMainWindow(bass: Double, impulse: Double) {
        currentBassEnergy = bass
        currentBeatImpulse = impulse
        if impulse > 0.65 && isAudioReactiveEnabled && !isKineticMode && !isAmbient {
            shakeOffsetX = (Double.random(in: 0..<1) - 0.5) * impulse * 5.0
            shakeOffsetY = (Double.random(in: 0..<1) - 0.5) * impulse * 5.0
        } else if !isAudioReactiveEnabled {
            currentBassEnergy = 0
            currentBeatImpulse = 0
        }
    }

    func setThemeColoredLyrics(_ enabled: Bool) {
        settings.themeColoredLyrics = enabled
        SettingsService.save(settings)
        setButtonTitle(btnToggleThemeLyrics, "Theme Lyrics: \(enabled ? "ON" : "OFF")")
        themedColors = Self.computeLyricColors(palette: currentPalette, enabled: enabled)
        FluidLyricWaveHelper.applyLyricColors(visuals: vibeVisuals, colors: themedColors, isGamingMode: false)
        applyThemeToMoonlight()
    }

    private func applyThemeToMoonlight() {
        let tint = settings.themeColoredLyrics ? MoonlightTint.fromPalette(currentPalette) : nil
        moonlightRenderer?.setTint(tint)
        let haloColor = tint?.outerGlowColor ?? .white
        moonlightGlowLayer.colors = [
            haloColor.withAlphaComponent(0.14).cgColor,
            haloColor.withAlphaComponent(0.07).cgColor,
            haloColor.withAlphaComponent(0.02).cgColor,
            NSColor.clear.cgColor
        ]
    }

    private static func computeLyricColors(palette: VibePalette, enabled: Bool) -> ThemedLyricColors {
        ColorExtractor.computeThemedLyricColors(palette: palette, enabled: enabled)
    }

    // MARK: - Build UI

    private func buildUI(size: NSSize) {
        rootView.frame = CGRect(origin: .zero, size: size)
        rootView.wantsLayer = true
        rootView.layer?.masksToBounds = true
        contentView = rootView

        // Layer 0: Tinted background
        tintedBackground.frame = rootView.bounds
        tintedBackground.wantsLayer = true
        tintedBackground.layer?.backgroundColor = NSColor(srgbRed: 0x07 / 255.0, green: 0x08 / 255.0, blue: 0x0B / 255.0, alpha: 1.0).cgColor
        rootView.addSubview(tintedBackground)

        // Layer 1: 5-Orb Canvas
        backgroundOrbsHost.frame = rootView.bounds
        backgroundOrbsHost.wantsLayer = true
        let orbDefaults: [(NSColor, Float)] = [
            (currentPalette.primary, 0.78),
            (currentPalette.secondary, 0.70),
            (currentPalette.accent, 0.68),
            (currentPalette.highlight, 0.62),
            (currentPalette.colors.count > 4 ? currentPalette.colors[4] : currentPalette.primary, 0.58)
        ]
        for (col, op) in orbDefaults {
            let orb = CAGradientLayer()
            orb.type = .radial
            orb.bounds = CGRect(x: 0, y: 0, width: 1000, height: 1000)
            orb.colors = [col.cgColor, col.withAlphaComponent(0.0).cgColor]
            orb.locations = [0.0, 1.0]
            orb.startPoint = CGPoint(x: 0.5, y: 0.5)
            orb.endPoint = CGPoint(x: 1.0, y: 1.0)
            orb.opacity = op
            orb.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            backgroundOrbsHost.layer?.addSublayer(orb)
            orbs.append(orb)
        }
        rootView.addSubview(backgroundOrbsHost)

        // Layer 2: Frosted scrim + Vignette
        frostedOverlay.frame = rootView.bounds
        frostedOverlay.wantsLayer = true
        frostedOverlay.layer?.backgroundColor = NSColor(srgbRed: 0x07 / 255.0, green: 0x08 / 255.0, blue: 0x0C / 255.0, alpha: 0.27).cgColor
        rootView.addSubview(frostedOverlay)

        vignetteLayer.type = .radial
        vignetteLayer.frame = rootView.bounds
        vignetteLayer.colors = [
            NSColor.clear.cgColor,
            NSColor(srgbRed: 0x04 / 255.0, green: 0x06 / 255.0, blue: 0x0A / 255.0, alpha: 0.46).cgColor
        ]
        vignetteLayer.locations = [0.35, 1.0]
        vignetteLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        vignetteLayer.endPoint = CGPoint(x: 1.15, y: 1.15)
        frostedOverlay.layer?.addSublayer(vignetteLayer)

        // Bottom Giant Outlined Marquee
        bottomMarqueeHost.frame = CGRect(x: 0, y: size.height - 164, width: size.width, height: 140)
        bottomMarqueeHost.wantsLayer = true
        bottomMarqueeHost.layer?.masksToBounds = true
        bottomMarqueeHost.isHidden = true
        marqueeTrackView.frame = CGRect(x: 0, y: 0, width: 6000, height: 140)
        marqueeTrackView.wantsLayer = true
        marqueeTrackView.layer?.opacity = 0.05
        bottomMarqueeHost.addSubview(marqueeTrackView)
        rootView.addSubview(bottomMarqueeHost)

        // Layer 3: Split Layout
        landscapeLayout.frame = rootView.bounds
        landscapeLayout.wantsLayer = true
        rootView.addSubview(landscapeLayout)
        buildSplitSubviews(size: size)

        // Layer 4: Editorial & Poster Kinetic World
        posterBackdrop.frame = rootView.bounds
        posterBackdrop.wantsLayer = true
        posterBackdrop.isHidden = true
        rootView.addSubview(posterBackdrop)

        kineticViewportView.frame = rootView.bounds
        kineticViewportView.wantsLayer = true
        kineticViewportView.layer?.masksToBounds = true
        kineticViewportView.isHidden = true
        kineticViewportView.layer?.opacity = 0.0
        kineticWorldLayer.anchorPoint = .zero
        kineticWorldLayer.position = .zero
        kineticViewportView.layer?.addSublayer(kineticWorldLayer)
        rootView.addSubview(kineticViewportView)

        // Layer 4B: Moonlight Bloom & Fisheye Stage
        moonlightHost.frame = rootView.bounds
        moonlightHost.wantsLayer = true
        moonlightHost.layer?.backgroundColor = NSColor(srgbRed: 0x05 / 255.0, green: 0x06 / 255.0, blue: 0x08 / 255.0, alpha: 1.0).cgColor
        moonlightHost.isHidden = true

        moonlightStageWrap.frame = moonlightHost.bounds
        moonlightStageWrap.wantsLayer = true
        moonlightStageWrap.layer?.backgroundColor = NSColor(srgbRed: 0x05 / 255.0, green: 0x06 / 255.0, blue: 0x08 / 255.0, alpha: 1.0).cgColor
        moonlightGlowLayer.type = .radial
        moonlightGlowLayer.frame = moonlightStageWrap.bounds
        moonlightGlowLayer.colors = [
            NSColor.white.withAlphaComponent(0.14).cgColor,
            NSColor.white.withAlphaComponent(0.07).cgColor,
            NSColor.white.withAlphaComponent(0.02).cgColor,
            NSColor.clear.cgColor
        ]
        moonlightGlowLayer.locations = [0.0, 0.35, 0.70, 1.0]
        moonlightGlowLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        moonlightGlowLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        moonlightStageWrap.layer?.addSublayer(moonlightGlowLayer)
        moonlightHost.addSubview(moonlightStageWrap)

        moonlightCanvas.frame = moonlightStageWrap.bounds
        moonlightCanvas.wantsLayer = true
        moonlightStageWrap.addSubview(moonlightCanvas)

        moonlightLensVignette.frame = moonlightHost.bounds
        moonlightLensVignette.wantsLayer = true
        moonlightLensVignette.isHidden = true
        moonlightVignetteLayer.type = .radial
        moonlightVignetteLayer.frame = moonlightLensVignette.bounds
        moonlightVignetteLayer.colors = [
            NSColor.clear.cgColor,
            NSColor.black.withAlphaComponent(0.28).cgColor,
            NSColor.black.withAlphaComponent(0.95).cgColor
        ]
        moonlightVignetteLayer.locations = [0.64, 0.86, 1.0]
        moonlightVignetteLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        moonlightVignetteLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        moonlightLensVignette.layer?.addSublayer(moonlightVignetteLayer)
        moonlightHost.addSubview(moonlightLensVignette)

        moonlightRenderer = MoonlightBloomRenderer(stage: moonlightCanvas, showInterludeNote: false)
        fisheyeLens = FisheyeLens(targetView: moonlightStageWrap)
        rootView.addSubview(moonlightHost)

        // Layer 4C: SpotlightFog & LiveCode Hosts
        spotlightFogRenderer = KineticSpotlightFogRenderer(hostView: rootView)
        liveCodeRenderer = KineticLiveCodeRenderer(hostView: rootView)

        // Intro Hero Card
        buildIntroHeroCard(size: size)

        // Layer 5: Kinetic Corner Badge + Dynamic Word Pacing Pill + GPU Performance Notice
        buildKineticCornerBadge(size: size)
        buildPacingPill(size: size)
        buildGpuNotice(size: size)

        // Layer 6: Ambient Idle Stage (above media/lyrics, below top chrome)
        buildAmbientHost(size: size)

        // Top Chrome (Floating Pill + Windowed Controls) + Hover Dropdown Overlay
        buildTopChrome(size: size)
        buildHoverMenuOverlay(size: size)

        // Subtle hairline border when windowed
        windowHairline.frame = rootView.bounds
        windowHairline.wantsLayer = true
        windowHairline.layer?.borderWidth = 1.0
        windowHairline.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        windowHairline.autoresizingMask = [.width, .height]
        rootView.addSubview(windowHairline)

        relayoutAll(size: size)
    }

    private func buildSplitSubviews(size: NSSize) {
        isPortraitMode = size.height > size.width
        layoutSplitGeometry(size: size)

        albumCardView.wantsLayer = true
        albumCardView.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
        albumCardView.layer?.shadowColor = currentPalette.primary.cgColor
        albumCardView.layer?.shadowRadius = 26
        albumCardView.layer?.shadowOffset = CGSize(width: 0, height: -4)
        albumCardView.layer?.shadowOpacity = 0.55

        albumFallbackView.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)
        albumFallbackView.contentTintColor = NSColor(srgbRed: 0x71 / 255.0, green: 0x71 / 255.0, blue: 0x7A / 255.0, alpha: 1.0)
        albumCardView.addSubview(albumFallbackView)

        albumImageView.wantsLayer = true
        albumImageView.layer?.masksToBounds = true
        albumCardView.addSubview(albumImageView)

        albumScrim.wantsLayer = true
        albumScrim.layer?.backgroundColor = NSColor.black.cgColor
        albumScrim.layer?.opacity = 0.0
        albumCardView.addSubview(albumScrim)

        mediaControlsOverlay.wantsLayer = true
        mediaControlsOverlay.layer?.backgroundColor = NSColor(srgbRed: 0x0B / 255.0, green: 0x0D / 255.0, blue: 0x14 / 255.0, alpha: 0.86).cgColor
        mediaControlsOverlay.layer?.cornerRadius = 24
        mediaControlsOverlay.layer?.borderWidth = 1
        mediaControlsOverlay.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        mediaControlsOverlay.layer?.opacity = 0
        mediaControlsOverlay.isHidden = true

        let prevBtn = makeCircleIconButton(symbol: "backward.fill", size: 42, iconPt: 14, action: #selector(onPrevClicked))
        playPauseButton.frame = CGRect(x: 68, y: 8, width: 42, height: 42)
        styleCircleIconButton(playPauseButton, symbol: "play.fill", iconPt: 16, action: #selector(onPlayPauseClicked))
        let nextBtn = makeCircleIconButton(symbol: "forward.fill", size: 42, iconPt: 14, action: #selector(onNextClicked))
        prevBtn.frame.origin = CGPoint(x: 14, y: 8)
        nextBtn.frame.origin = CGPoint(x: 122, y: 8)
        mediaControlsOverlay.addSubview(prevBtn)
        mediaControlsOverlay.addSubview(playPauseButton)
        mediaControlsOverlay.addSubview(nextBtn)
        albumCardView.addSubview(mediaControlsOverlay)

        albumHoverZone.wantsLayer = true
        albumHoverZone.addSubview(albumCardView)

        volumePopoutPill.wantsLayer = true
        volumePopoutPill.layer?.backgroundColor = NSColor(srgbRed: 0x0C / 255.0, green: 0x10 / 255.0, blue: 0x1A / 255.0, alpha: 0.88).cgColor
        volumePopoutPill.layer?.cornerRadius = 20
        volumePopoutPill.layer?.borderWidth = 1
        volumePopoutPill.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        volumePopoutPill.layer?.opacity = 0.0
        volumePopoutPill.isHidden = true

        volumePercentLabel.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        volumePercentLabel.textColor = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)
        volumePercentLabel.alignment = .center
        volumePopoutPill.addSubview(volumePercentLabel)

        volumeTrackView.wantsLayer = true
        let trackBg = NSView(frame: CGRect(x: 9, y: 0, width: 6, height: 180))
        trackBg.wantsLayer = true
        trackBg.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
        trackBg.layer?.cornerRadius = 3
        trackBg.autoresizingMask = [.height]
        volumeTrackView.addSubview(trackBg)

        volumeFillBar.wantsLayer = true
        volumeFillBar.layer?.backgroundColor = currentPalette.primary.cgColor
        volumeFillBar.layer?.cornerRadius = 3
        volumeFillBar.layer?.shadowColor = currentPalette.primary.cgColor
        volumeFillBar.layer?.shadowRadius = 6
        volumeFillBar.layer?.shadowOpacity = 0.65
        volumeTrackView.addSubview(volumeFillBar)
        volumePopoutPill.addSubview(volumeTrackView)

        styleCircleIconButton(volumeMuteBtn, symbol: "speaker.wave.2.fill", iconPt: 13, action: #selector(onMuteToggleClicked))
        volumePopoutPill.addSubview(volumeMuteBtn)
        albumHoverZone.addSubview(volumePopoutPill)

        landscapeLayout.addSubview(albumHoverZone)

        trackTitleLabel.font = NSFont.systemFont(ofSize: 26, weight: .bold)
        trackTitleLabel.textColor = .white
        trackTitleLabel.lineBreakMode = .byTruncatingTail
        landscapeLayout.addSubview(trackTitleLabel)

        trackArtistLabel.font = NSFont.systemFont(ofSize: 16, weight: .medium)
        trackArtistLabel.textColor = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)
        trackArtistLabel.lineBreakMode = .byTruncatingTail
        landscapeLayout.addSubview(trackArtistLabel)

        progressBarTrack.wantsLayer = true
        progressBarTrack.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.20).cgColor
        progressBarTrack.layer?.cornerRadius = 3
        progressBarTrack.layer?.masksToBounds = true
        progressBarFill.colors = [currentPalette.highlight.cgColor, currentPalette.secondary.cgColor]
        progressBarFill.startPoint = CGPoint(x: 0, y: 0.5)
        progressBarFill.endPoint = CGPoint(x: 1, y: 0.5)
        progressBarFill.cornerRadius = 3
        progressBarTrack.layer?.addSublayer(progressBarFill)
        landscapeLayout.addSubview(progressBarTrack)

        currentTimeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        currentTimeLabel.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        landscapeLayout.addSubview(currentTimeLabel)

        totalTimeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        totalTimeLabel.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        totalTimeLabel.alignment = .right
        landscapeLayout.addSubview(totalTimeLabel)

        landscapeLayout.addSubview(lyricsViewport)
        layoutSplitGeometry(size: size)
    }

    private func layoutSplitGeometry(size: NSSize) {
        isPortraitMode = size.height > size.width
        if isPortraitMode {
            let artSize: CGFloat = min(220.0, max(140.0, size.height * 0.25))
            let artX = (size.width - artSize) * 0.5
            let artY: CGFloat = 64
            albumHoverZone.frame = CGRect(x: artX, y: artY, width: artSize + 56, height: artSize)
            albumCardView.frame = CGRect(x: 0, y: 0, width: artSize, height: artSize)
            albumCardView.layer?.cornerRadius = 20
            albumImageView.frame = albumCardView.bounds
            albumImageView.layer?.cornerRadius = 20
            albumScrim.frame = albumCardView.bounds
            albumScrim.layer?.cornerRadius = 20
            albumFallbackView.frame = CGRect(x: (artSize - 44) * 0.5, y: (artSize - 44) * 0.5, width: 44, height: 44)
            mediaControlsOverlay.frame = CGRect(x: (artSize - 178) * 0.5, y: (artSize - 58) * 0.5, width: 178, height: 58)

            volumePopoutPill.frame = CGRect(x: artSize + 12, y: (artSize - 170) * 0.5, width: 36, height: 170)
            volumePercentLabel.frame = CGRect(x: 0, y: 8, width: 36, height: 14)
            volumeTrackView.frame = CGRect(x: 6, y: 28, width: 24, height: 96)
            volumeMuteBtn.frame = CGRect(x: 2, y: 132, width: 32, height: 32)

            trackTitleLabel.font = NSFont.systemFont(ofSize: 18, weight: .bold)
            trackTitleLabel.alignment = .center
            trackTitleLabel.frame = CGRect(x: 32, y: artY + artSize + 14, width: size.width - 64, height: 24)
            trackArtistLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            trackArtistLabel.alignment = .center
            trackArtistLabel.frame = CGRect(x: 32, y: trackTitleLabel.frame.maxY + 2, width: size.width - 64, height: 18)

            let barW: CGFloat = min(280, size.width - 64)
            progressBarTrack.frame = CGRect(x: (size.width - barW) * 0.5, y: trackArtistLabel.frame.maxY + 12, width: barW, height: 5)
            currentTimeLabel.frame = CGRect(x: progressBarTrack.frame.minX, y: progressBarTrack.frame.maxY + 4, width: 80, height: 15)
            totalTimeLabel.frame = CGRect(x: progressBarTrack.frame.maxX - 80, y: progressBarTrack.frame.maxY + 4, width: 80, height: 15)

            let lyrY = totalTimeLabel.frame.maxY + 14
            lyricsViewport.frame = CGRect(x: 28, y: lyrY, width: size.width - 56, height: max(120, size.height - lyrY - 24))
        } else {
            let marginX: CGFloat = max(28.0, min(48.0, size.width * 0.035))
            let leftAreaW = isInstrumentalMode ? (size.width - marginX * 2) : (size.width - marginX * 2) * 0.44
            let artSize: CGFloat = max(180.0, min(380.0, min(leftAreaW - 60.0, size.height * 0.52)))
            let blockH: CGFloat = artSize + 22 + 32 + 22 + 16 + 6 + 16 + 15
            let topY = max(54.0, (size.height - blockH) * 0.5)
            let artX = marginX + (leftAreaW - artSize) * 0.5

            albumHoverZone.frame = CGRect(x: artX, y: topY, width: artSize + 62, height: artSize)
            albumCardView.frame = CGRect(x: 0, y: 0, width: artSize, height: artSize)
            let radius = max(16.0, min(28.0, artSize * 0.075))
            albumCardView.layer?.cornerRadius = radius
            albumImageView.frame = albumCardView.bounds
            albumImageView.layer?.cornerRadius = radius
            albumScrim.frame = albumCardView.bounds
            albumScrim.layer?.cornerRadius = radius
            albumFallbackView.frame = CGRect(x: (artSize - 64) * 0.5, y: (artSize - 64) * 0.5, width: 64, height: 64)
            mediaControlsOverlay.frame = CGRect(x: (artSize - 178) * 0.5, y: (artSize - 58) * 0.5, width: 178, height: 58)

            let volH = min(280.0, max(160.0, artSize * 0.74))
            volumePopoutPill.frame = CGRect(x: artSize + 16, y: (artSize - volH) * 0.5, width: 40, height: volH)
            volumePercentLabel.frame = CGRect(x: 0, y: 12, width: 40, height: 14)
            volumeTrackView.frame = CGRect(x: 8, y: 34, width: 24, height: max(80, volH - 90))
            volumeMuteBtn.frame = CGRect(x: 4, y: volH - 44, width: 32, height: 32)

            trackTitleLabel.font = NSFont.systemFont(ofSize: max(18, min(26, artSize * 0.07)), weight: .bold)
            trackTitleLabel.alignment = isInstrumentalMode ? .center : .left
            trackTitleLabel.frame = CGRect(x: artX, y: topY + artSize + 18, width: artSize, height: 34)
            trackArtistLabel.font = NSFont.systemFont(ofSize: max(13, min(16, artSize * 0.044)), weight: .medium)
            trackArtistLabel.alignment = isInstrumentalMode ? .center : .left
            trackArtistLabel.frame = CGRect(x: artX, y: trackTitleLabel.frame.maxY + 4, width: artSize, height: 22)

            progressBarTrack.frame = CGRect(x: artX, y: trackArtistLabel.frame.maxY + 14, width: artSize, height: 6)
            currentTimeLabel.frame = CGRect(x: artX, y: progressBarTrack.frame.maxY + 6, width: 90, height: 15)
            totalTimeLabel.frame = CGRect(x: artX + artSize - 90, y: progressBarTrack.frame.maxY + 6, width: 90, height: 15)

            let rightX = marginX + leftAreaW + 24
            let rightW = max(260, size.width - rightX - marginX)
            lyricsViewport.frame = CGRect(x: rightX, y: 52, width: rightW, height: max(180, size.height - 84))
        }
    }

    private func buildIntroHeroCard(size: NSSize) {
        introHeroCard.frame = CGRect(x: (size.width - 920) * 0.5, y: (size.height - 240) * 0.5, width: 920, height: 240)
        introHeroCard.wantsLayer = true
        introHeroCard.layer?.opacity = 0
        introHeroCard.isHidden = true
        introHeroCard.layer?.anchorPoint = .zero

        introHeroTitle.font = NSFont.systemFont(ofSize: 62, weight: .semibold)
        introHeroTitle.textColor = .white
        introHeroTitle.alignment = .center
        introHeroTitle.maximumNumberOfLines = 2
        introHeroTitle.preferredMaxLayoutWidth = 900
        introHeroTitle.frame = CGRect(x: 10, y: 10, width: 900, height: 150)
        introHeroTitle.wantsLayer = true
        introHeroTitle.layer?.shadowColor = NSColor.white.withAlphaComponent(0.35).cgColor
        introHeroTitle.layer?.shadowOpacity = 0.7
        introHeroTitle.layer?.shadowRadius = 22
        introHeroTitle.layer?.shadowOffset = .zero
        introHeroCard.addSubview(introHeroTitle)

        introHeroArtistPill.frame = CGRect(x: 340, y: 172, width: 240, height: 36)
        introHeroArtistPill.wantsLayer = true
        introHeroArtistPill.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 0.90).cgColor
        introHeroArtistPill.layer?.borderWidth = 1.0
        introHeroArtistPill.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
        introHeroArtistPill.layer?.cornerRadius = 18
        introHeroArtist.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        introHeroArtist.textColor = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)
        introHeroArtist.alignment = .center
        introHeroArtist.frame = CGRect(x: 18, y: 9, width: 204, height: 18)
        introHeroArtistPill.addSubview(introHeroArtist)
        introHeroCard.addSubview(introHeroArtistPill)

        rootView.addSubview(introHeroCard)
    }

    private func buildKineticCornerBadge(size: NSSize) {
        kineticCornerBadge.frame = CGRect(x: 36, y: size.height - 96, width: 272, height: 64)
        kineticCornerBadge.wantsLayer = true
        kineticCornerBadge.layer?.backgroundColor = NSColor(srgbRed: 0x0C / 255.0, green: 0x10 / 255.0, blue: 0x1A / 255.0, alpha: 0.84).cgColor
        kineticCornerBadge.layer?.cornerRadius = 18
        kineticCornerBadge.layer?.borderWidth = 1
        kineticCornerBadge.layer?.borderColor = NSColor.white.withAlphaComponent(0.21).cgColor
        kineticCornerBadge.isHidden = true
        kineticCornerBadge.layer?.opacity = 0

        kineticCornerImage.frame = CGRect(x: 12, y: 10, width: 44, height: 44)
        kineticCornerImage.wantsLayer = true
        kineticCornerImage.layer?.cornerRadius = 10
        kineticCornerImage.layer?.masksToBounds = true
        kineticCornerBadge.addSubview(kineticCornerImage)

        kineticCornerTitle.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        kineticCornerTitle.textColor = .white
        kineticCornerTitle.lineBreakMode = .byTruncatingTail
        kineticCornerTitle.frame = CGRect(x: 68, y: 10, width: 190, height: 18)
        kineticCornerBadge.addSubview(kineticCornerTitle)

        kineticCornerArtist.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        kineticCornerArtist.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        kineticCornerArtist.lineBreakMode = .byTruncatingTail
        kineticCornerArtist.frame = CGRect(x: 68, y: 28, width: 190, height: 15)
        kineticCornerBadge.addSubview(kineticCornerArtist)

        let miniTrack = NSView(frame: CGRect(x: 68, y: 48, width: 190, height: 4))
        miniTrack.wantsLayer = true
        miniTrack.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
        miniTrack.layer?.cornerRadius = 2
        miniTrack.layer?.masksToBounds = true
        kineticCornerProgressFill.colors = [currentPalette.highlight.cgColor, currentPalette.secondary.cgColor]
        kineticCornerProgressFill.startPoint = CGPoint(x: 0, y: 0.5)
        kineticCornerProgressFill.endPoint = CGPoint(x: 1, y: 0.5)
        kineticCornerProgressFill.frame = CGRect(x: 0, y: 0, width: 0, height: 4)
        miniTrack.layer?.addSublayer(kineticCornerProgressFill)
        kineticCornerBadge.addSubview(miniTrack)

        rootView.addSubview(kineticCornerBadge)
    }

    private func buildPacingPill(size: NSSize) {
        let pillW: CGFloat = min(560, max(340, size.width - 48))
        let pillH: CGFloat = 54
        pacingPill.frame = CGRect(x: (size.width - pillW) * 0.5, y: size.height - 86, width: pillW, height: pillH)
        pacingPill.wantsLayer = true
        pacingPill.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 0.94).cgColor
        pacingPill.layer?.cornerRadius = 27
        pacingPill.layer?.borderWidth = 1
        pacingPill.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        pacingPill.layer?.masksToBounds = true
        pacingPill.alphaValue = 0.0
        pacingPill.isHidden = true

        pacingSheenLayer.colors = [
            NSColor.clear.cgColor,
            NSColor.white.withAlphaComponent(0.18).cgColor,
            NSColor.clear.cgColor
        ]
        pacingSheenLayer.startPoint = CGPoint(x: 0, y: 0.2)
        pacingSheenLayer.endPoint = CGPoint(x: 1, y: 0.8)
        pacingSheenLayer.frame = CGRect(x: -140, y: 0, width: 120, height: pillH)
        pacingPill.layer?.addSublayer(pacingSheenLayer)

        let starPath = CGMutablePath()
        starPath.move(to: CGPoint(x: 9, y: 1))
        starPath.addQuadCurve(to: CGPoint(x: 17, y: 9), control: CGPoint(x: 10.6, y: 7.4))
        starPath.addQuadCurve(to: CGPoint(x: 9, y: 17), control: CGPoint(x: 10.6, y: 10.6))
        starPath.addQuadCurve(to: CGPoint(x: 1, y: 9), control: CGPoint(x: 7.4, y: 10.6))
        starPath.addQuadCurve(to: CGPoint(x: 9, y: 1), control: CGPoint(x: 7.4, y: 7.4))
        starPath.closeSubpath()
        pacingStarLayer.path = starPath
        pacingStarLayer.fillColor = NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0).cgColor
        pacingStarLayer.frame = CGRect(x: 18, y: 18, width: 18, height: 18)
        pacingPill.layer?.addSublayer(pacingStarLayer)

        pacingIconLabel.isHidden = true
        pacingPill.addSubview(pacingIconLabel)

        pacingHeadlineLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .bold)
        pacingHeadlineLabel.textColor = .white
        pacingPill.addSubview(pacingHeadlineLabel)

        pacingSubLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        pacingSubLabel.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        pacingPill.addSubview(pacingSubLabel)

        stylePillButton(pacingDontShowBtn, title: "Don't show again", action: #selector(onPacingDontShowClicked))
        pacingPill.addSubview(pacingDontShowBtn)

        pacingProgressLayer.backgroundColor = NSColor.white.withAlphaComponent(0.35).cgColor
        pacingPill.layer?.addSublayer(pacingProgressLayer)

        relayoutPacingPill(windowWidth: size.width, windowHeight: size.height)
        relayoutGpuNotice(windowWidth: size.width, windowHeight: size.height)

        let click = NSClickGestureRecognizer(target: self, action: #selector(onPacingPillClicked))
        pacingPill.addGestureRecognizer(click)
        rootView.addSubview(pacingPill)
    }

    private func relayoutPacingPill(windowWidth: CGFloat, windowHeight: CGFloat) {
        let pillW: CGFloat = min(560, max(360, windowWidth - 48))
        let pillH: CGFloat = 54
        pacingPill.frame = CGRect(x: (windowWidth - pillW) * 0.5, y: windowHeight - 86, width: pillW, height: pillH)
        pacingStarLayer.frame = CGRect(x: 18, y: 18, width: 18, height: 18)
        let btnW: CGFloat = 110
        let btnX = pillW - btnW - 14
        pacingDontShowBtn.frame = CGRect(x: btnX, y: 15, width: btnW, height: 24)
        let textW = max(140, btnX - 54)
        pacingHeadlineLabel.frame = CGRect(x: 44, y: 10, width: textW, height: 17)
        pacingSubLabel.frame = CGRect(x: 44, y: 28, width: textW, height: 15)
        pacingProgressLayer.frame = CGRect(x: 24, y: pillH - 3, width: pillW - 48, height: 2)
    }

    private func buildAmbientHost(size: NSSize) {
        ambientHost.frame = rootView.bounds
        ambientHost.wantsLayer = true
        ambientHost.layer?.backgroundColor = NSColor(srgbRed: 0x04 / 255.0, green: 0x05 / 255.0, blue: 0x07 / 255.0, alpha: 1.0).cgColor
        ambientHost.alphaValue = 0.0
        ambientHost.isHidden = true

        ambientGlowLayer.type = .radial
        ambientGlowLayer.frame = ambientHost.bounds
        ambientGlowLayer.colors = [
            NSColor.white.withAlphaComponent(0.08).cgColor,
            NSColor.white.withAlphaComponent(0.03).cgColor,
            NSColor.clear.cgColor
        ]
        ambientGlowLayer.locations = [0.0, 0.45, 1.0]
        ambientGlowLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        ambientGlowLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        ambientHost.layer?.addSublayer(ambientGlowLayer)

        ambientDustView.frame = ambientHost.bounds
        ambientDustView.wantsLayer = true
        ambientDustView.autoresizingMask = [.width, .height]
        ambientHost.addSubview(ambientDustView)

        ambientClockGlowLabel.alignment = .center
        ambientClockGlowLabel.textColor = NSColor.white.withAlphaComponent(0.28)
        ambientClockGlowLabel.wantsLayer = true
        ambientClockGlowLabel.layer?.masksToBounds = false
        ambientClockGlowLabel.layer?.shadowColor = NSColor.white.cgColor
        ambientClockGlowLabel.layer?.shadowRadius = 28
        ambientClockGlowLabel.layer?.shadowOpacity = 0.45
        ambientClockGlowLabel.layer?.shadowOffset = .zero
        ambientHost.addSubview(ambientClockGlowLabel)

        ambientClockLabel.alignment = .center
        ambientClockLabel.textColor = NSColor(srgbRed: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF5 / 255.0, alpha: 1.0)
        ambientHost.addSubview(ambientClockLabel)

        ambientDateLabel.alignment = .center
        ambientDateLabel.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        ambientHost.addSubview(ambientDateLabel)

        ambientPausedPill.wantsLayer = true
        ambientPausedPill.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        ambientPausedPill.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        ambientPausedPill.layer?.borderWidth = 1.0
        ambientPausedPill.layer?.cornerRadius = 15
        ambientPausedPill.isHidden = true
        ambientPausedLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        ambientPausedLabel.textColor = NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0)
        ambientPausedLabel.alignment = .center
        ambientPausedLabel.lineBreakMode = .byTruncatingTail
        ambientPausedPill.addSubview(ambientPausedLabel)

        let click = NSClickGestureRecognizer(target: self, action: #selector(onAmbientPausedPillClicked))
        ambientPausedPill.addGestureRecognizer(click)
        ambientHost.addSubview(ambientPausedPill)

        rootView.addSubview(ambientHost)
        updateAmbientLayout(width: Double(size.width), height: Double(size.height))
    }

    private func buildTopChrome(size: NSSize) {
        topChromeHost.frame = CGRect(x: 0, y: 0, width: size.width, height: 56)
        topChromeHost.wantsLayer = true
        topChromeHost.layer?.opacity = 0

        topModeBar.wantsLayer = true
        topModeBar.layer?.masksToBounds = true
        topModeBar.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 0.88).cgColor
        topModeBar.layer?.cornerRadius = 16
        topModeBar.layer?.borderWidth = 1
        topModeBar.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        let vibeTitle = NSTextField(labelWithString: "VIBE MODE")
        vibeTitle.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        vibeTitle.textColor = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)
        vibeTitle.frame = CGRect(x: 14, y: 12, width: 68, height: 14)
        topModeBar.addSubview(vibeTitle)

        styleHoverMenuPill(btnToggleLayoutMode, label: btnToggleLayoutLabel, title: "Mode: Split")
        styleHoverMenuPill(btnToggleKineticPreset, label: btnToggleKineticPresetLabel, title: "Style: \(getPresetLabel(kineticPreset))")
        stylePillButton(btnToggleFisheye, title: "Fisheye: \(settings.moonlightFisheyeEnabled ? "ON" : "OFF")", action: #selector(onToggleFisheyeClicked))
        stylePillButton(btnToggleSpotlightBackdrop, title: settings.spotlightBackdropMode == "FluidColor" ? "Backdrop: Fluid" : "Backdrop: HD Art", action: #selector(onToggleSpotlightBackdropClicked))
        stylePillButton(btnTogglePosterDim, title: settings.posterDimMode ? "Tone: Dim" : "Tone: Vivid", action: #selector(onTogglePosterDimClicked))
        styleHoverMenuPill(btnToggleVibe, label: btnToggleVibeLabel, title: "Vibe: \(kineticVibe)")
        stylePillButton(btnToggleAudioReactive, title: "Audio Reactive: ON", action: #selector(onToggleAudioReactiveClicked))
        stylePillButton(btnToggleThemeLyrics, title: "Theme Lyrics: \(settings.themeColoredLyrics ? "ON" : "OFF")", action: #selector(onToggleThemeLyricsClicked))

        topModeBar.addSubview(btnToggleLayoutMode)
        kineticControlsPanel.wantsLayer = true
        kineticControlsPanel.addSubview(btnToggleKineticPreset)
        kineticControlsPanel.addSubview(btnToggleFisheye)
        kineticControlsPanel.addSubview(btnToggleSpotlightBackdrop)
        kineticControlsPanel.addSubview(btnTogglePosterDim)
        kineticControlsPanel.addSubview(btnToggleVibe)
        topModeBar.addSubview(kineticControlsPanel)
        topModeBar.addSubview(btnToggleAudioReactive)
        topModeBar.addSubview(btnToggleThemeLyrics)
        topChromeHost.addSubview(topModeBar)

        // Right-aligned Obsidian window controls
        windowControlsBox.wantsLayer = true
        windowControlsBox.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 0.88).cgColor
        windowControlsBox.layer?.cornerRadius = 15
        windowControlsBox.layer?.borderWidth = 1
        windowControlsBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        windowControlsBox.onMouseEntered = { [weak self] in
            self?.isHoveringWindowControls = true
            self?.showTopChrome()
        }
        windowControlsBox.onMouseExited = { [weak self] in
            self?.isHoveringWindowControls = false
            self?.showTopChrome()
        }

        styleWindowButton(btnWinFullscreen, symbol: "arrow.up.left.and.arrow.down.right", action: #selector(onWinFullscreenClicked), label: "Fullscreen", isClose: false)
        styleWindowButton(btnWinMinimize, symbol: "minus", action: #selector(onWinMinimizeClicked), label: "Minimize", isClose: false)
        styleWindowButton(btnWinMaximize, symbol: "square", action: #selector(onWinMaximizeClicked), label: "Maximize", isClose: false)
        styleWindowButton(btnWinClose, symbol: "xmark", action: #selector(onExitClicked), label: "Close Visualizer", isClose: true)
        btnWinClose.toolTip = "Close Visualizer (Cmd+W / Esc)"
        btnWinMinimize.toolTip = "Minimize (Cmd+M)"

        [btnWinFullscreen, btnWinMinimize, btnWinMaximize, btnWinClose].forEach { windowControlsBox.addSubview($0) }
        topChromeHost.addSubview(windowControlsBox)

        rootView.addSubview(topChromeHost)
    }

    private func buildHoverMenuOverlay(size: NSSize) {
        hoverMenuOverlay.frame = CGRect(origin: .zero, size: size)
        hoverMenuOverlay.wantsLayer = true
        hoverMenuOverlay.isHidden = true

        hoverMenuBox.wantsLayer = true
        hoverMenuBox.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 0.96).cgColor
        hoverMenuBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
        hoverMenuBox.layer?.borderWidth = 1.0
        hoverMenuBox.layer?.cornerRadius = 12
        hoverMenuBox.layer?.shadowColor = NSColor.black.cgColor
        hoverMenuBox.layer?.shadowRadius = 18
        hoverMenuBox.layer?.shadowOpacity = 0.70

        hoverMenuBox.onMouseEntered = { [weak self] in
            self?.menuLeaveTimer?.invalidate()
        }
        hoverMenuBox.onMouseExited = { [weak self] in
            self?.startMenuLeaveTimer()
        }
        hoverMenuOverlay.addSubview(hoverMenuBox)
        rootView.addSubview(hoverMenuOverlay)
    }

    private func relayoutAll(size: NSSize) {
        rootView.frame = CGRect(origin: .zero, size: size)
        tintedBackground.frame = rootView.bounds
        backgroundOrbsHost.frame = rootView.bounds
        frostedOverlay.frame = rootView.bounds
        vignetteLayer.frame = rootView.bounds
        posterBackdrop.frame = rootView.bounds
        kineticViewportView.frame = rootView.bounds
        landscapeLayout.frame = rootView.bounds

        moonlightHost.frame = rootView.bounds
        moonlightLensVignette.frame = moonlightHost.bounds
        moonlightVignetteLayer.frame = moonlightLensVignette.bounds
        updateMoonlightMargin(w: Double(size.width), h: Double(size.height))

        spotlightFogRenderer?.onResize(width: Double(size.width), height: Double(size.height))
        liveCodeRenderer?.onResize(width: Double(size.width), height: Double(size.height))

        bottomMarqueeHost.frame = CGRect(x: 0, y: size.height - 164, width: size.width, height: 140)
        introHeroCard.frame = CGRect(x: (size.width - 920) * 0.5, y: (size.height - 240) * 0.5, width: 920, height: 240)
        kineticCornerBadge.frame = CGRect(x: 36, y: size.height - 96, width: 272, height: 64)

        relayoutPacingPill(windowWidth: size.width, windowHeight: size.height)
        relayoutGpuNotice(windowWidth: size.width, windowHeight: size.height)

        ambientHost.frame = rootView.bounds
        updateAmbientLayout(width: Double(size.width), height: Double(size.height))

        topChromeHost.frame = CGRect(x: 0, y: 0, width: size.width, height: 58)
        hoverMenuOverlay.frame = rootView.bounds
        layoutSplitGeometry(size: size)
        relayoutTopModeBar(windowWidth: size.width)
    }

    private func pillWidth(for text: String, minWidth: CGFloat = 76) -> CGFloat {
        let measured = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)])
        return max(minWidth, ceil(measured.width) + 22)
    }

    private func relayoutTopModeBar(windowWidth: CGFloat) {
        var x: CGFloat = 86
        let layoutW = pillWidth(for: btnToggleLayoutLabel.stringValue, minWidth: 96)
        btnToggleLayoutMode.frame = CGRect(x: x, y: 6, width: layoutW, height: 26)
        btnToggleLayoutLabel.frame = CGRect(x: 8, y: 5, width: layoutW - 16, height: 16)
        x += layoutW + 6

        if isKineticMode {
            kineticControlsPanel.isHidden = false
            var kx: CGFloat = 0
            let presetW = pillWidth(for: btnToggleKineticPresetLabel.stringValue, minWidth: 110)
            btnToggleKineticPreset.frame = CGRect(x: kx, y: 0, width: presetW, height: 26)
            btnToggleKineticPresetLabel.frame = CGRect(x: 8, y: 5, width: presetW - 16, height: 16)
            kx += presetW + 6

            if isMoonlightActive {
                let fishW = pillWidth(for: btnToggleFisheye.title, minWidth: 82)
                btnToggleFisheye.isHidden = false
                btnToggleFisheye.frame = CGRect(x: kx, y: 0, width: fishW, height: 26)
                kx += fishW + 6
            } else {
                btnToggleFisheye.isHidden = true
            }

            if kineticPreset == "SpotlightFog" {
                let bgW = pillWidth(for: btnToggleSpotlightBackdrop.title, minWidth: 104)
                btnToggleSpotlightBackdrop.isHidden = false
                btnToggleSpotlightBackdrop.frame = CGRect(x: kx, y: 0, width: bgW, height: 26)
                kx += bgW + 6
            } else {
                btnToggleSpotlightBackdrop.isHidden = true
            }

            if kineticPreset == "Poster" {
                let toneW = pillWidth(for: btnTogglePosterDim.title, minWidth: 82)
                btnTogglePosterDim.isHidden = false
                btnTogglePosterDim.frame = CGRect(x: kx, y: 0, width: toneW, height: 26)
                kx += toneW + 6
            } else {
                btnTogglePosterDim.isHidden = true
            }

            let vibeW = pillWidth(for: btnToggleVibeLabel.stringValue, minWidth: 78)
            btnToggleVibe.frame = CGRect(x: kx, y: 0, width: vibeW, height: 26)
            btnToggleVibeLabel.frame = CGRect(x: 8, y: 5, width: vibeW - 16, height: 16)
            kx += vibeW
            kineticControlsPanel.frame = CGRect(x: x, y: 6, width: kx, height: 26)
            x += kx + 6
        } else {
            kineticControlsPanel.isHidden = true
        }

        let audioW = pillWidth(for: btnToggleAudioReactive.title, minWidth: 120)
        btnToggleAudioReactive.frame = CGRect(x: x, y: 6, width: audioW, height: 26)
        x += audioW + 6
        let themeW = pillWidth(for: btnToggleThemeLyrics.title, minWidth: 114)
        btnToggleThemeLyrics.frame = CGRect(x: x, y: 6, width: themeW, height: 26)
        x += themeW + 12

        // Window controls right side
        var wx: CGFloat = 8
        btnWinFullscreen.frame = CGRect(x: wx, y: 4, width: 26, height: 26); wx += 28
        btnWinMinimize.frame = CGRect(x: wx, y: 4, width: 26, height: 26); wx += 28
        if !btnWinMaximize.isHidden {
            btnWinMaximize.frame = CGRect(x: wx, y: 4, width: 26, height: 26); wx += 28
        }
        btnWinClose.frame = CGRect(x: wx, y: 4, width: 26, height: 26); wx += 34
        windowControlsBox.frame = CGRect(x: windowWidth - wx - 16, y: 14, width: wx, height: 34)

        let barRight = windowControlsBox.frame.minX - 12
        let barW = min(x, max(240, barRight - 16))
        topModeBar.frame = CGRect(x: max(16, (windowWidth - barW) * 0.5), y: 12, width: barW, height: 38)
        if topModeBar.frame.maxX > barRight {
            topModeBar.frame.origin.x = max(16, barRight - barW)
        }
    }

    private func makeCircleIconButton(symbol: String, size: CGFloat, iconPt: CGFloat, action: Selector) -> NSButton {
        let btn = NSButton(frame: CGRect(origin: .zero, size: CGSize(width: size, height: size)))
        styleCircleIconButton(btn, symbol: symbol, iconPt: iconPt, action: action)
        return btn
    }

    private func styleCircleIconButton(_ btn: NSButton, symbol: String, iconPt: CGFloat, action: Selector) {
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.20).cgColor
        btn.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        btn.layer?.borderWidth = 1
        btn.layer?.cornerRadius = btn.frame.width * 0.5
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            btn.image = img.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: iconPt, weight: .semibold))
            btn.contentTintColor = .white
        }
        btn.target = self
        btn.action = action
    }

    private static func logControlsDebug(_ msg: String) {
        guard CommandLine.arguments.contains("--debug-controls") else { return }
        let line = "[ControlsDebug] \(msg)\n"
        fputs(line, stderr)
        let path = "/tmp/lyrical_controls_debug.log"
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: path), let fh = try? FileHandle(forWritingTo: URL(fileURLWithPath: path)) {
                _ = try? fh.seekToEnd()
                try? fh.write(contentsOf: data)
                try? fh.close()
            } else {
                try? data.write(to: URL(fileURLWithPath: path))
            }
        }
    }

    private func styleWindowButton(_ btn: WindowControlButton, symbol: String, action: Selector, label: String, isClose: Bool) {
        btn.debugName = label
        btn.onDebugLog = { Self.logControlsDebug($0) }
        btn.isBordered = false
        btn.isCloseButton = isClose
        btn.wantsLayer = true
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: label) {
            btn.image = img.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold))
        }
        btn.setAccessibilityRole(.button)
        btn.setAccessibilityLabel(label)
        btn.target = self
        btn.action = action
        btn.onHoverChanged = { [weak self] hovered in
            self?.isHoveringWindowControls = hovered
            self?.showTopChrome()
        }
        btn.updateAppearance()
    }

    private func styleHoverMenuPill(_ pill: HoverTrackingView, label: NSTextField, title: String) {
        pill.wantsLayer = true
        pill.layer?.masksToBounds = true
        pill.layer?.cornerRadius = 8
        pill.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.11).cgColor
        pill.layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
        pill.layer?.borderWidth = 1.0

        label.stringValue = title
        label.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        label.textColor = NSColor(srgbRed: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF5 / 255.0, alpha: 1.0)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.frame = CGRect(x: 8, y: 5, width: 100, height: 16)
        pill.addSubview(label)
    }

    private func stylePillButton(_ btn: NSButton, title: String, action: Selector) {
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 8
        btn.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.11).cgColor
        btn.layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
        btn.layer?.borderWidth = 1.0
        setButtonTitle(btn, title)
        btn.target = self
        btn.action = action
    }

    private func setButtonTitle(_ btn: NSButton, _ title: String) {
        btn.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor(srgbRed: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF5 / 255.0, alpha: 1.0)
            ]
        )
    }

    // MARK: - Wiring & Hover Dropdown Menus

    private func wireEvents() {
        volumeService.onVolumeChanged = { [weak self] vol, muted in
            self?.updateVolumeUI(volume: vol, isMuted: muted)
        }

        progressBarTrack.onSeekRatio = { [weak self] ratio in
            guard let self = self, self.mediaService.currentTrack.duration > 0 else { return }
            self.mediaService.trySeek(to: self.mediaService.currentTrack.duration * ratio)
        }

        albumHoverZone.onMouseEntered = { [weak self] in self?.showHoverControls() }
        albumHoverZone.onMouseExited = { [weak self] in self?.startHoverLeaveTimer() }
        albumHoverZone.onScrollWheel = { [weak self] ev in
            let delta: Float = ev.scrollingDeltaY > 0 ? 0.03 : -0.03
            self?.volumeService.stepVolume(delta)
            if let v = self?.volumeService {
                self?.updateVolumeUI(volume: v.volume, isMuted: v.isMuted)
            }
        }

        volumeTrackView.onDragStateChanged = { [weak self] dragging in
            self?.isDraggingVolume = dragging
            if !dragging { self?.startHoverLeaveTimer() }
        }
        volumeTrackView.onVolumeRatioChanged = { [weak self] ratio in
            guard let self = self else { return }
            self.volumeService.volume = Float(ratio)
            if self.volumeService.isMuted && ratio > 0.01 {
                self.volumeService.isMuted = false
            }
            self.updateVolumeUI(volume: Float(ratio), isMuted: self.volumeService.isMuted)
        }

        // Wire hover dropdown pills
        for pill in [btnToggleLayoutMode, btnToggleKineticPreset, btnToggleVibe] {
            pill.onMouseEntered = { [weak self, weak pill] in
                guard let self = self, let pill = pill else { return }
                self.openHoverMenu(pill: pill)
            }
            pill.onMouseExited = { [weak self] in
                self?.startMenuLeaveTimer()
            }
            let tap = NSClickGestureRecognizer(target: self, action: #selector(onHoverMenuPillTapped(_:)))
            pill.addGestureRecognizer(tap)
        }

        mouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] ev in
            guard let self = self, ev.window === self else { return ev }
            if ev.type == .mouseMoved {
                self.handleMouseMoved()
                return ev
            }
            return self.handleChromeDragEvent(ev)
        }
    }

    private func handleChromeDragEvent(_ event: NSEvent) -> NSEvent? {
        guard !isFullscreen else { return event }
        let loc = event.locationInWindow
        let topZoneY = frame.height - 48.0 // Cocoa bottom-up locationInWindow: top chrome is >= frame.height - 48
        switch event.type {
        case .leftMouseDown:
            if loc.y >= topZoneY {
                let hit = rootView.hitTest(loc)
                let boxLoc = rootView.convert(loc, from: nil)
                Self.logControlsDebug("handleChromeDragEvent down loc=\(loc) boxFrame=\(windowControlsBox.frame) topModeFrame=\(topModeBar.frame) hit=\(String(describing: hit)) isMovable=\(isMovableByWindowBackground)")
                if let hit {
                    let isInteractiveControl = hit is NSButton
                        || hit.isDescendant(of: topModeBar)
                        || hit.isDescendant(of: windowControlsBox)
                        || (!hoverMenuOverlay.isHidden && hit.isDescendant(of: hoverMenuBox))
                    Self.logControlsDebug("hitTest interactive=\(isInteractiveControl) inControlsBox=\(hit.isDescendant(of: windowControlsBox)) boxLoc=\(boxLoc)")
                    if isInteractiveControl {
                        return event
                    }
                }
                isDraggingWindowChrome = true
                chromeDragStartMouse = NSEvent.mouseLocation
                chromeDragStartOrigin = frame.origin
                return nil
            }
            return event
        case .leftMouseDragged:
            guard isDraggingWindowChrome else { return event }
            let cur = NSEvent.mouseLocation
            setFrameOrigin(NSPoint(
                x: chromeDragStartOrigin.x + (cur.x - chromeDragStartMouse.x),
                y: chromeDragStartOrigin.y + (cur.y - chromeDragStartMouse.y)
            ))
            return nil
        case .leftMouseUp:
            if isDraggingWindowChrome {
                isDraggingWindowChrome = false
                if !windowedIsMaximized { normalRect = frame }
                saveWindowPlacement()
                return nil
            }
            return event
        default:
            return event
        }
    }

    @objc private func onHoverMenuPillTapped(_ recognizer: NSClickGestureRecognizer) {
        guard let pill = recognizer.view as? HoverTrackingView else { return }
        if openMenuPill !== pill {
            openHoverMenu(pill: pill)
        } else if ProcessInfo.processInfo.systemUptime - menuOpenedAt > 0.4 {
            closeHoverMenu()
        }
    }

    private func startMenuLeaveTimer() {
        menuLeaveTimer?.invalidate()
        menuLeaveTimer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: false) { [weak self] _ in
            self?.closeHoverMenu()
        }
    }

    private func openHoverMenu(pill: HoverTrackingView) {
        menuLeaveTimer?.invalidate()
        if openMenuPill === pill { return }
        openMenuPill = pill
        menuOpenedAt = ProcessInfo.processInfo.systemUptime
        showTopChrome()

        hoverMenuBox.subviews.forEach { $0.removeFromSuperview() }

        var entries: [(label: String, selected: Bool, action: () -> Void)] = []
        if pill === btnToggleLayoutMode {
            entries = [
                ("Split", !isKineticMode, { [weak self] in self?.applyLayoutMode(isKinetic: false) }),
                ("Kinetic", isKineticMode, { [weak self] in self?.applyLayoutMode(isKinetic: true) })
            ]
        } else if pill === btnToggleKineticPreset {
            let options: [(String, String)] = [
                ("MoonlightBloom", AppSettings.moonlightBloomStyle),
                ("LiveCode", "LiveCode"),
                ("Editorial", "Editorial"),
                ("Poster", "Poster"),
                ("SpotlightFog", "SpotlightFog")
            ]
            entries = options.map { preset, label in
                (label, isKineticMode && kineticPreset == preset, { [weak self] in
                    self?.selectKineticStyle(preset)
                })
            }
        } else {
            entries = ["Auto", "Calm", "Rap", "Pop"].map { v in
                (v, kineticVibe == v, { [weak self] in self?.setKineticVibe(v) })
            }
        }

        let itemH: CGFloat = 30
        let menuW: CGFloat = 176
        let menuH = CGFloat(entries.count) * itemH + 12

        for (i, entry) in entries.enumerated() {
            let btn = HoverMenuItemButton(title: entry.label, selected: entry.selected) { [weak self] in
                self?.closeHoverMenu()
                entry.action()
            }
            btn.frame = CGRect(x: 6, y: 6 + CGFloat(i) * itemH, width: menuW - 12, height: itemH)
            hoverMenuBox.addSubview(btn)
        }

        let pillFrameInRoot = rootView.convert(pill.bounds, from: pill)
        let menuX = max(12.0, min(frame.width - menuW - 12.0, pillFrameInRoot.minX))
        let menuY = pillFrameInRoot.maxY + 4.0
        hoverMenuBox.frame = CGRect(x: menuX, y: menuY, width: menuW, height: menuH)
        hoverMenuOverlay.isHidden = false
    }

    private func closeHoverMenu() {
        menuLeaveTimer?.invalidate()
        openMenuPill = nil
        hoverMenuOverlay.isHidden = true
    }

    private func handleMouseMoved() {
        showTopChrome()
    }

    private func showTopChrome() {
        NSCursor.unhide()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            topChromeHost.animator().alphaValue = 1.0
            topChromeHost.layer?.opacity = 1.0
        }
        modeBarHideTimer?.invalidate()
        modeBarHideTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
            guard let self = self, self.openMenuPill == nil, !self.isHoveringWindowControls else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                self.topChromeHost.animator().alphaValue = 0.0
            }
            if self.isFullscreen {
                NSCursor.setHiddenUntilMouseMoves(true)
            }
        }
    }

    // MARK: - Track, High-Res Art, Palette, and Lyrics

    private func handleTrackChanged(_ track: TrackInfo) {
        let nextKey = track.isValid ? track.cacheKey : nil
        if let nextKey, nextKey == currentTrackKey {
            applyTrackMetadata(track)
            updateArtworkFromMainWindow(track)
            return
        }
        currentTrackKey = nextKey
        introShownTrackKey = nil
        introTimerDismissed = false
        introDismissTimer?.invalidate()
        introDismissTimer = nil

        lyricsFetchTask?.cancel()
        artworkFetchTask?.cancel()
        resetKineticWorld()
        isLyricsFetching = true

        if !track.isValid {
            isLyricsFetching = false
            applyTrackMetadata(track)
            currentLyrics = .empty()
            rebuildLyricsViews()
            setInstrumentalMode(true)
            applyLayoutMode(isKinetic: isKineticMode)
            applyPaletteImmediate(.default())
            return
        }

        applyTrackMetadata(track)
        liveCodeRenderer?.updateTrack(track)
        paletteUpdateId += 1
        let myId = paletteUpdateId

        if let thumb = track.thumbnail {
            let pal = ColorExtractor.extractPalette(from: thumb)
            applyPaletteImmediate(pal)
        } else {
            applyPaletteImmediate(.default())
        }

        // Fetch crisp 1200x1200 artwork asynchronously for Split + LiveCode + SpotlightFog
        artworkFetchTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            let hd = await self.highResArtworkService.fetchHighResArtwork(artist: track.artist, title: track.title)
            guard !Task.isCancelled, myId == self.paletteUpdateId, let hd = hd else { return }
            self.albumImageView.image = hd
            self.kineticCornerImage.image = hd
            self.albumFallbackView.isHidden = true
            self.spotlightFogRenderer?.updateHdAlbumArt(hd)
            self.liveCodeRenderer?.updateHdAlbumArt(hd)
        }

        lyricsFetchTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            let doc = await self.lyricsService.getLyrics(for: track) { upgraded in
                DispatchQueue.main.async {
                    guard myId == self.paletteUpdateId, !Task.isCancelled else { return }
                    self.currentLyrics = upgraded
                    self.rebuildLyricsViews(isLateUpgrade: true)
                    self.setInstrumentalMode(!upgraded.hasSyncedLyrics)
                }
            }
            guard !Task.isCancelled, myId == self.paletteUpdateId else { return }
            self.isLyricsFetching = false
            self.currentLyrics = doc
            self.rebuildLyricsViews()
            self.setInstrumentalMode(!doc.hasSyncedLyrics)
            self.applyLayoutMode(isKinetic: self.isKineticMode)
        }
    }

    private func applyTrackMetadata(_ track: TrackInfo) {
        marqueeTrackView.subviews.forEach { $0.removeFromSuperview() }

        guard track.isValid else {
            trackTitleLabel.stringValue = "No Track Playing"
            trackArtistLabel.stringValue = "Play music in Spotify, Apple Music, or browser"
            kineticCornerTitle.stringValue = "No Track Playing"
            kineticCornerArtist.stringValue = "Play music in Spotify, Apple Music, or browser"
            introHeroTitle.stringValue = "NO TRACK PLAYING"
            introHeroArtist.stringValue = "SELECT MUSIC"
            albumImageView.image = nil
            kineticCornerImage.image = nil
            albumFallbackView.isHidden = false
            progressBarFill.frame.size.width = 0
            kineticCornerProgressFill.frame.size.width = 0
            currentTimeLabel.stringValue = "0:00"
            totalTimeLabel.stringValue = "0:00"
            return
        }

        trackTitleLabel.stringValue = track.title
        trackArtistLabel.stringValue = track.artist
        kineticCornerTitle.stringValue = track.title
        kineticCornerArtist.stringValue = track.artist
        introHeroTitle.stringValue = track.title.uppercased()
        let artistAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0),
            .kern: 3.0
        ]
        let artistUpper = track.artist.uppercased()
        introHeroArtist.attributedStringValue = NSAttributedString(string: artistUpper, attributes: artistAttrs)
        let aMeasured = (artistUpper as NSString).size(withAttributes: artistAttrs)
        let aPillW = max(130.0, min(680.0, ceil(aMeasured.width) + 40.0))
        introHeroArtistPill.frame = CGRect(x: (920.0 - aPillW) * 0.5, y: 172, width: aPillW, height: 36)
        introHeroArtist.frame = CGRect(x: 16, y: 9, width: aPillW - 32, height: 18)
        totalTimeLabel.stringValue = Self.formatTime(track.duration)

        let unit = "\(track.title.uppercased())   —   "
        let font = NSFont(name: "Arial Black", size: 96) ?? NSFont.systemFont(ofSize: 96, weight: .black)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .strokeColor: NSColor.white,
            .strokeWidth: 2.0,
            .foregroundColor: NSColor.clear
        ]
        let measured = (unit as NSString).size(withAttributes: attrs)
        marqueeSingleWidth = max(200.0, Double(ceil(measured.width)))

        for i in 0..<6 {
            let tf = NSTextField(labelWithString: "")
            tf.attributedStringValue = NSAttributedString(string: unit, attributes: attrs)
            tf.isBezeled = false; tf.drawsBackground = false; tf.isEditable = false
            tf.frame = CGRect(x: CGFloat(i) * CGFloat(marqueeSingleWidth), y: 10, width: CGFloat(marqueeSingleWidth), height: ceil(measured.height) + 10)
            marqueeTrackView.addSubview(tf)
        }

        if let thumb = track.thumbnail {
            albumImageView.image = thumb
            kineticCornerImage.image = thumb
            albumFallbackView.isHidden = true
            spotlightFogRenderer?.updateAlbumArt(thumb, palette: currentPalette)
            liveCodeRenderer?.updateAlbumArt(thumb, palette: currentPalette)
        } else {
            albumImageView.image = nil
            kineticCornerImage.image = nil
            albumFallbackView.isHidden = false
        }
    }

    func applyPaletteImmediate(_ palette: VibePalette) {
        currentPalette = palette
        themedColors = Self.computeLyricColors(palette: palette, enabled: settings.themeColoredLyrics)
        FluidLyricWaveHelper.applyLyricColors(visuals: vibeVisuals, colors: themedColors, isGamingMode: false)
        applyThemeToMoonlight()
        spotlightFogRenderer?.updatePalette(palette)
        liveCodeRenderer?.updatePalette(palette)

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.8)
        tintedBackground.layer?.backgroundColor = palette.darkAnchor.cgColor
        let orbCols = [
            palette.primary,
            palette.secondary,
            palette.accent,
            palette.highlight,
            palette.colors.count > 4 ? palette.colors[4] : palette.primary
        ]
        for (i, orb) in orbs.enumerated() where i < orbCols.count {
            let c = orbCols[i]
            orb.colors = [c.cgColor, c.withAlphaComponent(0.0).cgColor]
        }
        albumCardView.layer?.shadowColor = palette.primary.cgColor
        progressBarFill.colors = [palette.highlight.cgColor, palette.secondary.cgColor]
        kineticCornerProgressFill.colors = [palette.highlight.cgColor, palette.secondary.cgColor]
        introHeroArtistPill.layer?.backgroundColor = palette.accent.cgColor
        volumeFillBar.layer?.backgroundColor = palette.primary.cgColor
        volumeFillBar.layer?.shadowColor = palette.primary.cgColor
        CATransaction.commit()
    }

    private func setInstrumentalMode(_ instrumental: Bool) {
        guard isInstrumentalMode != instrumental else { return }
        isInstrumentalMode = instrumental
        lyricsViewport.isHidden = instrumental
        layoutSplitGeometry(size: frame.size)
    }

    private func rebuildLyricsViews(isLateUpgrade: Bool = false) {
        moonlightRenderer?.wordLeadMs = settings.moonlightWordLeadMs
        moonlightRenderer?.updateLyrics(currentLyrics, preserveActivePhrase: isLateUpgrade)
        spotlightFogRenderer?.updateLyrics(currentLyrics)
        liveCodeRenderer?.updateLyrics(currentLyrics)

        lyricsViewport.canvasView.subviews.forEach { $0.removeFromSuperview() }
        vibeVisuals.removeAll()
        currentActiveIndex = -1

        guard currentLyrics.hasSyncedLyrics else { return }

        let vw = max(260.0, Double(lyricsViewport.bounds.width) - 30.0)
        let fontSize = isPortraitMode ? 26.0 : 34.0
        let scale = backingScaleFactor
        let lines = currentLyrics.lines

        for i in 0..<lines.count {
            let line = lines[i]
            let prevEnd = i > 0 ? lines[i - 1].endTime : 0.0
            let hasInterlude = (line.timestamp - prevEnd) >= 4.0
            let nextStart = (i + 1 < lines.count) ? lines[i + 1].timestamp : line.endTime
            let gap = nextStart - line.timestamp
            let calcLineEnd: TimeInterval = (gap > 0 && gap <= 10.0)
                ? nextStart
                : (line.timestamp + (gap > 0 ? 10.0 : (line.duration > 0 ? line.duration : 4.0)))

            let item = FluidLyricWaveHelper.buildLineVisual(
                line: line,
                centered: false,
                viewportWidth: vw,
                fontSize: fontSize,
                showSubLines: settings.showSubLines,
                colors: themedColors,
                isGamingMode: false,
                backingScale: scale
            ) { [weak self] tappedLine in
                self?.mediaService.trySeek(to: tappedLine.timestamp)
            }
            item.hasPrecedingInterlude = hasInterlude
            item.interludeStart = prevEnd
            item.interludeEnd = line.timestamp
            item.lineEndMs = calcLineEnd * 1000.0
            vibeVisuals.append(item)
            lyricsViewport.canvasView.addSubview(item.container)
        }

        let slot = FluidLyricWaveHelper.buildInterludeSlot(
            centered: false,
            viewportWidth: vw,
            orbSize: 14.0,
            spacing: 18.0,
            accentColor: currentPalette.primary,
            isGamingMode: false
        )
        interludeSlot = slot
        lyricsViewport.canvasView.addSubview(slot.container)

        FluidLyricWaveHelper.computeStaticLayout(
            visuals: vibeVisuals,
            interludeSlot: slot,
            lineGap: 32.0,
            interludeHeight: 44.0,
            interludeGap: 32.0,
            minHeight: 32.0
        )
    }

    // MARK: - Ambient Idle Mode (Paused Clock + Dust)

    private func initAmbient() {
        for _ in 0..<40 {
            let mote = AmbientDustMote()
            dustMotes.append(mote)
            ambientDustView.layer?.addSublayer(mote.layer)
        }
        updateAmbientForPlayback(mediaService.isPlaying)
    }

    private func updateAmbientForPlayback(_ isPlaying: Bool) {
        if isPlaying {
            ambientDelayTimer?.invalidate()
            ambientDelayTimer = nil
            exitAmbient()
        } else if !isAmbient && ambientDelayTimer == nil {
            ambientDelayTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
                guard let self = self else { return }
                self.ambientDelayTimer = nil
                if !self.mediaService.isPlaying {
                    self.enterAmbient()
                }
            }
        }
    }

    private func enterAmbient() {
        guard !isAmbient, !isClosingWindow else { return }
        isAmbient = true
        ambientRun += 1
        let myRun = ambientRun
        ambientLastFrame = ProcessInfo.processInfo.systemUptime
        refreshAmbientText(force: true)
        ambientHost.isHidden = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.70
            ambientHost.animator().alphaValue = 1.0
        }, completionHandler: { [weak self] in
            if self?.ambientRun == myRun {
                self?.ambientCoversStage = true
            }
        })
    }

    private func exitAmbient() {
        guard isAmbient else { return }
        isAmbient = false
        ambientCoversStage = false
        ambientRun += 1
        let myRun = ambientRun
        lastFrameTimestamp = ProcessInfo.processInfo.systemUptime
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.45
            ambientHost.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            if self?.ambientRun == myRun {
                self?.ambientHost.isHidden = true
            }
        })
    }

    private func updateAmbientFrame(now: TimeInterval) -> Bool {
        guard !ambientHost.isHidden else { return false }
        let dt = max(0.0, min(0.1, now - ambientLastFrame))
        ambientLastFrame = now
        let w = Double(ambientDustView.bounds.width)
        let h = Double(ambientDustView.bounds.height)
        for mote in dustMotes {
            mote.update(dt: dt, width: w, height: h)
        }
        refreshAmbientText(force: false)
        return ambientCoversStage
    }

    private func refreshAmbientText(force: Bool) {
        let now = Date()
        let minute = Calendar.current.component(.minute, from: now)
        if force || minute != ambientShownMinute {
            ambientShownMinute = minute
            let tf = DateFormatter()
            tf.locale = Locale(identifier: "en_US_POSIX")
            tf.dateFormat = "HH:mm"
            let timeStr = tf.string(from: now)
            ambientClockLabel.stringValue = timeStr
            ambientClockGlowLabel.stringValue = timeStr

            let df = DateFormatter()
            df.dateFormat = "EEEE, MMMM d"
            ambientDateLabel.stringValue = df.string(from: now)
        }

        let track = mediaService.currentTrack
        let label = track.isValid ? "Paused \u{2022} \(track.title)" : ""
        if ambientPausedLabel.stringValue != label {
            ambientPausedLabel.stringValue = label
            ambientPausedPill.isHidden = label.isEmpty
            updateAmbientPausedPillFrame(width: Double(frame.width), height: Double(frame.height))
        }
    }

    private func updateAmbientPausedPillFrame(width w: Double, height h: Double) {
        let label = ambientPausedLabel.stringValue
        guard !label.isEmpty else { return }
        let measured = (label as NSString).size(withAttributes: [.font: ambientPausedLabel.font ?? NSFont.systemFont(ofSize: 12.5, weight: .medium)])
        let pw = min(max(130.0, ceil(measured.width) + 32.0), max(200.0, CGFloat(w * 0.6)))
        ambientPausedPill.frame = CGRect(x: (CGFloat(w) - pw) * 0.5, y: CGFloat(h) - 66.0, width: pw, height: 30)
        ambientPausedLabel.frame = CGRect(x: 14, y: 6, width: pw - 28, height: 18)
    }

    private func updateAmbientLayout(width w: Double, height h: Double) {
        guard w > 40, h > 40 else { return }
        ambientGlowLayer.frame = ambientHost.bounds
        let size = max(48.0, min(420.0, min(w * 0.215, h * 0.34)))
        let clockFont = NSFont(name: "ArialRoundedMTBold", size: CGFloat(size))
            ?? NSFont.monospacedDigitSystemFont(ofSize: CGFloat(size), weight: .bold)
        ambientClockLabel.font = clockFont
        ambientClockGlowLabel.font = clockFont
        ambientClockGlowLabel.layer?.shadowRadius = max(12.0, min(44.0, size * 0.14))

        let clockH = ceil(size * 1.15)
        let dateSize = max(13.0, min(34.0, size * 0.105))
        let dateFont = NSFont.systemFont(ofSize: dateSize, weight: .medium)
        ambientDateLabel.font = dateFont
        let dateH = ceil(dateSize * 1.4)

        let centerY = (h - clockH - dateH - 12.0) * 0.5
        ambientClockGlowLabel.frame = CGRect(x: 0, y: centerY, width: w, height: clockH)
        ambientClockLabel.frame = CGRect(x: 0, y: centerY, width: w, height: clockH)
        ambientDateLabel.frame = CGRect(x: 0, y: centerY + clockH + 4, width: w, height: dateH)

        updateAmbientPausedPillFrame(width: w, height: h)
    }

    // MARK: - Dynamic Word Pacing Pill

    private func updatePacingPill(isKinetic: Bool) {
        if !isKinetic {
            hidePacingPill()
        } else if !pacingShownForKinetic {
            showPacingPill()
        }
        pacingShownForKinetic = isKinetic
    }

    private func showPacingPill() {
        hidePacingPill()
        guard settings.showKineticPacingPill else { return }

        pacingPill.isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.30
            pacingPill.animator().alphaValue = 1.0
        }

        let sheenAnim = CABasicAnimation(keyPath: "position.x")
        sheenAnim.fromValue = -100.0
        sheenAnim.toValue = Double(pacingPill.bounds.width) + 120.0
        sheenAnim.duration = 0.95
        sheenAnim.beginTime = CACurrentMediaTime() + 0.30
        sheenAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pacingSheenLayer.add(sheenAnim, forKey: "sheen")

        let progAnim = CABasicAnimation(keyPath: "bounds.size.width")
        progAnim.fromValue = Double(max(40.0, pacingPill.bounds.width - 48.0))
        progAnim.toValue = 0.0
        progAnim.duration = 4.8
        progAnim.beginTime = CACurrentMediaTime() + 0.30
        progAnim.fillMode = .forwards
        progAnim.isRemovedOnCompletion = false
        pacingProgressLayer.add(progAnim, forKey: "countdown")

        pacingDismissTimer = Timer.scheduledTimer(withTimeInterval: 5.1, repeats: false) { [weak self] _ in
            self?.dismissPacingPill()
        }
    }

    private func dismissPacingPill() {
        pacingDismissTimer?.invalidate()
        pacingDismissTimer = nil
        guard !pacingPill.isHidden else { return }

        pacingRun += 1
        let myRun = pacingRun
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.30
            pacingPill.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            if self?.pacingRun == myRun {
                self?.hidePacingPill()
            }
        })
    }

    private func hidePacingPill() {
        pacingRun += 1
        pacingDismissTimer?.invalidate()
        pacingDismissTimer = nil
        pacingSheenLayer.removeAllAnimations()
        pacingProgressLayer.removeAllAnimations()
        pacingPill.alphaValue = 0.0
        pacingPill.isHidden = true
    }

    // MARK: - GPU Performance Notice (v2.5.1)

    private func buildGpuNotice(size: NSSize) {
        let boxW: CGFloat = 468
        let boxH: CGFloat = 136
        gpuNoticeView.frame = CGRect(x: (size.width - boxW) * 0.5, y: (size.height - boxH) * 0.5, width: boxW, height: boxH)
        gpuNoticeView.wantsLayer = true
        gpuNoticeView.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 0.95).cgColor
        gpuNoticeView.layer?.cornerRadius = 18
        gpuNoticeView.layer?.borderWidth = 1
        gpuNoticeView.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        gpuNoticeView.isHidden = true
        gpuNoticeView.alphaValue = 0.0

        let sheen = CAGradientLayer()
        sheen.frame = CGRect(x: 22, y: 0, width: boxW - 44, height: 1.5)
        sheen.colors = [NSColor.clear.cgColor, NSColor.white.withAlphaComponent(0.32).cgColor, NSColor.clear.cgColor]
        sheen.startPoint = CGPoint(x: 0, y: 0.5); sheen.endPoint = CGPoint(x: 1, y: 0.5)
        gpuNoticeView.layer?.addSublayer(sheen)

        let title = NSTextField(labelWithString: "Performance Notice — GPU Accelerated Mode")
        title.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        title.textColor = NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0)
        title.frame = CGRect(x: 20, y: 14, width: boxW - 40, height: 18)
        gpuNoticeView.addSubview(title)

        let body = NSTextField(wrappingLabelWithString: "Fullscreen Vibe Mode runs real-time 60 FPS GPU shaders and layered visual effects while active. For low-power sessions or heavy gaming, switch back to the lightweight Desktop Widget.")
        body.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        body.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        body.isEditable = false; body.isBezeled = false; body.drawsBackground = false
        body.frame = CGRect(x: 20, y: 38, width: boxW - 40, height: 52)
        gpuNoticeView.addSubview(body)

        let dontShowBtn = NSButton(frame: CGRect(x: boxW - 210, y: boxH - 38, width: 116, height: 24))
        stylePillButton(dontShowBtn, title: "Don't show again", action: #selector(onGpuNoticeDontShowClicked))
        gpuNoticeView.addSubview(dontShowBtn)

        let gotItBtn = NSButton(frame: CGRect(x: boxW - 86, y: boxH - 38, width: 66, height: 24))
        stylePillButton(gotItBtn, title: "Got it", action: #selector(onGpuNoticeGotItClicked))
        gpuNoticeView.addSubview(gotItBtn)

        let clickRec = NSClickGestureRecognizer(target: self, action: #selector(onGpuNoticeGotItClicked))
        gpuNoticeView.addGestureRecognizer(clickRec)
        gpuNoticeView.onMouseExited = { [weak self] in
            guard let self else { return }
            if !self.gpuNoticeView.isHidden && self.gpuNoticeTimer == nil {
                self.hideGpuNotice()
            }
        }
        rootView.addSubview(gpuNoticeView)
    }

    private func relayoutGpuNotice(windowWidth: CGFloat, windowHeight: CGFloat) {
        let w = min(468.0, max(300.0, windowWidth - 48.0))
        let h: CGFloat = 136.0
        gpuNoticeView.frame = CGRect(x: (windowWidth - w) * 0.5, y: (windowHeight - h) * 0.5, width: w, height: h)
    }

    private func scheduleGpuNotice() {
        guard !settings.dismissedVibeGpuNotice, !Self.gpuNoticeShownThisSession else { return }
        Self.gpuNoticeShownThisSession = true
        gpuNoticeTimer?.invalidate()
        gpuNoticeTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: false) { [weak self] _ in
            guard let self, !self.isClosingWindow else { return }
            self.showGpuNotice()
        }
    }

    private func showGpuNotice() {
        gpuNoticeView.isHidden = false
        gpuNoticeLeaving = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.32
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            gpuNoticeView.animator().alphaValue = 1.0
        }
        gpuNoticeTimer?.invalidate()
        gpuNoticeTimer = Timer.scheduledTimer(withTimeInterval: 12.0, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.gpuNoticeTimer = nil
            if !self.gpuNoticeView.isMouseOver {
                self.hideGpuNotice()
            }
        }
    }

    private func hideGpuNotice() {
        gpuNoticeTimer?.invalidate()
        gpuNoticeTimer = nil
        guard !gpuNoticeLeaving, !gpuNoticeView.isHidden else { return }
        gpuNoticeLeaving = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.26
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            gpuNoticeView.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            self?.gpuNoticeView.isHidden = true
            self?.gpuNoticeLeaving = false
        })
    }

    @objc private func onGpuNoticeGotItClicked() { hideGpuNotice() }

    @objc private func onGpuNoticeDontShowClicked() {
        settings.dismissedVibeGpuNotice = true
        SettingsService.save(settings)
        hideGpuNotice()
    }

    // MARK: - 60 FPS Render Loop

    private func startRenderLoop() {
        renderTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.onRenderTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        renderTimer = timer
    }

    private func onRenderTick() {
        guard !isClosingWindow else { return }

        let now = ProcessInfo.processInfo.systemUptime
        if updateAmbientFrame(now: now) {
            return
        }

        let rawDt = now - lastFrameTimestamp
        lastFrameTimestamp = now
        let dt = max(0.001, min(0.033, rawDt))

        let speedSurge = 1.0 + (currentBassEnergy * 0.40)
        timeElapsedSec += dt * speedSurge
        let t = timeElapsedSec
        let bass = currentBassEnergy
        let impulse = currentBeatImpulse

        // Micro-shake decay
        let shakeDecay = exp(-dt / 0.07)
        shakeOffsetX *= shakeDecay
        shakeOffsetY *= shakeDecay
        if abs(shakeOffsetX) < 0.2 { shakeOffsetX = 0 }
        if abs(shakeOffsetY) < 0.2 { shakeOffsetY = 0 }

        let winW = Double(max(640, frame.width))
        let winH = Double(max(420, frame.height))
        let cx = winW * 0.5
        let cy = winH * 0.5
        let baseOrbDim = max(winW, winH)
        let swell = 1.0 + (bass * 0.15) + (impulse * 0.09)
        let bloom = Float((bass * 0.10) + (impulse * 0.08))

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let isOpaqueKineticCover = isKineticMode && (
            kineticPreset == "MoonlightBloom" ||
            kineticPreset == "Poster" ||
            kineticPreset == "LiveCode" ||
            (kineticPreset == "SpotlightFog" && settings.spotlightBackdropMode.caseInsensitiveCompare("HdArtwork") == .orderedSame)
        )
        backgroundOrbsHost.isHidden = isOpaqueKineticCover

        if !backgroundOrbsHost.isHidden && (mediaService.isPlaying || impulse > 0.05) {
            backgroundOrbsHost.layer?.position = CGPoint(x: shakeOffsetX, y: shakeOffsetY)

            if orbs.count >= 5 {
                let configs: [(Double, Double, Double, Float, Float, Float)] = [
                    (cx + (winW * 0.28) * sin(t * 0.35), cy + (winH * 0.22) * cos(t * 0.40), 1.10, 0.78, 0.55, 0.96),
                    (cx + (winW * 0.32) * cos(t * 0.42), cy + (winH * 0.26) * sin(t * 0.32), 0.98, 0.70, 0.50, 0.92),
                    (cx + (winW * 0.25) * sin(t * 0.48 + 1.2), cy + (winH * 0.28) * cos(t * 0.36 + 0.8), 0.90, 0.68, 0.48, 0.90),
                    (cx + (winW * 0.35) * cos(t * 0.30 + 2.1), cy + (winH * 0.20) * sin(t * 0.44 + 1.5), 0.82, 0.62, 0.42, 0.85),
                    (cx + (winW * 0.22) * sin(t * 0.52 + 3.0), cy + (winH * 0.24) * cos(t * 0.50 + 2.2), 0.75, 0.58, 0.38, 0.82)
                ]
                for (i, c) in configs.enumerated() {
                    orbs[i].position = CGPoint(x: c.0, y: c.1)
                    let sc = CGFloat((baseOrbDim * c.2 / 1000.0) * swell)
                    orbs[i].transform = CATransform3DMakeScale(sc, sc, 1.0)
                    orbs[i].opacity = min(c.5, max(c.4, c.3 + bloom))
                }
            }
        }

        // Album aura glow (only when split artwork card is visible)
        if !isKineticMode && isAudioReactiveEnabled {
            albumCardView.layer?.shadowRadius = CGFloat(26.0 + bass * 16.0)
            albumCardView.layer?.shadowOpacity = Float(0.55 + bass * 0.35)
        }

        // Progress bars
        let currentPos = mediaService.currentPosition
        let duration = mediaService.currentTrack.duration
        let ratio = duration > 0 ? max(0.0, min(1.0, currentPos / duration)) : 0.0
        progressBarFill.frame = CGRect(x: 0, y: 0, width: Double(progressBarTrack.bounds.width) * ratio, height: Double(progressBarTrack.bounds.height))
        kineticCornerProgressFill.frame = CGRect(x: 0, y: 0, width: 190.0 * ratio, height: 4)

        let curInt = Int(currentPos)
        if curInt != lastDisplayedCurSec {
            lastDisplayedCurSec = curInt
            currentTimeLabel.stringValue = Self.formatTime(currentPos)
        }
        let totInt = Int(duration)
        if totInt != lastDisplayedTotalSec {
            lastDisplayedTotalSec = totInt
            totalTimeLabel.stringValue = Self.formatTime(duration)
        }

        // Giant Marquee drift
        if isKineticMode && !bottomMarqueeHost.isHidden {
            let shift = (timeElapsedSec * 55.0).truncatingRemainder(dividingBy: marqueeSingleWidth)
            marqueeTrackView.layer?.position = CGPoint(x: -shift, y: 0)
        }

        let totalOffsetSec = Double(settings.syncOffsetMs + currentLyrics.userOffsetMs) / 1000.0
        let effectivePos = max(0.0, currentPos + totalOffsetSec)

        // Intro Hero Card (only when track is fetching or before first lyric line, auto-dismissed after 2.4s max)
        let isIntroEligible = mediaService.currentTrack.isValid &&
            !introTimerDismissed &&
            (isLyricsFetching ||
             (currentLyrics.hasSyncedLyrics && !currentLyrics.lines.isEmpty && currentLyrics.lines[0].timestamp >= 3.0 && effectivePos < (currentLyrics.lines[0].timestamp - 0.32)))

        if isIntroEligible {
            if let key = currentTrackKey, introShownTrackKey != key {
                introShownTrackKey = key
                introDismissTimer?.invalidate()
                introDismissTimer = Timer.scheduledTimer(withTimeInterval: 2.4, repeats: false) { [weak self] _ in
                    guard let self = self, self.currentTrackKey == key else { return }
                    self.introTimerDismissed = true
                }
            }
            if !isIntroHeroCardVisible {
                isIntroHeroCardVisible = true
                introAppearTime = timeElapsedSec
                introHeroCard.isHidden = false
                introHeroCard.layer?.opacity = 1.0
            }
            let introElapsed = min(1.0, max(0.0, (timeElapsedSec - introAppearTime) / 2.4))
            let pushScale = CGFloat(0.985 + 0.035 * introElapsed)
            let hw = introHeroCard.bounds.width * 0.5
            let hh = introHeroCard.bounds.height * 0.5
            var cardT = CATransform3DIdentity
            cardT = CATransform3DTranslate(cardT, hw, hh, 0)
            cardT = CATransform3DScale(cardT, pushScale, pushScale, 1.0)
            cardT = CATransform3DTranslate(cardT, -hw, -hh, 0)
            introHeroCard.layer?.anchorPoint = .zero
            introHeroCard.layer?.transform = cardT
        } else if isIntroHeroCardVisible {
            isIntroHeroCardVisible = false
            introHeroCard.layer?.opacity = 0.0
            introHeroCard.isHidden = true
        }

        if currentLyrics.hasSyncedLyrics {
            if isKineticMode {
                CATransaction.commit()
                updateKineticFrame(dt: dt, effectivePos: effectivePos, currentTimeSec: now)
                return
            } else {
                let activeIdx = FluidLyricWaveHelper.findCurrentLyricLineIndex(lines: currentLyrics.lines, current: effectivePos)
                updateSplitFrame(dt: dt, effectivePos: effectivePos, activeIndex: activeIdx, currentTimeSec: now)
            }
        }

        CATransaction.commit()
    }

    private func updateSplitFrame(dt: Double, effectivePos: TimeInterval, activeIndex: Int, currentTimeSec: Double) {
        guard !vibeVisuals.isEmpty else { return }

        if lastVibeEffectivePos > 0 && abs(effectivePos - lastVibeEffectivePos) > 0.25 {
            currentActiveIndex = -999
            FluidLyricWaveHelper.resetVisualsOnSeek(visuals: vibeVisuals, effectivePos: effectivePos)
        }
        lastVibeEffectivePos = effectivePos

        if activeIndex != currentActiveIndex {
            currentActiveIndex = activeIndex
            FluidLyricWaveHelper.triggerStaggeredWaveOffsets(visuals: vibeVisuals, activeIndex: activeIndex, currentTimeSec: currentTimeSec)
        }

        let vpH = Double(lyricsViewport.bounds.height)
        guard vpH > 20 else { return }

        let targetCenterY = vpH * 0.42
        let refIdx = max(0, min(vibeVisuals.count - 1, activeIndex >= 0 ? activeIndex : 0))
        let targetTopA = targetCenterY - (vibeVisuals[refIdx].measuredHeight * 0.5)

        let minVis = max(0, activeIndex - 5)
        let maxVis = min(vibeVisuals.count - 1, activeIndex + 5)

        let numSub = max(1, min(8, Int(round(dt / 0.016))))
        let subDt = dt / Double(numSub)

        let vpW = Double(lyricsViewport.bounds.width)
        for (i, line) in vibeVisuals.enumerated() {
            if i < minVis || i > maxVis {
                if !line.container.isHidden {
                    line.container.isHidden = true
                    line.currentOpacity = 0.0
                }
                line.isSettled = true
                continue
            }

            let dist = abs(i - activeIndex)
            line.targetY = targetTopA + (line.staticTop - vibeVisuals[refIdx].staticTop)

            let targetOp: Double
            let targetSc: Double
            if i == activeIndex {
                targetOp = 1.0; targetSc = 1.05
            } else if dist == 1 {
                targetOp = 0.36; targetSc = 0.92
            } else if dist == 2 {
                targetOp = 0.16; targetSc = 0.86
            } else {
                targetOp = 0.08; targetSc = 0.82
            }

            if currentTimeSec >= line.startTimeOffset {
                var sY = false
                if dt > 0.25 {
                    line.currentY = line.targetY; line.velocityY = 0
                    line.currentOpacity = targetOp; line.currentScale = targetSc
                    sY = true
                } else {
                    var cy = line.currentY; var vy = line.velocityY
                    for _ in 0..<numSub {
                        sY = SpringDamper.lineFluid.step(position: &cy, velocity: &vy, target: line.targetY, dt: subDt, threshold: 0.05)
                    }
                    line.currentY = cy; line.velocityY = vy
                    line.currentOpacity += (targetOp - line.currentOpacity) * min(1.0, 14.0 * dt)
                    line.currentScale += (targetSc - line.currentScale) * min(1.0, 14.0 * dt)
                }

                let wasSettled = line.isSettled
                line.isSettled = sY && abs(targetOp - line.currentOpacity) < 0.01 && abs(targetSc - line.currentScale) < 0.01
                if !(wasSettled && line.isSettled && i != activeIndex) {
                    FluidLyricWaveHelper.applyLineTransform(
                        line: line,
                        viewportWidth: vpW,
                        currentY: line.currentY,
                        currentScale: line.currentScale,
                        opacity: line.currentOpacity
                    )
                }
            }

            if i == activeIndex && !line.words.isEmpty {
                _ = FluidLyricWaveHelper.updateWordWave(line: line, effectivePos: effectivePos, dt: dt, isGamingMode: false)
            } else if !line.words.isEmpty {
                FluidLyricWaveHelper.updateInactiveWords(line: line, isPast: i < activeIndex, dt: dt)
            }
        }

        if let slot = interludeSlot {
            let showSlot = activeIndex >= 0 && activeIndex < vibeVisuals.count &&
                vibeVisuals[activeIndex].hasPrecedingInterlude &&
                effectivePos >= vibeVisuals[activeIndex].interludeStart &&
                effectivePos < (vibeVisuals[activeIndex].interludeEnd - 0.15)
            if showSlot {
                let targetY = targetTopA + (slot.staticTop - vibeVisuals[refIdx].staticTop)
                var cy = slot.currentY; var vy = slot.velocityY
                SpringDamper.lineFluid.step(position: &cy, velocity: &vy, target: targetY, dt: dt, threshold: 0.05)
                slot.currentY = cy; slot.velocityY = vy
                FluidLyricWaveHelper.applyInterludeTransform(slot: slot, currentY: cy, currentScale: 1.0, opacity: 1.0)
            } else {
                slot.container.isHidden = true
            }
        }
    }

    private func resetKineticWorld() {
        kineticRenderEpoch += 1
        worldPhrases.removeAll()
        kineticWorldLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        prebuiltNextPhrase = nil
        prebuiltNextIndex = -1
        prebuiltEpoch = -1
        layoutDirector.reset()
        cameraController.reset(anchor: .zero)
        currentKineticActiveIndex = -1
        lastKineticClockMs = 0
        moonlightRenderer?.reset()
        spotlightFogRenderer?.reset()
        liveCodeRenderer?.reset()
    }

    private func updateKineticFrame(dt: Double, effectivePos: TimeInterval, currentTimeSec: Double) {
        switch kineticPreset {
        case "MoonlightBloom":
            let clock = mediaService.clockSnapshot()
            moonlightRenderer?.wordLeadMs = settings.moonlightWordLeadMs
            moonlightRenderer?.syncDebugOffsetMs = settings.syncOffsetMs + currentLyrics.userOffsetMs
            moonlightRenderer?.syncDebugDriftMs = clock.driftMs
            _ = moonlightRenderer?.updateFrame(
                dt: dt,
                positionSec: effectivePos,
                isPlaying: mediaService.isPlaying,
                beatImpulse: currentBeatImpulse,
                snareImpulse: audioBeatService.snareImpulse
            )
            return
        case "SpotlightFog":
            spotlightFogRenderer?.updateFrame(
                dt: dt,
                effectivePos: effectivePos,
                currentTimeSec: currentTimeSec,
                bassEnergy: currentBassEnergy,
                beatImpulse: currentBeatImpulse,
                isPlaying: mediaService.isPlaying,
                isInstrumental: isInstrumentalMode
            )
            return
        case "LiveCode":
            liveCodeRenderer?.updateFrame(
                dt: dt,
                effectivePos: effectivePos,
                currentTimeSec: currentTimeSec,
                bassEnergy: currentBassEnergy,
                beatImpulse: currentBeatImpulse,
                isPlaying: mediaService.isPlaying,
                isInstrumental: isInstrumentalMode
            )
            return
        default:
            break
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        cameraController.update(dt: dt, beatImpulse: currentBeatImpulse, vibeSetting: kineticVibe)
        cameraController.applyMatrix(vpW: Double(frame.width), vpH: Double(frame.height), to: kineticWorldLayer, timeElapsedSec: timeElapsedSec)

        if !posterBackdrop.isHidden && targetPosterBackdropColor != .clear && currentPosterBackdropColor != targetPosterBackdropColor {
            let f = CGFloat(min(1.0, max(0.0, dt / 0.150)))
            let c1 = currentPosterBackdropColor.usingColorSpace(.sRGB) ?? currentPosterBackdropColor
            let c2 = targetPosterBackdropColor.usingColorSpace(.sRGB) ?? targetPosterBackdropColor
            let blended = NSColor(
                srgbRed: c1.redComponent + (c2.redComponent - c1.redComponent) * f,
                green: c1.greenComponent + (c2.greenComponent - c1.greenComponent) * f,
                blue: c1.blueComponent + (c2.blueComponent - c1.blueComponent) * f,
                alpha: c1.alphaComponent + (c2.alphaComponent - c1.alphaComponent) * f
            )
            currentPosterBackdropColor = blended
            posterBackdrop.layer?.backgroundColor = blended.cgColor
        }

        var effPos = effectivePos
        var curClockMs = effPos * 1000.0
        let isUserSeek = lastKineticClockMs > 0 && abs(curClockMs - lastKineticClockMs) > 250

        if isUserSeek {
            resetKineticWorld()
            lastKineticClockMs = curClockMs
            cameraController.reset(anchor: CGPoint(x: frame.width * 0.52, y: frame.height * 0.46))
        } else {
            let drift = lastKineticClockMs - curClockMs
            if drift > 0 && drift < 800 {
                curClockMs = lastKineticClockMs
                effPos = curClockMs / 1000.0
            } else {
                lastKineticClockMs = curClockMs
            }
        }

        var targetLineIndex = FluidLyricWaveHelper.findCurrentLyricLineIndex(lines: currentLyrics.lines, current: effPos)
        if !isUserSeek && currentKineticActiveIndex >= 0 && targetLineIndex < currentKineticActiveIndex {
            targetLineIndex = currentKineticActiveIndex
        }

        if targetLineIndex >= 0 && targetLineIndex < currentLyrics.lines.count && targetLineIndex != currentKineticActiveIndex {
            currentKineticActiveIndex = targetLineIndex
            let line = currentLyrics.lines[targetLineIndex]
            let vpSize = frame.size

            let newPhrase: KineticPhraseVisual
            if let pre = prebuiltNextPhrase, prebuiltNextIndex == targetLineIndex && prebuiltEpoch == kineticRenderEpoch {
                newPhrase = pre
                prebuiltNextPhrase = nil
                prebuiltNextIndex = -1
                prebuiltEpoch = -1
            } else {
                newPhrase = layoutDirector.createPhrase(
                    line: line,
                    lineIndex: targetLineIndex,
                    allLines: currentLyrics.lines,
                    palette: currentPalette,
                    vibeSetting: kineticVibe,
                    kineticPreset: kineticPreset,
                    viewportSize: vpSize
                )
            }

            if newPhrase.isPosterMode {
                posterBackdrop.isHidden = false
                targetPosterBackdropColor = newPhrase.backdropColor
                if currentPosterBackdropColor == .clear {
                    currentPosterBackdropColor = targetPosterBackdropColor
                    posterBackdrop.layer?.backgroundColor = currentPosterBackdropColor.cgColor
                }
                if newPhrase.triggerZoomPunch {
                    cameraController.triggerZoomPunch(multiplier: 1.35)
                }
            } else {
                posterBackdrop.isHidden = true
                targetPosterBackdropColor = .clear
                currentPosterBackdropColor = .clear
            }

            newPhrase.container.bounds = CGRect(origin: .zero, size: newPhrase.visualSize)
            newPhrase.container.isHidden = false
            newPhrase.currentOpacity = 1.0
            newPhrase.container.opacity = 1.0
            newPhrase.isExiting = false
            newPhrase.applyContainerTransform()

            if isUserSeek {
                newPhrase.catchUpToTime(effPos)
            }

            kineticWorldLayer.addSublayer(newPhrase.container)
            worldPhrases.append(newPhrase)

            for i in 0..<(worldPhrases.count - 1) {
                worldPhrases[i].isExiting = true
            }

            if newPhrase.isPosterMode, let info = newPhrase.posterInfo, info.isPushDownSwap {
                let exiting = worldPhrases.count > 1 ? worldPhrases[worldPhrases.count - 2] : nil
                let pushDist = max(260.0, max(Double(newPhrase.visualSize.height), Double(exiting?.visualSize.height ?? 260.0)) + 30.0)
                info.pushTranslateY = -pushDist
            }

            let lineDurMs = max(250.0, (line.endTime - line.timestamp) * 1000.0)
            cameraController.focusPhrase(newPhrase, lineDurationMs: lineDurMs)

            let nextIndex = targetLineIndex + 1
            if nextIndex < currentLyrics.lines.count {
                let epoch = kineticRenderEpoch
                let nextLine = currentLyrics.lines[nextIndex]
                let pal = currentPalette
                let vibe = kineticVibe
                let preset = kineticPreset
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, epoch == self.kineticRenderEpoch, self.currentKineticActiveIndex == targetLineIndex else { return }
                    self.prebuiltNextPhrase = self.layoutDirector.createPhrase(
                        line: nextLine,
                        lineIndex: nextIndex,
                        allLines: self.currentLyrics.lines,
                        palette: pal,
                        vibeSetting: vibe,
                        kineticPreset: preset,
                        viewportSize: vpSize
                    )
                    self.prebuiltNextIndex = nextIndex
                    self.prebuiltEpoch = epoch
                }
            }
        }

        if let activePhrase = worldPhrases.last {
            if activePhrase.isPosterMode, let info = activePhrase.posterInfo, info.isPushDownSwap, info.pushProgress < 1.0 {
                info.pushProgress = min(1.0, info.pushProgress + dt / 0.180)
                let easedPush = sin(info.pushProgress * .pi * 0.5)
                let exiting = worldPhrases.count > 1 ? worldPhrases[worldPhrases.count - 2] : nil
                let pushDist = max(260.0, max(Double(activePhrase.visualSize.height), Double(exiting?.visualSize.height ?? 260.0)) + 30.0)
                info.pushTranslateY = -pushDist * (1.0 - easedPush)
                if let eInfo = exiting?.posterInfo {
                    eInfo.pushTranslateY = pushDist * easedPush
                }
                if info.pushProgress >= 1.0 {
                    info.pushTranslateY = 0.0
                    exiting?.currentOpacity = 0.0
                    exiting?.container.opacity = 0.0
                    exiting?.isExiting = true
                }
            }

            let span = activePhrase.lineEndTime - activePhrase.lineStartTime
            if span > 0.2 {
                cameraController.setZoomCreep((effPos - activePhrase.lineStartTime) / span)
            }
            if let aw = activePhrase.getActiveWord(at: effPos) {
                cameraController.nudgeTowardWord(activePhrase.getWordWorldCenter(aw), factor: 0.08)
            }
        }

        while worldPhrases.count > 2 {
            let oldest = worldPhrases.removeFirst()
            oldest.container.removeFromSuperlayer()
        }

        var idx = worldPhrases.count - 1
        while idx >= 0 {
            let p = worldPhrases[idx]
            if p.isPosterMode && p.hasPortalLetter, let info = p.posterInfo {
                let remMs = (p.lineEndTime - effPos) * 1000.0
                if p.isExiting || (remMs <= 180.0 && remMs >= -400.0) {
                    let zp = max(0.0, min(1.0, (180.0 - remMs) / 180.0))
                    p.currentContainerZoom = 1.0 + (13.0 * zp * zp * zp)
                    if zp >= 0.92 && !info.portalLocked {
                        info.portalLocked = true
                        targetPosterBackdropColor = info.nextBackdropColor
                        currentPosterBackdropColor = info.nextBackdropColor
                        posterBackdrop.layer?.backgroundColor = info.nextBackdropColor.cgColor
                        p.currentOpacity = 0.0
                        p.container.opacity = 0.0
                    }
                }
            }

            if p.isExiting {
                p.currentOpacity -= dt * (p.hasPortalLetter ? 4.5 : 2.5)
                p.container.opacity = Float(max(0.0, p.currentOpacity))
                if p.currentOpacity <= 0.02 {
                    p.container.removeFromSuperlayer()
                    worldPhrases.remove(at: idx)
                    idx -= 1
                    continue
                }
            }

            p.update(effectivePos: effPos, dt: dt, currentTimeSec: currentTimeSec, bassEnergy: currentBassEnergy)
            idx -= 1
        }

        CATransaction.commit()
    }

    // MARK: - Presets, Fisheye & Actions

    private func getPresetLabel(_ preset: String) -> String {
        switch preset {
        case "MoonlightBloom": return AppSettings.moonlightBloomStyle
        case "LiveCode": return "LiveCode"
        case "Editorial": return "Editorial"
        case "Poster": return "Poster"
        case "SpotlightFog": return "SpotlightFog"
        default: return preset
        }
    }

    private func selectKineticStyle(_ preset: String) {
        setActiveKineticPreset(preset)
        if !isKineticMode {
            applyLayoutMode(isKinetic: true)
        }
    }

    private func setKineticVibe(_ vibe: String) {
        kineticVibe = vibe
        settings.fullscreenKineticVibe = vibe
        SettingsService.save(settings)
        btnToggleVibeLabel.stringValue = "Vibe: \(vibe)"
        relayoutTopModeBar(windowWidth: frame.width)
        currentKineticActiveIndex = -1
    }

    private func setMoonlightVisible(_ visible: Bool) {
        moonlightHost.isHidden = !visible
        backgroundOrbsHost.isHidden = visible
        if !visible { moonlightRenderer?.reset() }
        applyFisheye()
    }

    private func applyFisheye() {
        let active = settings.moonlightFisheyeEnabled && !moonlightHost.isHidden
        fisheyeLens?.setActive(active)
        moonlightLensVignette.isHidden = !active
        moonlightRenderer?.lensMode = settings.moonlightFisheyeEnabled
        updateMoonlightMargin(w: Double(frame.width), h: Double(frame.height))
    }

    private func updateMoonlightMargin(w: Double, h: Double) {
        guard w >= 50 && h >= 50 else { return }
        moonlightStageWrap.frame = moonlightHost.bounds
        moonlightGlowLayer.frame = moonlightStageWrap.bounds
        if settings.moonlightFisheyeEnabled {
            moonlightCanvas.frame = CGRect(x: w * 0.14, y: h * 0.12, width: w * 0.72, height: h * 0.76)
        } else {
            let topPad = 48.0
            let bottomPad = h < 600 ? 88.0 : 48.0
            moonlightCanvas.frame = CGRect(x: 0, y: topPad, width: w, height: max(40.0, h - topPad - bottomPad))
        }
        fisheyeLens?.updateSize()
    }

    func setActiveKineticPreset(_ newPreset: String) {
        let norm = AppSettings.normalizeKineticPreset(newPreset)
        kineticViewportView.isHidden = true
        posterBackdrop.isHidden = true
        currentKineticActiveIndex = -1
        worldPhrases.removeAll()
        kineticWorldLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        prebuiltNextPhrase = nil
        prebuiltNextIndex = -1
        prebuiltEpoch = -1
        layoutDirector.reset()
        cameraController.reset(anchor: .zero)
        lastKineticClockMs = 0.0

        setMoonlightVisible(false)
        spotlightFogRenderer?.setVisible(false)
        spotlightFogRenderer?.deactivate()
        liveCodeRenderer?.setVisible(false)
        liveCodeRenderer?.deactivate()

        kineticPreset = norm
        settings.fullscreenKineticPreset = norm
        SettingsService.save(settings)

        btnToggleKineticPresetLabel.stringValue = "Style: \(getPresetLabel(norm))"
        setButtonTitle(btnTogglePosterDim, settings.posterDimMode ? "Tone: Dim" : "Tone: Vivid")
        setButtonTitle(btnToggleSpotlightBackdrop, settings.spotlightBackdropMode == "FluidColor" ? "Backdrop: Fluid" : "Backdrop: HD Art")
        setButtonTitle(btnToggleFisheye, "Fisheye: \(settings.moonlightFisheyeEnabled ? "ON" : "OFF")")
        relayoutTopModeBar(windowWidth: frame.width)

        guard isKineticMode else { return }

        let vpW = Double(max(640, frame.width))
        let vpH = Double(max(420, frame.height))
        let hasLyrics = currentLyrics.hasSyncedLyrics && !currentLyrics.lines.isEmpty

        if !hasLyrics { return }

        switch norm {
        case "Editorial", "Poster":
            kineticViewportView.isHidden = false
            kineticViewportView.layer?.opacity = 1.0
            posterBackdrop.isHidden = (norm != "Poster")
            layoutDirector.reset()
            layoutDirector.isPosterDimMode = settings.posterDimMode
            cameraController.reset(anchor: CGPoint(x: vpW * 0.52, y: vpH * 0.46))

            let totalOffsetSec = Double(settings.syncOffsetMs + currentLyrics.userOffsetMs) / 1000.0
            let effPos = max(0.0, mediaService.currentPosition + totalOffsetSec)
            let activeIdx = FluidLyricWaveHelper.findCurrentLyricLineIndex(lines: currentLyrics.lines, current: effPos)
            if activeIdx >= 0 && activeIdx < currentLyrics.lines.count {
                currentKineticActiveIndex = activeIdx
                let line = currentLyrics.lines[activeIdx]
                let phrase = layoutDirector.createPhrase(
                    line: line,
                    lineIndex: activeIdx,
                    allLines: currentLyrics.lines,
                    palette: currentPalette,
                    vibeSetting: kineticVibe,
                    kineticPreset: norm,
                    viewportSize: CGSize(width: vpW, height: vpH)
                )
                phrase.container.bounds = CGRect(origin: .zero, size: phrase.visualSize)
                phrase.container.isHidden = false
                phrase.currentOpacity = 1.0
                phrase.container.opacity = 1.0
                phrase.catchUpToTime(effPos)
                phrase.applyContainerTransform()
                kineticWorldLayer.addSublayer(phrase.container)
                worldPhrases.append(phrase)
                if phrase.isPosterMode {
                    posterBackdrop.isHidden = false
                    posterBackdrop.layer?.backgroundColor = phrase.backdropColor.cgColor
                    currentPosterBackdropColor = phrase.backdropColor
                    targetPosterBackdropColor = phrase.backdropColor
                }
                cameraController.snapTo(x: phrase.worldAnchor.x, y: phrase.worldAnchor.y, zoom: phrase.baseZoom, angle: phrase.targetCameraAngle)
                cameraController.applyMatrix(vpW: vpW, vpH: vpH, to: kineticWorldLayer, timeElapsedSec: timeElapsedSec)
            }

        case "SpotlightFog":
            spotlightFogRenderer?.setVisible(true)
            spotlightFogRenderer?.activate(width: vpW, height: vpH)
            spotlightFogRenderer?.setBackdropMode(settings.spotlightBackdropMode)
            spotlightFogRenderer?.updateLyrics(currentLyrics)
            if let hd = highResArtworkService.currentHdArtwork {
                spotlightFogRenderer?.updateHdAlbumArt(hd)
            } else if let thumb = mediaService.currentTrack.thumbnail {
                spotlightFogRenderer?.updateAlbumArt(thumb, palette: currentPalette)
            }
            spotlightFogRenderer?.updatePalette(currentPalette)
            spotlightFogRenderer?.reset()

        case "MoonlightBloom":
            setMoonlightVisible(true)
            moonlightRenderer?.updateLyrics(currentLyrics)

        case "LiveCode":
            liveCodeRenderer?.setVisible(true)
            liveCodeRenderer?.activate(width: vpW, height: vpH)
            liveCodeRenderer?.updateTrack(mediaService.currentTrack)
            liveCodeRenderer?.updatePalette(currentPalette)
            liveCodeRenderer?.updateLyrics(currentLyrics)
            if let hd = highResArtworkService.currentHdArtwork {
                liveCodeRenderer?.updateHdAlbumArt(hd)
            } else if let thumb = mediaService.currentTrack.thumbnail {
                liveCodeRenderer?.updateAlbumArt(thumb, palette: currentPalette)
            }
            liveCodeRenderer?.reset()

        default:
            break
        }
    }

    private func applyLayoutMode(isKinetic: Bool) {
        isKineticMode = isKinetic
        settings.fullscreenLayoutMode = isKinetic ? "Kinetic" : "Split"
        SettingsService.save(settings)

        btnToggleLayoutLabel.stringValue = isKinetic ? "Mode: Kinetic" : "Mode: Split"
        relayoutTopModeBar(windowWidth: frame.width)

        let showKinetic = isKinetic && currentLyrics.hasSyncedLyrics
        updatePacingPill(isKinetic: showKinetic)

        if showKinetic {
            bottomMarqueeHost.isHidden = !(kineticPreset == "Editorial" || kineticPreset == "Poster")
            landscapeLayout.isHidden = true
            kineticCornerBadge.isHidden = false
            kineticCornerBadge.layer?.opacity = 1.0
            setActiveKineticPreset(kineticPreset)
        } else {
            resetKineticWorld()
            setMoonlightVisible(false)
            spotlightFogRenderer?.setVisible(false)
            spotlightFogRenderer?.deactivate()
            liveCodeRenderer?.setVisible(false)
            liveCodeRenderer?.deactivate()
            posterBackdrop.isHidden = true
            bottomMarqueeHost.isHidden = true
            kineticViewportView.isHidden = true
            kineticCornerBadge.isHidden = true
            landscapeLayout.isHidden = false
            setInstrumentalMode(!currentLyrics.hasSyncedLyrics)
        }
    }

    @objc private func onPrevClicked() { mediaService.trySkipPrevious() }
    @objc private func onPlayPauseClicked() { mediaService.tryTogglePlayPause() }
    @objc private func onNextClicked() { mediaService.trySkipNext() }
    @objc private func onMuteToggleClicked() {
        volumeService.toggleMute()
        updateVolumeUI(volume: volumeService.volume, isMuted: volumeService.isMuted)
    }

    @objc private func onToggleAudioReactiveClicked() {
        isAudioReactiveEnabled.toggle()
        setButtonTitle(btnToggleAudioReactive, isAudioReactiveEnabled ? "Audio Reactive: ON" : "Audio Reactive: OFF")
        audioBeatService.updateState(isPlaying: mediaService.isPlaying, isGamingMode: false, isAudioReactiveEnabled: isAudioReactiveEnabled)
    }

    @objc private func onToggleThemeLyricsClicked() {
        setThemeColoredLyrics(!settings.themeColoredLyrics)
    }

    private func toggleLayoutMode() {
        applyLayoutMode(isKinetic: !isKineticMode)
    }

    @objc private func onToggleFisheyeClicked() {
        settings.moonlightFisheyeEnabled.toggle()
        SettingsService.save(settings)
        applyFisheye()
        setButtonTitle(btnToggleFisheye, "Fisheye: \(settings.moonlightFisheyeEnabled ? "ON" : "OFF")")
    }

    @objc private func onToggleSpotlightBackdropClicked() {
        settings.spotlightBackdropMode = settings.spotlightBackdropMode == "HdArtwork" ? "FluidColor" : "HdArtwork"
        SettingsService.save(settings)
        spotlightFogRenderer?.setBackdropMode(settings.spotlightBackdropMode)
        setButtonTitle(btnToggleSpotlightBackdrop, settings.spotlightBackdropMode == "FluidColor" ? "Backdrop: Fluid" : "Backdrop: HD Art")
    }

    @objc private func onTogglePosterDimClicked() {
        settings.posterDimMode.toggle()
        SettingsService.save(settings)
        layoutDirector.isPosterDimMode = settings.posterDimMode
        setButtonTitle(btnTogglePosterDim, settings.posterDimMode ? "Tone: Dim" : "Tone: Vivid")
    }

    @objc private func onWinFullscreenClicked() {
        Self.logControlsDebug("(b) onWinFullscreenClicked before isFS=\(isFullscreen) frame=\(frame) styleMask=\(styleMask.rawValue) isKey=\(isKeyWindow) canKey=\(canBecomeKey)")
        toggleFullscreen()
        Self.logControlsDebug("(c) onWinFullscreenClicked after isFS=\(isFullscreen) frame=\(frame) styleMask=\(styleMask.rawValue) hasMini=\(styleMask.contains(.miniaturizable))")
    }
    @objc private func onWinMinimizeClicked() {
        Self.logControlsDebug("(b) onWinMinimizeClicked before isFS=\(isFullscreen) isMini=\(isMiniaturized) styleMask=\(styleMask.rawValue) hasMini=\(styleMask.contains(.miniaturizable)) isKey=\(isKeyWindow) canKey=\(canBecomeKey)")
        miniaturize(nil)
        if CommandLine.arguments.contains("--debug-controls") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                guard let self else { return }
                Self.logControlsDebug("(c) onWinMinimizeClicked after isMini=\(self.isMiniaturized) visible=\(self.isVisible) isFS=\(self.isFullscreen)")
            }
        }
    }
    @objc private func onWinMaximizeClicked() {
        Self.logControlsDebug("(b) onWinMaximizeClicked before isFS=\(isFullscreen) isZoomed=\(isZoomed) windowedIsMax=\(windowedIsMaximized) frame=\(frame) styleMask=\(styleMask.rawValue)")
        guard !isFullscreen else { return }
        if windowedIsMaximized && !isZoomed {
            windowedIsMaximized = false
            setFrame(savedNonMaxRect.width >= 200 ? savedNonMaxRect : normalRect, display: true)
        } else {
            if !isZoomed {
                savedNonMaxRect = frame
                normalRect = frame
            }
            zoom(nil)
            windowedIsMaximized = isZoomed
        }
        updateWindowControls()
        saveWindowPlacement()
        Self.logControlsDebug("(c) onWinMaximizeClicked after isZoomed=\(isZoomed) windowedIsMax=\(windowedIsMaximized) frame=\(frame)")
    }

    @objc private func onExitClicked() {
        Self.logControlsDebug("(b) onExitClicked before visible=\(isVisible) isFS=\(isFullscreen)")
        closeVibe()
        Self.logControlsDebug("(c) onExitClicked after visible=\(isVisible) isClosing=\(isClosingWindow)")
    }

    @objc private func onAmbientPausedPillClicked() {
        mediaService.tryTogglePlayPause()
    }

    @objc private func onPacingPillClicked() {
        dismissPacingPill()
    }

    @objc private func onPacingDontShowClicked() {
        settings.showKineticPacingPill = false
        SettingsService.save(settings)
        dismissPacingPill()
    }

    private func updatePlayPauseIcon(_ isPlaying: Bool) {
        let symbol = isPlaying ? "pause.fill" : "play.fill"
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            playPauseButton.image = img.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
        }
    }

    private func updateVolumeUI(volume: Float, isMuted: Bool) {
        let pct = Int(round(volume * 100))
        volumePercentLabel.stringValue = isMuted ? "MUTED" : "\(pct)%"
        let trackH = Double(volumeTrackView.bounds.height)
        let fillH = isMuted ? 0.0 : max(0.0, min(trackH, Double(volume) * trackH))
        volumeFillBar.frame = CGRect(x: 9, y: trackH - fillH, width: 6, height: fillH)
        let sym = (isMuted || volume <= 0.001) ? "speaker.slash.fill" : (volume <= 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill")
        if let img = NSImage(systemSymbolName: sym, accessibilityDescription: nil) {
            volumeMuteBtn.image = img.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        }
    }

    private func showHoverControls() {
        hoverLeaveTimer?.invalidate()
        isHoverActive = true
        mediaControlsOverlay.isHidden = false
        volumePopoutPill.isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            albumScrim.animator().alphaValue = 0.35
            mediaControlsOverlay.animator().alphaValue = 1.0
            volumePopoutPill.animator().alphaValue = 1.0
        }
    }

    private func startHoverLeaveTimer() {
        if isDraggingVolume { return }
        hoverLeaveTimer?.invalidate()
        hoverLeaveTimer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: false) { [weak self] _ in
            self?.hideHoverControls()
        }
    }

    private func hideHoverControls() {
        if isDraggingVolume { return }
        isHoverActive = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            albumScrim.animator().alphaValue = 0.0
            mediaControlsOverlay.animator().alphaValue = 0.0
            volumePopoutPill.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            guard let self = self, !self.isHoverActive else { return }
            self.mediaControlsOverlay.isHidden = true
            self.volumePopoutPill.isHidden = true
        })
    }

    private static func formatTime(_ sec: TimeInterval) -> String {
        let s = max(0, Int(sec))
        let h = s / 3600
        let m = (s % 3600) / 60
        let r = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%d:%02d", m, r)
    }

    func closeVibe() {
        guard !isClosingWindow else { return }
        isClosingWindow = true
        saveWindowPlacement()
        NSCursor.unhide()
        renderTimer?.invalidate()
        renderTimer = nil
        modeBarHideTimer?.invalidate()
        hoverLeaveTimer?.invalidate()
        menuLeaveTimer?.invalidate()
        ambientDelayTimer?.invalidate()
        pacingDismissTimer?.invalidate()
        gpuNoticeTimer?.invalidate()
        introDismissTimer?.invalidate()
        lyricsFetchTask?.cancel()
        artworkFetchTask?.cancel()
        if let mon = mouseMoveMonitor {
            NSEvent.removeMonitor(mon)
            mouseMoveMonitor = nil
        }
        volumeService.dispose()
        close()
        onClosedCallback?()
    }
}

private final class HoverMenuItemButton: HoverTrackingView {
    private let onClick: () -> Void
    private let dotLayer = CALayer()
    private let label = NSTextField(labelWithString: "")
    private let selected: Bool

    init(title: String, selected: Bool, onClick: @escaping () -> Void) {
        self.selected = selected
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = selected ? NSColor.white.withAlphaComponent(0.14).cgColor : NSColor.clear.cgColor

        dotLayer.frame = CGRect(x: 10, y: 12, width: 6, height: 6)
        dotLayer.cornerRadius = 3
        dotLayer.backgroundColor = selected ? NSColor.white.cgColor : NSColor.white.withAlphaComponent(0.22).cgColor
        layer?.addSublayer(dotLayer)

        label.stringValue = title
        label.font = NSFont.systemFont(ofSize: 12, weight: selected ? .bold : .medium)
        label.textColor = selected ? .white : NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)
        label.frame = CGRect(x: 24, y: 6, width: 136, height: 18)
        addSubview(label)

        onMouseEntered = { [weak self] in
            self?.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
        }
        onMouseExited = { [weak self] in
            guard let self = self else { return }
            self.layer?.backgroundColor = self.selected ? NSColor.white.withAlphaComponent(0.14).cgColor : NSColor.clear.cgColor
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        onClick()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
