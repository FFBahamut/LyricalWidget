import AppKit
import QuartzCore

enum WidgetRenderCadence: Equatable {
    case stopped
    case progressOnly(hz: Double)
    case active(fps: Int)

    var timerInterval: TimeInterval? {
        switch self {
        case .stopped: return nil
        case .progressOnly(let hz): return hz > 0 ? (1.0 / hz) : nil
        case .active(let fps): return fps > 0 ? (1.0 / Double(fps)) : nil
        }
    }
}

final class DraggableOverlayPanel: NSPanel {
    var allowKeyFocus = false
    override var canBecomeKey: Bool { allowKeyFocus }
    override var canBecomeMain: Bool { false }
}

final class ResizeGripView: FlippedView {
    var onResizeDelta: ((CGFloat, CGFloat) -> Void)?
    var onResizeEnded: (() -> Void)?
    private var lastPointScreen: NSPoint = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 0.50).setFill()
        // L-shaped bottom-right corner grip matching upstream ResizeGripThumb
        let leg = NSBezierPath()
        leg.move(to: NSPoint(x: 10, y: 0))
        leg.line(to: NSPoint(x: 14, y: 0))
        leg.line(to: NSPoint(x: 14, y: 14))
        leg.line(to: NSPoint(x: 0, y: 14))
        leg.line(to: NSPoint(x: 0, y: 10))
        leg.line(to: NSPoint(x: 10, y: 10))
        leg.close()
        leg.fill()
        NSBezierPath(rect: NSRect(x: 6, y: 6, width: 4, height: 4)).fill()
    }

    override func mouseDown(with event: NSEvent) {
        lastPointScreen = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        let cur = NSEvent.mouseLocation
        let dx = cur.x - lastPointScreen.x
        let dy = lastPointScreen.y - cur.y // moving mouse down increases height
        lastPointScreen = cur
        onResizeDelta?(dx, dy)
    }

    override func mouseUp(with event: NSEvent) {
        onResizeEnded?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }
}

final class MainOverlayController: NSObject {
    let panel: DraggableOverlayPanel
    let settings: AppSettings
    let mediaService: MacMediaService
    let lyricsService: LyricsWaterfallService
    let audioBeatService: AudioBeatService
    weak var statusBarService: StatusBarService?
    weak var hotkeyService: HotkeyService?

    private var vibeWindow: FullscreenVibeWindow?
    private(set) var isFullscreenActive = false

    private var currentLyrics: LrcDocument = .empty()
    private var currentPalette: VibePalette = .default()
    private var currentThemedColors: ThemedLyricColors = .defaultWhite()
    private var currentAccentColor = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)
    private var currentBassEnergy = 0.0

    private var trackSequenceId: Int64 = 0
    private var trackLoadTask: Task<Void, Never>?
    private var bannerHideWorkItem: DispatchWorkItem?
    private var isClosing = false

    private var isLocked = false
    private var isManuallyHidden = false
    private var isAutoHidden = false
    private var isInIdleClockMode = false
    private var isHoldingMediaShortcut = false
    private var forceIdleClock = false
    private var clockForBrowser = false
    private var browserLyricsPending = false
    private var showsIdleClockWhenHidden: Bool { forceIdleClock || settings.showIdleClock }

    // Render loop state
    private var renderTimer: Timer?
    private var clockWakeTimer: Timer?
    private var currentTimerInterval: TimeInterval = 0
    private var lastFrameTimestamp: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var wakeObserver: NSObjectProtocol?
    private var currentActiveIndex = -1
    private var lastRenderEffectivePos: TimeInterval = 0
    private var lastDisplayedCurSec = -1
    private var lastDisplayedTotalSec = -1
    private var shownClockMinute = -1
    private var isOnboardingActive = false
    private var pillLeaving = false
    private var isResizingWidget = false
    private var layoutSettleWorkItem: DispatchWorkItem?
    private var settingsSaveWorkItem: DispatchWorkItem?

    // Root views
    private let layoutRoot = FlippedView()
    private let unlockToolbar = FlippedView()
    private let cardBorder = FlippedView()
    private let moonlightBackdrop = FlippedView()
    private let moonlightEdgeLayer = CAGradientLayer()
    private let glassBackgroundContainer = FlippedView()
    private let backdropImageA = AspectFillImageView()
    private let backdropImageB = AspectFillImageView()
    private let topSheenView = NSView()
    private let glassBorderGradient = CAGradientLayer()
    private let glassBorderMask = CAShapeLayer()
    private var activeBackdropIsA = true

    private let mediaContentRoot = FlippedView()

    // Toolbar controls
    private let btnModeLyricsOnly = NSButton()
    private let btnModeSideBySide = NSButton()
    private let btnModeAlbumOnly = NSButton()
    private let btnBgTransparent = NSButton()
    private let btnBgGlass = NSButton()
    private let btnLinesAuto = NSButton()
    private let btnLines2 = NSButton()
    private let btnLines3 = NSButton()
    private let btnLines5 = NSButton()
    private let btnMotionFluid = NSButton()
    private let btnMotionMoonlight = NSButton()
    private let alignTogglePanel = FlippedView()
    private let btnAlignCenter = NSButton()
    private let btnAlignLeft = NSButton()
    private let btnFisheye = NSButton()
    private let btnFullscreenVibe = NSButton()
    private let lblLockShortcut = NSTextField(labelWithString: "⌥ + L")
    private let btnLockOverlay = NSButton()

    private let sliderFontSize = NSSlider(value: 22, minValue: 14, maxValue: 36, target: nil, action: nil)
    private let lblFontSize = NSTextField(labelWithString: "22px")
    private let sliderOpacity = NSSlider(value: 0.95, minValue: 0.30, maxValue: 1.0, target: nil, action: nil)
    private let lblOpacity = NSTextField(labelWithString: "95%")
    private let sliderSyncOffset = NSSlider(value: 150, minValue: -500, maxValue: 500, target: nil, action: nil)
    private let lblSyncOffset = NSTextField(labelWithString: "+150 ms")

    private let chkThemeLyrics = NSButton(checkboxWithTitle: "Theme Lyrics", target: nil, action: nil)
    private let chkGamingMode = NSButton(checkboxWithTitle: "Game Mode", target: nil, action: nil)
    private let chkEcoFps = NSButton(checkboxWithTitle: "30 FPS", target: nil, action: nil)
    private let chkTrackBanner = NSButton(checkboxWithTitle: "Banner", target: nil, action: nil)
    private let chkAutoHide = NSButton(checkboxWithTitle: "Auto-hide", target: nil, action: nil)
    private let chkIdleClock = NSButton(checkboxWithTitle: "Idle Clock", target: nil, action: nil)
    private let chkSubLines = NSButton(checkboxWithTitle: "Sub-lines", target: nil, action: nil)
    private let chkAudioReactive = NSButton(checkboxWithTitle: "Aura Breath", target: nil, action: nil)

    // Row 3: Browser Media & Pacing Pill
    private let btnBrowserClock = NSButton()
    private let btnBrowserLyrics = NSButton()
    private let btnBrowserPlayer = NSButton()
    private let chkPacingPill = NSButton(checkboxWithTitle: "Show Dynamic Pacing Pill", target: nil, action: nil)

    // Row 4: Album Art Size
    private let btnArtCompact = NSButton()
    private let btnArtSmall = NSButton()
    private let btnArtMedium = NSButton()
    private let btnArtLarge = NSButton()
    private let btnArtDefault = NSButton()
    private let sliderAlbumArt = NSSlider(value: 150, minValue: AppSettings.minAlbumArtSize, maxValue: AppSettings.maxAlbumArtSize, target: nil, action: nil)
    private let lblAlbumArt = NSTextField(labelWithString: "150px")

    // Row 5 & 6: Presets + Vibe Monitors (only shown with 2+ screens)
    private let presetsRow = FlippedView()
    private let presetsScrollHost = FlippedView()
    private let txtNoPresets = NSTextField(labelWithString: "None")
    private let btnPresetSaveAs = NSButton()
    private let presetNamePanel = FlippedView()
    private let txtPresetName = NSTextField()
    private let btnPresetSaveConfirm = NSButton()
    private let btnPresetSaveCancel = NSButton()
    private var presetButtons: [(button: NSButton, deleteBtn: NSButton, preset: WidgetPreset)] = []
    private var presetDeleteDisarmTimers: [String: Timer] = [:]
    private var shownActivePreset: String?
    private var presetRun = 0
    private var applyingPreset = false

    private let fullscreenPill = FlippedView()
    private let fisheyeWarningBanner = FlippedView()
    private var fisheyeWarningSeen = false

    private let vibeMonitorRow = FlippedView()
    private var vibeMonitorButtons: [(device: String, button: NSButton)] = []
    private var hasMultiMonitorRow = false

    // Mode 1: Lyrics Only
    private let lyricsOnlyView = FlippedView()
    private let trackSwitchBanner = FlippedView()
    private let bannerAlbumArt = AspectFillImageView()
    private let bannerMicroLabel = NSTextField(labelWithString: "NOW PLAYING")
    private let bannerTrackTitle = NSTextField(labelWithString: "Track Title")
    private let bannerTrackArtist = NSTextField(labelWithString: "Artist")
    private let lyricsOnlyViewport = FluidLyricViewportView()
    private let lyricsOnlyMoonlightStage = BackingAwareFlippedView()
    private let lyricsOnlyMoonlightSourceHolder = FlippedView()
    private let lyricsOnlyMoonlightCanvas = FlippedView()
    private var lyricsOnlyMoonlight: MoonlightBloomRenderer?
    private var lyricsOnlyFisheye: FisheyeLens?

    // Mode 2: Side By Side
    private let sideBySideView = FlippedView()
    private let sideAlbumHoverZone = HoverTrackingView()
    private let sideAlbumBorder = FlippedView()
    private let sideFallbackIcon = NSImageView()
    private let sideAlbumArtImage = AspectFillImageView()
    private let sideMediaControlsOverlay = FlippedView()
    private let sidePlayPauseBtn = NSButton()
    private let sideTrackTitle = NSTextField(labelWithString: "No Track Playing")
    private let sideTrackArtist = NSTextField(labelWithString: "Play music in Spotify, Apple Music, or browser")
    private let sideProgressTrack = FlippedView()
    private let sideProgressFill = CAGradientLayer()
    private let sideCurrentTime = NSTextField(labelWithString: "0:00")
    private let sideTotalTime = NSTextField(labelWithString: "0:00")
    private let sideLyricsViewport = FluidLyricViewportView()
    private let sideMoonlightStage = BackingAwareFlippedView()
    private let sideMoonlightSourceHolder = FlippedView()
    private let sideMoonlightCanvas = FlippedView()
    private var sideMoonlight: MoonlightBloomRenderer?
    private var sideFisheye: FisheyeLens?

    private var computedSideArtSize: CGFloat = 150
    private var computedSideInfoW: CGFloat = 150
    private var computedAlbumOnlyArtSize: CGFloat = 165
    private var computedAlbumOnlyInfoW: CGFloat = 165
    private var albumArtReady = false

    // Mode 3: Album Only
    private let albumOnlyView = FlippedView()
    private let albumOnlyHoverZone = HoverTrackingView()
    private let albumOnlyBorder = FlippedView()
    private let albumOnlyFallbackIcon = NSImageView()
    private let albumOnlyImage = AspectFillImageView()
    private let albumOnlyMediaControlsOverlay = FlippedView()
    private let albumOnlyPlayPauseBtn = NSButton()
    private let albumOnlyProgressTrack = FlippedView()
    private let albumOnlyProgressFill = CAGradientLayer()
    private let albumOnlyCurrentTime = NSTextField(labelWithString: "0:00")
    private let albumOnlyTotalTime = NSTextField(labelWithString: "0:00")
    private let albumOnlyTrackTitle = NSTextField(labelWithString: "No Track Playing")
    private let albumOnlyTrackArtist = NSTextField(labelWithString: "Play music in Spotify, Apple Music, or browser")

    // Idle Clock
    private let idleClockRoot = FlippedView()
    private let idleClockDateText = NSTextField(labelWithString: "")
    private final class ClockDigitSlot {
        let clipView = FlippedView()
        let currentLabel = NSTextField(labelWithString: "0")
        let nextLabel = NSTextField(labelWithString: "1")
        var displayedChar: Character = " "
        var targetChar: Character = " "
        var currentY: Double = 0
        var velocityY: Double = 0
        var isRolling = false
    }
    private var clockSlots: [ClockDigitSlot] = []

    // Snap Guides & Resize Grip
    private let snapGuideLeft = NSView()
    private let snapGuideRight = NSView()
    private let snapGuideTop = NSView()
    private let snapGuideBottom = NSView()
    private let snapGuideCenterX = NSView()
    private let snapGuideCenterY = NSView()
    private let resizeGrip = ResizeGripView()

    // Visuals lists
    private var lyricsOnlyVisuals: [LyricLineVisualItem] = []
    private var sideLyricsVisuals: [LyricLineVisualItem] = []
    private var lyricsOnlyInterludeSlot: InterludeSlotItem?
    private var sideLyricsInterludeSlot: InterludeSlotItem?

    private var dragStartMouse: NSPoint = .zero
    private var dragStartOrigin: NSPoint = .zero
    private var isDraggingWindow = false

    private var currentToolbarHeight: CGFloat {
        hasMultiMonitorRow ? 200 : 174
    }

    init(settings: AppSettings, mediaService: MacMediaService, lyricsService: LyricsWaterfallService, audioBeatService: AudioBeatService) {
        self.settings = settings
        self.mediaService = mediaService
        self.lyricsService = lyricsService
        self.audioBeatService = audioBeatService

        let w = max(320.0, settings.width)
        let h = max(160.0, settings.height)
        let rect = Self.macRectFromTopDown(left: settings.left, top: settings.top, width: w, height: h)

        self.panel = DraggableOverlayPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.minSize = NSSize(width: 320, height: 160)

        buildUI(size: rect.size)
        restoreSettingsAndPosition()
        wireMediaService()
    }

    // MARK: - Coordinate Helpers

    private static func primaryScreenMaxY() -> CGFloat {
        NSScreen.screens.first?.frame.maxY ?? 900
    }

    private static func macRectFromTopDown(left: Double, top: Double, width: Double, height: Double) -> NSRect {
        let maxY = primaryScreenMaxY()
        let y = maxY - CGFloat(top) - CGFloat(height)
        return NSRect(x: CGFloat(left), y: y, width: CGFloat(width), height: CGFloat(height))
    }

    private static func topDownOrigin(fromMacRect rect: NSRect) -> (left: Double, top: Double) {
        let maxY = primaryScreenMaxY()
        return (Double(rect.origin.x), Double(maxY - rect.maxY))
    }

    // MARK: - Build UI

    private func buildUI(size: NSSize) {
        layoutRoot.frame = NSRect(origin: .zero, size: size)
        layoutRoot.wantsLayer = true
        panel.contentView = layoutRoot

        buildUnlockToolbar(width: size.width)
        layoutRoot.addSubview(unlockToolbar)

        cardBorder.wantsLayer = true
        cardBorder.layer?.cornerRadius = 22
        cardBorder.layer?.masksToBounds = true
        layoutRoot.addSubview(cardBorder)

        // Moonlight Bloom Card Backdrop (#050608 with soft silver edge vignette)
        moonlightBackdrop.wantsLayer = true
        moonlightBackdrop.isHidden = true
        moonlightBackdrop.layer?.cornerRadius = 21
        moonlightBackdrop.layer?.backgroundColor = NSColor(srgbRed: 0x05 / 255.0, green: 0x06 / 255.0, blue: 0x08 / 255.0, alpha: 1.0).cgColor
        moonlightEdgeLayer.type = .radial
        moonlightEdgeLayer.colors = [
            NSColor.clear.cgColor,
            NSColor.white.withAlphaComponent(0.039).cgColor,
            NSColor.white.withAlphaComponent(0.141).cgColor
        ]
        moonlightEdgeLayer.locations = [0.62, 0.82, 1.0]
        moonlightEdgeLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        moonlightEdgeLayer.endPoint = CGPoint(x: 1.22, y: 1.22)
        moonlightBackdrop.layer?.addSublayer(moonlightEdgeLayer)
        cardBorder.addSubview(moonlightBackdrop)

        // Glass Background Container
        glassBackgroundContainer.wantsLayer = true
        glassBackgroundContainer.isHidden = true
        backdropImageA.wantsLayer = true
        backdropImageA.layer?.opacity = 0.32
        backdropImageB.wantsLayer = true
        backdropImageB.layer?.opacity = 0.0
        glassBackgroundContainer.addSubview(backdropImageA)
        glassBackgroundContainer.addSubview(backdropImageB)

        let darkScrim = NSView()
        darkScrim.wantsLayer = true
        darkScrim.layer?.backgroundColor = NSColor(srgbRed: 0x0B / 255.0, green: 0x0E / 255.0, blue: 0x14 / 255.0, alpha: 0xAA / 255.0).cgColor
        darkScrim.autoresizingMask = [.width, .height]
        glassBackgroundContainer.addSubview(darkScrim)

        topSheenView.wantsLayer = true
        let sheenGrad = CAGradientLayer()
        sheenGrad.colors = [NSColor.clear.cgColor, NSColor.white.withAlphaComponent(0.33).cgColor, NSColor.clear.cgColor]
        sheenGrad.startPoint = CGPoint(x: 0, y: 0.5); sheenGrad.endPoint = CGPoint(x: 1, y: 0.5)
        topSheenView.layer?.addSublayer(sheenGrad)
        glassBackgroundContainer.addSubview(topSheenView)

        cardBorder.addSubview(glassBackgroundContainer)

        mediaContentRoot.wantsLayer = true
        cardBorder.addSubview(mediaContentRoot)

        buildLyricsOnlyView()
        buildSideBySideView()
        buildAlbumOnlyView()
        buildIdleClockRoot()

        mediaContentRoot.addSubview(lyricsOnlyView)
        mediaContentRoot.addSubview(sideBySideView)
        mediaContentRoot.addSubview(albumOnlyView)
        cardBorder.addSubview(idleClockRoot)

        glassBorderGradient.startPoint = CGPoint(x: 0, y: 0)
        glassBorderGradient.endPoint = CGPoint(x: 1, y: 1)
        glassBorderGradient.isHidden = true
        glassBorderMask.fillColor = NSColor.clear.cgColor
        glassBorderMask.strokeColor = NSColor.white.cgColor
        glassBorderMask.lineWidth = 1.2
        glassBorderGradient.mask = glassBorderMask
        cardBorder.layer?.addSublayer(glassBorderGradient)

        buildSnapGuides()
        buildFullscreenDiscoveryPill()
        buildFisheyeWarningBanner()
        resizeGrip.onResizeDelta = { [weak self] dx, dy in
            self?.handleResizeDelta(dx: dx, dy: dy)
        }
        resizeGrip.onResizeEnded = { [weak self] in
            self?.releaseResizeHold(reflow: true)
            self?.saveCurrentBounds()
        }
        layoutRoot.addSubview(resizeGrip)

        // Window dragging handler via mouseDown/mouseDragged monitor inside layoutRoot
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            self?.handleWindowDragEvent(event) ?? event
        }

        relayoutAll()
    }

    private func buildUnlockToolbar(width: CGFloat) {
        unlockToolbar.wantsLayer = true
        unlockToolbar.layer?.masksToBounds = true
        unlockToolbar.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 0.94).cgColor
        unlockToolbar.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        unlockToolbar.layer?.borderWidth = 1.0
        unlockToolbar.layer?.cornerRadius = 14
        unlockToolbar.isHidden = true

        // Row 1 buttons: Mode, Bg, Lines, Motion, Align, Vibe, Lock
        let lblMode = makeMicroLabel("Mode:")
        lblMode.frame = CGRect(x: 10, y: 10, width: 36, height: 14)
        unlockToolbar.addSubview(lblMode)

        styleToolbarPill(btnModeLyricsOnly, title: "Lyrics Only", action: #selector(onModeLyricsOnlyClicked))
        styleToolbarPill(btnModeSideBySide, title: "Album + Lyrics", action: #selector(onModeSideBySideClicked))
        styleToolbarPill(btnModeAlbumOnly, title: "Album Only", action: #selector(onModeAlbumOnlyClicked))
        btnModeLyricsOnly.frame = CGRect(x: 46, y: 6, width: 70, height: 22)
        btnModeSideBySide.frame = CGRect(x: 119, y: 6, width: 86, height: 22)
        btnModeAlbumOnly.frame = CGRect(x: 208, y: 6, width: 70, height: 22)

        let lblBg = makeMicroLabel("Bg:")
        lblBg.frame = CGRect(x: 284, y: 10, width: 20, height: 14)
        unlockToolbar.addSubview(lblBg)
        styleToolbarPill(btnBgTransparent, title: "Transparent", action: #selector(onBgTransparentClicked))
        styleToolbarPill(btnBgGlass, title: "Glassify", action: #selector(onBgGlassClicked))
        btnBgTransparent.frame = CGRect(x: 306, y: 6, width: 72, height: 22)
        btnBgGlass.frame = CGRect(x: 381, y: 6, width: 54, height: 22)

        let lblLines = makeMicroLabel("Lines:")
        lblLines.frame = CGRect(x: 441, y: 10, width: 34, height: 14)
        unlockToolbar.addSubview(lblLines)
        styleToolbarPill(btnLinesAuto, title: "Auto", action: #selector(onLinesAutoClicked))
        styleToolbarPill(btnLines2, title: "2", action: #selector(onLines2Clicked))
        styleToolbarPill(btnLines3, title: "3", action: #selector(onLines3Clicked))
        styleToolbarPill(btnLines5, title: "5", action: #selector(onLines5Clicked))
        btnLinesAuto.frame = CGRect(x: 477, y: 6, width: 36, height: 22)
        btnLines2.frame = CGRect(x: 515, y: 6, width: 22, height: 22)
        btnLines3.frame = CGRect(x: 539, y: 6, width: 22, height: 22)
        btnLines5.frame = CGRect(x: 563, y: 6, width: 22, height: 22)

        // Row 1B: Motion + Align + Vibe + Lock
        let lblMotion = makeMicroLabel("Motion:")
        lblMotion.frame = CGRect(x: 10, y: 34, width: 42, height: 14)
        unlockToolbar.addSubview(lblMotion)
        styleToolbarPill(btnMotionFluid, title: "Fluid", action: #selector(onMotionFluidClicked))
        styleToolbarPill(btnMotionMoonlight, title: "Moonlight Bloom", action: #selector(onMotionMoonlightClicked))
        btnMotionFluid.frame = CGRect(x: 54, y: 31, width: 42, height: 20)
        btnMotionMoonlight.frame = CGRect(x: 99, y: 31, width: 106, height: 20)

        alignTogglePanel.wantsLayer = true
        let lblAlign = makeMicroLabel("Align:")
        lblAlign.frame = CGRect(x: 0, y: 4, width: 34, height: 14)
        alignTogglePanel.addSubview(lblAlign)
        styleToolbarPill(btnAlignCenter, title: "Center", action: #selector(onAlignCenterClicked))
        styleToolbarPill(btnAlignLeft, title: "Left", action: #selector(onAlignLeftClicked))
        btnAlignCenter.frame = CGRect(x: 34, y: 0, width: 48, height: 20)
        btnAlignLeft.frame = CGRect(x: 85, y: 0, width: 38, height: 20)
        alignTogglePanel.frame = CGRect(x: 212, y: 31, width: 126, height: 20)

        styleToolbarPill(btnFisheye, title: "Fisheye", action: #selector(onFisheyeClicked))
        btnFisheye.frame = CGRect(x: 344, y: 31, width: 62, height: 20)

        styleToolbarPill(btnFullscreenVibe, title: "Vibe (⌥+F)", action: #selector(onFullscreenVibeClicked))
        btnFullscreenVibe.frame = CGRect(x: 454, y: 31, width: 76, height: 20)

        lblLockShortcut.font = NSFont.systemFont(ofSize: 10)
        lblLockShortcut.textColor = NSColor(srgbRed: 0x71 / 255.0, green: 0x71 / 255.0, blue: 0x7A / 255.0, alpha: 1.0)
        lblLockShortcut.frame = CGRect(x: 534, y: 34, width: 40, height: 14)
        unlockToolbar.addSubview(lblLockShortcut)

        styleToolbarPill(btnLockOverlay, title: "Lock", action: #selector(onLockClicked))
        btnLockOverlay.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        btnLockOverlay.layer?.borderColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0).cgColor
        btnLockOverlay.frame = CGRect(x: 576, y: 31, width: 46, height: 20)

        [btnModeLyricsOnly, btnModeSideBySide, btnModeAlbumOnly, btnBgTransparent, btnBgGlass,
         btnLinesAuto, btnLines2, btnLines3, btnLines5, btnMotionFluid, btnMotionMoonlight,
         alignTogglePanel, btnFisheye, btnFullscreenVibe, btnLockOverlay].forEach {
            unlockToolbar.addSubview($0)
        }

        // Row 2: Sliders & Checkboxes
        let chromeText = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)
        let tFont = makeMicroLabel("Font Size")
        tFont.frame = CGRect(x: 10, y: 56, width: 54, height: 13)
        lblFontSize.font = NSFont.systemFont(ofSize: 9.5); lblFontSize.textColor = chromeText; lblFontSize.alignment = .right
        lblFontSize.frame = CGRect(x: 64, y: 56, width: 34, height: 13)
        sliderFontSize.target = self; sliderFontSize.action = #selector(onFontSizeChanged)
        sliderFontSize.frame = CGRect(x: 10, y: 69, width: 88, height: 16)

        let tOp = makeMicroLabel("Opacity")
        tOp.frame = CGRect(x: 106, y: 56, width: 46, height: 13)
        lblOpacity.font = NSFont.systemFont(ofSize: 9.5); lblOpacity.textColor = chromeText; lblOpacity.alignment = .right
        lblOpacity.frame = CGRect(x: 152, y: 56, width: 36, height: 13)
        sliderOpacity.target = self; sliderOpacity.action = #selector(onOpacityChanged)
        sliderOpacity.frame = CGRect(x: 106, y: 69, width: 82, height: 16)

        let tSync = makeMicroLabel("Sync (⌥+[/])")
        tSync.frame = CGRect(x: 196, y: 56, width: 72, height: 13)
        lblSyncOffset.font = NSFont.systemFont(ofSize: 9.5); lblSyncOffset.textColor = chromeText; lblSyncOffset.alignment = .right
        lblSyncOffset.frame = CGRect(x: 266, y: 56, width: 44, height: 13)
        sliderSyncOffset.target = self; sliderSyncOffset.action = #selector(onSyncOffsetChanged)
        sliderSyncOffset.frame = CGRect(x: 196, y: 69, width: 114, height: 16)

        [tFont, lblFontSize, sliderFontSize, tOp, lblOpacity, sliderOpacity, tSync, lblSyncOffset, sliderSyncOffset].forEach {
            unlockToolbar.addSubview($0)
        }

        let checks: [(NSButton, Selector, CGRect)] = [
            (chkThemeLyrics, #selector(onThemeLyricsChecked), CGRect(x: 318, y: 54, width: 92, height: 16)),
            (chkGamingMode, #selector(onGamingModeChecked), CGRect(x: 414, y: 54, width: 84, height: 16)),
            (chkEcoFps, #selector(onEcoFpsChecked), CGRect(x: 500, y: 54, width: 62, height: 16)),
            (chkTrackBanner, #selector(onTrackBannerChecked), CGRect(x: 564, y: 54, width: 64, height: 16)),
            (chkAutoHide, #selector(onAutoHideChecked), CGRect(x: 318, y: 71, width: 74, height: 16)),
            (chkIdleClock, #selector(onIdleClockChecked), CGRect(x: 394, y: 71, width: 74, height: 16)),
            (chkSubLines, #selector(onSubLinesChecked), CGRect(x: 470, y: 71, width: 72, height: 16)),
            (chkAudioReactive, #selector(onAudioReactiveChecked), CGRect(x: 542, y: 71, width: 86, height: 16))
        ]
        for (btn, sel, fr) in checks {
            btn.font = NSFont.systemFont(ofSize: 10)
            btn.contentTintColor = chromeText
            btn.target = self
            btn.action = sel
            btn.frame = fr
            unlockToolbar.addSubview(btn)
        }

        // Row 3: YouTube / Browser Media & Dynamic Pacing Pill
        let lblBrowser = makeMicroLabel("Browser Media:")
        lblBrowser.frame = CGRect(x: 10, y: 95, width: 78, height: 14)
        unlockToolbar.addSubview(lblBrowser)
        styleToolbarPill(btnBrowserClock, title: "Show Clock", action: #selector(onBrowserClockClicked))
        styleToolbarPill(btnBrowserLyrics, title: "Lyrics (Clock if none)", action: #selector(onBrowserLyricsClicked))
        styleToolbarPill(btnBrowserPlayer, title: "Always Show Player", action: #selector(onBrowserPlayerClicked))
        btnBrowserClock.frame = CGRect(x: 90, y: 92, width: 72, height: 20)
        btnBrowserLyrics.frame = CGRect(x: 165, y: 92, width: 122, height: 20)
        btnBrowserPlayer.frame = CGRect(x: 290, y: 92, width: 112, height: 20)

        chkPacingPill.font = NSFont.systemFont(ofSize: 10)
        chkPacingPill.contentTintColor = chromeText
        chkPacingPill.target = self
        chkPacingPill.action = #selector(onPacingPillChecked)
        chkPacingPill.frame = CGRect(x: 412, y: 94, width: 170, height: 16)
        [btnBrowserClock, btnBrowserLyrics, btnBrowserPlayer, chkPacingPill].forEach { unlockToolbar.addSubview($0) }

        // Row 4: Album Art Size
        let lblArt = makeMicroLabel("Album Art Size:")
        lblArt.frame = CGRect(x: 10, y: 121, width: 80, height: 14)
        unlockToolbar.addSubview(lblArt)
        styleToolbarPill(btnArtCompact, title: "Compact", action: #selector(onAlbumArtPresetClicked))
        styleToolbarPill(btnArtSmall, title: "Small", action: #selector(onAlbumArtPresetClicked))
        styleToolbarPill(btnArtMedium, title: "Medium", action: #selector(onAlbumArtPresetClicked))
        styleToolbarPill(btnArtLarge, title: "Large", action: #selector(onAlbumArtPresetClicked))
        styleToolbarPill(btnArtDefault, title: "Default", action: #selector(onAlbumArtPresetClicked))
        btnArtCompact.frame = CGRect(x: 92, y: 118, width: 54, height: 20)
        btnArtSmall.frame = CGRect(x: 149, y: 118, width: 42, height: 20)
        btnArtMedium.frame = CGRect(x: 194, y: 118, width: 50, height: 20)
        btnArtLarge.frame = CGRect(x: 247, y: 118, width: 42, height: 20)
        btnArtDefault.frame = CGRect(x: 292, y: 118, width: 50, height: 20)

        sliderAlbumArt.target = self
        sliderAlbumArt.action = #selector(onAlbumArtSizeChanged)
        sliderAlbumArt.frame = CGRect(x: 350, y: 120, width: 120, height: 16)

        lblAlbumArt.font = NSFont.systemFont(ofSize: 9.5)
        lblAlbumArt.textColor = chromeText
        lblAlbumArt.frame = CGRect(x: 476, y: 121, width: 96, height: 14)

        [btnArtCompact, btnArtSmall, btnArtMedium, btnArtLarge, btnArtDefault, sliderAlbumArt, lblAlbumArt].forEach {
            unlockToolbar.addSubview($0)
        }

        // Row 5: Presets
        presetsRow.wantsLayer = true
        presetsRow.frame = CGRect(x: 10, y: 144, width: 610, height: 22)
        let lblPresets = makeMicroLabel("Presets:")
        lblPresets.frame = CGRect(x: 0, y: 4, width: 52, height: 14)
        presetsRow.addSubview(lblPresets)

        txtNoPresets.font = NSFont.systemFont(ofSize: 10, weight: .regular)
        txtNoPresets.textColor = NSColor(srgbRed: 0x71 / 255.0, green: 0x71 / 255.0, blue: 0x7A / 255.0, alpha: 1.0)
        txtNoPresets.frame = CGRect(x: 54, y: 4, width: 48, height: 14)
        presetsRow.addSubview(txtNoPresets)

        presetsScrollHost.wantsLayer = true
        presetsScrollHost.frame = CGRect(x: 54, y: 0, width: 416, height: 22)
        presetsRow.addSubview(presetsScrollHost)

        styleToolbarPill(btnPresetSaveAs, title: "+ Save", action: #selector(onPresetSaveAsClicked))
        btnPresetSaveAs.frame = CGRect(x: 474, y: 1, width: 56, height: 20)
        presetsRow.addSubview(btnPresetSaveAs)

        presetNamePanel.wantsLayer = true
        presetNamePanel.isHidden = true
        presetNamePanel.frame = CGRect(x: 474, y: 0, width: 136, height: 22)
        txtPresetName.font = NSFont.systemFont(ofSize: 10)
        txtPresetName.placeholderString = "Name"
        txtPresetName.target = self
        txtPresetName.action = #selector(onPresetSaveConfirmClicked)
        txtPresetName.frame = CGRect(x: 0, y: 1, width: 70, height: 20)
        presetNamePanel.addSubview(txtPresetName)

        styleToolbarPill(btnPresetSaveConfirm, title: "Save", action: #selector(onPresetSaveConfirmClicked))
        btnPresetSaveConfirm.frame = CGRect(x: 73, y: 1, width: 40, height: 20)
        presetNamePanel.addSubview(btnPresetSaveConfirm)

        styleToolbarPill(btnPresetSaveCancel, title: "✕", action: #selector(onPresetSaveCancelClicked))
        btnPresetSaveCancel.frame = CGRect(x: 115, y: 1, width: 20, height: 20)
        presetNamePanel.addSubview(btnPresetSaveCancel)
        presetsRow.addSubview(presetNamePanel)
        unlockToolbar.addSubview(presetsRow)

        // Row 6: Vibe Monitors (dynamically populated)
        vibeMonitorRow.wantsLayer = true
        vibeMonitorRow.isHidden = true
        vibeMonitorRow.frame = CGRect(x: 10, y: 170, width: 610, height: 22)
        unlockToolbar.addSubview(vibeMonitorRow)
        _ = width
    }

    private func buildLyricsOnlyView() {
        lyricsOnlyView.wantsLayer = true
        trackSwitchBanner.wantsLayer = true
        trackSwitchBanner.layer?.cornerRadius = 12
        trackSwitchBanner.layer?.opacity = 0
        trackSwitchBanner.isHidden = true

        let artFrame = NSView(frame: CGRect(x: 10, y: 6, width: 26, height: 26))
        artFrame.wantsLayer = true; artFrame.layer?.cornerRadius = 6; artFrame.layer?.masksToBounds = true
        artFrame.layer?.backgroundColor = NSColor(srgbRed: 0x11 / 255.0, green: 0x12 / 255.0, blue: 0x18 / 255.0, alpha: 1.0).cgColor
        bannerAlbumArt.frame = artFrame.bounds
        artFrame.addSubview(bannerAlbumArt)
        trackSwitchBanner.addSubview(artFrame)

        bannerMicroLabel.font = NSFont.systemFont(ofSize: 8.5, weight: .bold)
        bannerMicroLabel.textColor = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)
        bannerMicroLabel.frame = CGRect(x: 44, y: 4, width: 220, height: 10)
        trackSwitchBanner.addSubview(bannerMicroLabel)

        bannerTrackTitle.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        bannerTrackTitle.textColor = .white
        bannerTrackTitle.lineBreakMode = .byTruncatingTail
        bannerTrackTitle.frame = CGRect(x: 44, y: 14, width: 240, height: 14)
        trackSwitchBanner.addSubview(bannerTrackTitle)

        bannerTrackArtist.font = NSFont.systemFont(ofSize: 9.5)
        bannerTrackArtist.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        bannerTrackArtist.lineBreakMode = .byTruncatingTail
        bannerTrackArtist.frame = CGRect(x: 44, y: 27, width: 240, height: 12)
        trackSwitchBanner.addSubview(bannerTrackArtist)

        lyricsOnlyView.addSubview(trackSwitchBanner)
        lyricsOnlyView.addSubview(lyricsOnlyViewport)

        lyricsOnlyMoonlightStage.wantsLayer = true
        lyricsOnlyMoonlightStage.isHidden = true
        lyricsOnlyMoonlightStage.frame = lyricsOnlyViewport.bounds
        lyricsOnlyMoonlightStage.autoresizingMask = [.width, .height]
        lyricsOnlyMoonlightSourceHolder.wantsLayer = true
        lyricsOnlyMoonlightSourceHolder.frame = lyricsOnlyMoonlightStage.bounds
        lyricsOnlyMoonlightCanvas.wantsLayer = true
        lyricsOnlyMoonlightCanvas.frame = lyricsOnlyMoonlightSourceHolder.bounds
        lyricsOnlyMoonlightSourceHolder.addSubview(lyricsOnlyMoonlightCanvas)
        lyricsOnlyMoonlightStage.addSubview(lyricsOnlyMoonlightSourceHolder)
        lyricsOnlyViewport.addSubview(lyricsOnlyMoonlightStage)
        lyricsOnlyMoonlight = MoonlightBloomRenderer(stage: lyricsOnlyMoonlightCanvas, showInterludeNote: false)
        lyricsOnlyMoonlight?.useSupersampledGlyphs = false
        lyricsOnlyFisheye = FisheyeLens(
            targetView: lyricsOnlyMoonlightStage,
            sourceView: lyricsOnlyMoonlightCanvas,
            sourceHolder: lyricsOnlyMoonlightSourceHolder,
            sourceLayer: lyricsOnlyMoonlight?.contentLayer
        )
        lyricsOnlyFisheye?.onNeedsRerender = { [weak self] in
            self?.handleMoonlightStageBackingOrSizeChanged()
        }
    }

    private func buildSideBySideView() {
        sideBySideView.wantsLayer = true
        sideAlbumHoverZone.wantsLayer = true

        sideAlbumBorder.frame = CGRect(x: 0, y: 0, width: 150, height: 150)
        sideAlbumBorder.wantsLayer = true
        sideAlbumBorder.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
        sideAlbumBorder.layer?.cornerRadius = 14
        sideAlbumBorder.layer?.shadowColor = currentAccentColor.cgColor
        sideAlbumBorder.layer?.shadowRadius = 20
        sideAlbumBorder.layer?.shadowOffset = CGSize(width: 0, height: -4)
        sideAlbumBorder.layer?.shadowOpacity = 0.55

        sideFallbackIcon.frame = CGRect(x: 57, y: 57, width: 36, height: 36)
        sideFallbackIcon.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)
        sideFallbackIcon.contentTintColor = NSColor(srgbRed: 0x71 / 255.0, green: 0x71 / 255.0, blue: 0x7A / 255.0, alpha: 1.0)
        sideAlbumBorder.addSubview(sideFallbackIcon)

        sideAlbumArtImage.frame = sideAlbumBorder.bounds
        sideAlbumArtImage.wantsLayer = true
        sideAlbumArtImage.layer?.cornerRadius = 14
        sideAlbumArtImage.layer?.masksToBounds = true
        sideAlbumBorder.addSubview(sideAlbumArtImage)

        buildMiniMediaControls(in: sideMediaControlsOverlay, playPauseBtn: sidePlayPauseBtn)
        sideMediaControlsOverlay.frame = CGRect(x: 17, y: 55, width: 116, height: 40)
        sideAlbumBorder.addSubview(sideMediaControlsOverlay)

        sideAlbumHoverZone.frame = CGRect(x: 0, y: 0, width: 150, height: 150)
        sideAlbumHoverZone.addSubview(sideAlbumBorder)
        sideAlbumHoverZone.onMouseEntered = { [weak self] in
            guard let self = self, !self.isLocked else { return }
            self.showMediaControls(true)
        }
        sideAlbumHoverZone.onMouseExited = { [weak self] in
            guard let self = self, !self.isHoldingMediaShortcut else { return }
            self.showMediaControls(false)
        }
        sideBySideView.addSubview(sideAlbumHoverZone)

        sideTrackTitle.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        sideTrackTitle.textColor = NSColor(srgbRed: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF5 / 255.0, alpha: 1.0)
        sideTrackTitle.lineBreakMode = .byTruncatingTail
        sideBySideView.addSubview(sideTrackTitle)

        sideTrackArtist.font = NSFont.systemFont(ofSize: 11)
        sideTrackArtist.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        sideTrackArtist.lineBreakMode = .byTruncatingTail
        sideBySideView.addSubview(sideTrackArtist)

        sideProgressTrack.wantsLayer = true
        sideProgressTrack.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
        sideProgressTrack.layer?.cornerRadius = 1.5
        sideProgressTrack.layer?.masksToBounds = true
        sideProgressFill.colors = [currentAccentColor.cgColor, NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0).cgColor]
        sideProgressFill.startPoint = CGPoint(x: 0, y: 0.5); sideProgressFill.endPoint = CGPoint(x: 1, y: 0.5)
        sideProgressFill.frame = CGRect(x: 0, y: 0, width: 0, height: 3)
        sideProgressTrack.layer?.addSublayer(sideProgressFill)
        sideBySideView.addSubview(sideProgressTrack)

        sideCurrentTime.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        sideCurrentTime.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        sideBySideView.addSubview(sideCurrentTime)

        sideTotalTime.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        sideTotalTime.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        sideTotalTime.alignment = .right
        sideBySideView.addSubview(sideTotalTime)

        sideBySideView.addSubview(sideLyricsViewport)

        sideMoonlightStage.wantsLayer = true
        sideMoonlightStage.isHidden = true
        sideMoonlightStage.frame = sideLyricsViewport.bounds
        sideMoonlightStage.autoresizingMask = [.width, .height]
        sideMoonlightSourceHolder.wantsLayer = true
        sideMoonlightSourceHolder.frame = sideMoonlightStage.bounds
        sideMoonlightCanvas.wantsLayer = true
        sideMoonlightCanvas.frame = sideMoonlightSourceHolder.bounds
        sideMoonlightSourceHolder.addSubview(sideMoonlightCanvas)
        sideMoonlightStage.addSubview(sideMoonlightSourceHolder)
        sideLyricsViewport.addSubview(sideMoonlightStage)
        sideMoonlight = MoonlightBloomRenderer(stage: sideMoonlightCanvas, showInterludeNote: false)
        sideMoonlight?.useSupersampledGlyphs = false
        sideFisheye = FisheyeLens(
            targetView: sideMoonlightStage,
            sourceView: sideMoonlightCanvas,
            sourceHolder: sideMoonlightSourceHolder,
            sourceLayer: sideMoonlight?.contentLayer
        )
        sideFisheye?.onNeedsRerender = { [weak self] in
            self?.handleMoonlightStageBackingOrSizeChanged()
        }
    }

    private func buildAlbumOnlyView() {
        albumOnlyView.wantsLayer = true
        albumOnlyHoverZone.wantsLayer = true

        albumOnlyBorder.frame = CGRect(x: 0, y: 0, width: 165, height: 165)
        albumOnlyBorder.wantsLayer = true
        albumOnlyBorder.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
        albumOnlyBorder.layer?.cornerRadius = 16
        albumOnlyBorder.layer?.shadowColor = currentAccentColor.cgColor
        albumOnlyBorder.layer?.shadowRadius = 20
        albumOnlyBorder.layer?.shadowOffset = CGSize(width: 0, height: -4)
        albumOnlyBorder.layer?.shadowOpacity = 0.55

        albumOnlyFallbackIcon.frame = CGRect(x: 60.5, y: 60.5, width: 44, height: 44)
        albumOnlyFallbackIcon.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)
        albumOnlyFallbackIcon.contentTintColor = NSColor(srgbRed: 0x71 / 255.0, green: 0x71 / 255.0, blue: 0x7A / 255.0, alpha: 1.0)
        albumOnlyBorder.addSubview(albumOnlyFallbackIcon)

        albumOnlyImage.frame = albumOnlyBorder.bounds
        albumOnlyImage.wantsLayer = true
        albumOnlyImage.layer?.cornerRadius = 16
        albumOnlyImage.layer?.masksToBounds = true
        albumOnlyBorder.addSubview(albumOnlyImage)

        buildMiniMediaControls(in: albumOnlyMediaControlsOverlay, playPauseBtn: albumOnlyPlayPauseBtn)
        albumOnlyMediaControlsOverlay.frame = CGRect(x: 24.5, y: 62.5, width: 116, height: 40)
        albumOnlyBorder.addSubview(albumOnlyMediaControlsOverlay)

        albumOnlyHoverZone.frame = CGRect(x: 0, y: 0, width: 165, height: 165)
        albumOnlyHoverZone.addSubview(albumOnlyBorder)
        albumOnlyHoverZone.onMouseEntered = { [weak self] in
            guard let self = self, !self.isLocked else { return }
            self.showMediaControls(true)
        }
        albumOnlyHoverZone.onMouseExited = { [weak self] in
            guard let self = self, !self.isHoldingMediaShortcut else { return }
            self.showMediaControls(false)
        }
        albumOnlyView.addSubview(albumOnlyHoverZone)

        albumOnlyProgressTrack.wantsLayer = true
        albumOnlyProgressTrack.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
        albumOnlyProgressTrack.layer?.cornerRadius = 1.75
        albumOnlyProgressTrack.layer?.masksToBounds = true
        albumOnlyProgressFill.colors = [currentAccentColor.cgColor, NSColor(srgbRed: 0x81 / 255.0, green: 0x8C / 255.0, blue: 0xF8 / 255.0, alpha: 1.0).cgColor]
        albumOnlyProgressFill.startPoint = CGPoint(x: 0, y: 0.5); albumOnlyProgressFill.endPoint = CGPoint(x: 1, y: 0.5)
        albumOnlyProgressFill.frame = CGRect(x: 0, y: 0, width: 0, height: 3.5)
        albumOnlyProgressTrack.layer?.addSublayer(albumOnlyProgressFill)
        albumOnlyView.addSubview(albumOnlyProgressTrack)

        albumOnlyCurrentTime.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        albumOnlyCurrentTime.textColor = NSColor(srgbRed: 0x94 / 255.0, green: 0xA3 / 255.0, blue: 0xB8 / 255.0, alpha: 1.0)
        albumOnlyView.addSubview(albumOnlyCurrentTime)

        albumOnlyTotalTime.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        albumOnlyTotalTime.textColor = NSColor(srgbRed: 0x94 / 255.0, green: 0xA3 / 255.0, blue: 0xB8 / 255.0, alpha: 1.0)
        albumOnlyTotalTime.alignment = .right
        albumOnlyView.addSubview(albumOnlyTotalTime)

        albumOnlyTrackTitle.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        albumOnlyTrackTitle.textColor = NSColor(srgbRed: 0xF8 / 255.0, green: 0xFA / 255.0, blue: 0xFC / 255.0, alpha: 1.0)
        albumOnlyTrackTitle.alignment = .center
        albumOnlyTrackTitle.lineBreakMode = .byTruncatingTail
        albumOnlyView.addSubview(albumOnlyTrackTitle)

        albumOnlyTrackArtist.font = NSFont.systemFont(ofSize: 12)
        albumOnlyTrackArtist.textColor = NSColor(srgbRed: 0x94 / 255.0, green: 0xA3 / 255.0, blue: 0xB8 / 255.0, alpha: 1.0)
        albumOnlyTrackArtist.alignment = .center
        albumOnlyTrackArtist.lineBreakMode = .byTruncatingTail
        albumOnlyView.addSubview(albumOnlyTrackArtist)
    }

    private func buildMiniMediaControls(in overlay: FlippedView, playPauseBtn: NSButton) {
        overlay.wantsLayer = true
        overlay.layer?.backgroundColor = NSColor(srgbRed: 0x0B / 255.0, green: 0x0E / 255.0, blue: 0x17 / 255.0, alpha: 0.88).cgColor
        overlay.layer?.cornerRadius = 18
        overlay.layer?.borderWidth = 1
        overlay.layer?.borderColor = NSColor.white.withAlphaComponent(0.33).cgColor
        overlay.layer?.opacity = 0
        overlay.isHidden = true

        func styleBtn(_ b: NSButton, symbol: String, x: CGFloat, sel: Selector) {
            b.frame = CGRect(x: x, y: 5, width: 30, height: 30)
            b.isBordered = false; b.wantsLayer = true
            b.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.20).cgColor
            b.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
            b.layer?.borderWidth = 1; b.layer?.cornerRadius = 15
            if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
                b.image = img.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
                b.contentTintColor = .white
            }
            b.target = self; b.action = sel
            overlay.addSubview(b)
        }

        styleBtn(NSButton(), symbol: "backward.fill", x: 8, sel: #selector(onMediaPrevClicked))
        styleBtn(playPauseBtn, symbol: "play.fill", x: 43, sel: #selector(onMediaPlayPauseClicked))
        styleBtn(NSButton(), symbol: "forward.fill", x: 78, sel: #selector(onMediaNextClicked))
    }

    private func buildIdleClockRoot() {
        idleClockRoot.wantsLayer = true
        idleClockRoot.isHidden = true
        idleClockRoot.layer?.opacity = 0
        idleClockRoot.layer?.shadowColor = NSColor.black.cgColor
        idleClockRoot.layer?.shadowOpacity = 0.45
        idleClockRoot.layer?.shadowRadius = 8
        idleClockRoot.layer?.shadowOffset = CGSize(width: 0, height: -1)

        let digitsW: CGFloat = 38 * 4 + 18
        var x: CGFloat = 0
        for idx in 0..<4 {
            let slot = ClockDigitSlot()
            slot.clipView.frame = CGRect(x: x, y: 0, width: 38, height: 58)
            slot.clipView.wantsLayer = true
            slot.clipView.layer?.masksToBounds = true
            for lbl in [slot.currentLabel, slot.nextLabel] {
                lbl.font = NSFont.systemFont(ofSize: 46, weight: .bold)
                lbl.textColor = .white
                lbl.alignment = .center
                lbl.wantsLayer = true
                lbl.frame = CGRect(x: 0, y: 0, width: 38, height: 58)
                slot.clipView.addSubview(lbl)
            }
            slot.nextLabel.frame.origin.y = 58
            slot.nextLabel.layer?.opacity = 0
            idleClockRoot.addSubview(slot.clipView)
            clockSlots.append(slot)
            x += 38

            if idx == 1 {
                let colon = NSTextField(labelWithString: ":")
                colon.font = NSFont.systemFont(ofSize: 42, weight: .bold)
                colon.textColor = NSColor.white.withAlphaComponent(0.6)
                colon.alignment = .center
                colon.frame = CGRect(x: x, y: -4, width: 18, height: 58)
                idleClockRoot.addSubview(colon)
                x += 18
            }
        }

        idleClockDateText.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        idleClockDateText.textColor = NSColor.white.withAlphaComponent(0.70)
        idleClockDateText.alignment = .center
        idleClockDateText.frame = CGRect(x: -40, y: 66, width: digitsW + 80, height: 18)
        idleClockRoot.addSubview(idleClockDateText)
    }

    private func buildSnapGuides() {
        for guide in [snapGuideLeft, snapGuideRight, snapGuideTop, snapGuideBottom, snapGuideCenterX, snapGuideCenterY] {
            guide.wantsLayer = true
            guide.layer?.backgroundColor = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 0.35).cgColor
            guide.isHidden = true
            layoutRoot.addSubview(guide)
        }
    }

    private func relayoutAll() {
        let sz = panel.frame.size
        layoutRoot.frame = CGRect(origin: .zero, size: sz)

        let margin: CGFloat = 8
        let toolbarVisible = !isLocked
        let tbH = currentToolbarHeight
        let cardTop: CGFloat = toolbarVisible ? (margin + tbH + 8) : margin
        if toolbarVisible {
            unlockToolbar.frame = CGRect(x: margin, y: margin, width: max(240, sz.width - margin * 2), height: tbH)
        }

        let cardH = max(84, sz.height - cardTop - margin)
        let cardW = max(240, sz.width - margin * 2)
        cardBorder.frame = CGRect(x: margin, y: cardTop, width: cardW, height: cardH)
        updateGlassSpecularBorder()
        moonlightBackdrop.frame = cardBorder.bounds
        moonlightEdgeLayer.frame = moonlightBackdrop.bounds
        glassBackgroundContainer.frame = cardBorder.bounds
        backdropImageA.frame = glassBackgroundContainer.bounds
        backdropImageB.frame = glassBackgroundContainer.bounds
        topSheenView.frame = CGRect(x: 22, y: 0, width: max(40, cardW - 44), height: 1.5)
        topSheenView.layer?.sublayers?.first?.frame = topSheenView.bounds

        mediaContentRoot.frame = cardBorder.bounds

        // Mode 1: Lyrics Only
        lyricsOnlyView.frame = CGRect(x: 14, y: 8, width: max(180, cardW - 28), height: max(80, cardH - 18))
        let bannerW: CGFloat = min(300, lyricsOnlyView.bounds.width - 12)
        trackSwitchBanner.frame = CGRect(x: (lyricsOnlyView.bounds.width - bannerW) * 0.5, y: 0, width: bannerW, height: 44)
        let lyrY: CGFloat = trackSwitchBanner.isHidden ? 0 : 52
        lyricsOnlyViewport.frame = CGRect(x: 0, y: lyrY, width: lyricsOnlyView.bounds.width, height: max(60, lyricsOnlyView.bounds.height - lyrY))
        lyricsOnlyViewport.fadeMargin = lyricsOnlyViewport.bounds.height < 200 ? 0.08 : 0.12
        lyricsOnlyMoonlightStage.frame = lyricsOnlyViewport.bounds
        applyLensStageLayout(
            stage: lyricsOnlyMoonlightStage,
            holder: lyricsOnlyMoonlightSourceHolder,
            canvas: lyricsOnlyMoonlightCanvas,
            lens: usesWidgetLens && !isInIdleClockMode
        )

        // Mode 2 & 3 containers & Album Art dynamic sizing
        sideBySideView.frame = CGRect(x: 16, y: 12, width: max(220, cardW - 32), height: max(100, cardH - 24))
        albumOnlyView.frame = mediaContentRoot.bounds
        applyAlbumArtSize()

        // Idle Clock
        let clockW: CGFloat = 38 * 4 + 18
        idleClockRoot.frame = CGRect(x: (cardW - clockW) * 0.5, y: (cardH - 86) * 0.5, width: clockW, height: 86)

        // Snap guides & Resize grip
        snapGuideLeft.frame = CGRect(x: margin, y: cardTop, width: 1, height: cardH)
        snapGuideRight.frame = CGRect(x: margin + cardW - 1, y: cardTop, width: 1, height: cardH)
        snapGuideTop.frame = CGRect(x: margin, y: cardTop, width: cardW, height: 1)
        snapGuideBottom.frame = CGRect(x: margin, y: cardTop + cardH - 1, width: cardW, height: 1)
        snapGuideCenterX.frame = CGRect(x: margin + cardW * 0.5, y: cardTop, width: 1, height: cardH)
        snapGuideCenterY.frame = CGRect(x: margin, y: cardTop + cardH * 0.5, width: cardW, height: 1)
        resizeGrip.frame = CGRect(x: sz.width - 26, y: sz.height - 26, width: 14, height: 14)

        let pillW = min(286.0, max(210.0, cardW - 24.0))
        fullscreenPill.frame = CGRect(x: margin + (cardW - pillW) * 0.5, y: cardTop + cardH - 36, width: pillW, height: 28)
        let warnW = min(340.0, max(230.0, cardW - 24.0))
        fisheyeWarningBanner.frame = CGRect(x: margin + (cardW - warnW) * 0.5, y: cardTop + cardH - 52, width: warnW, height: 44)
    }

    private func updateGlassSpecularBorder() {
        let bounds = cardBorder.bounds
        glassBorderGradient.frame = bounds
        glassBorderGradient.colors = [
            NSColor.white.withAlphaComponent(0.38).cgColor,
            currentAccentColor.withAlphaComponent(0.24).cgColor,
            NSColor.white.withAlphaComponent(0.08).cgColor
        ]
        let insetRect = bounds.insetBy(dx: 0.6, dy: 0.6)
        if insetRect.width > 4 && insetRect.height > 4 {
            glassBorderMask.frame = bounds
            glassBorderMask.path = CGPath(roundedRect: insetRect, cornerWidth: 21.4, cornerHeight: 21.4, transform: nil)
        }
    }

    private func makeMicroLabel(_ text: String) -> NSTextField {
        let tf = NSTextField(labelWithString: text)
        tf.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        tf.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        return tf
    }

    private func styleToolbarPill(_ btn: NSButton, title: String, action: Selector) {
        btn.isBordered = false; btn.wantsLayer = true
        btn.layer?.cornerRadius = 6; btn.layer?.borderWidth = 1
        btn.attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)]
        )
        btn.target = self; btn.action = sel(action)
    }

    private func sel(_ s: Selector) -> Selector { s }

    // MARK: - Dragging, Snapping & Resizing

    private func handleWindowDragEvent(_ event: NSEvent) -> NSEvent? {
        guard event.window === panel, !isLocked else { return event }
        let loc = event.locationInWindow
        let viewPt = layoutRoot.convert(loc, from: nil)

        switch event.type {
        case .leftMouseDown:
            if resizeGrip.frame.contains(viewPt) { return event }
            if let hit = layoutRoot.hitTest(loc), hit is NSControl || (hit.superview is NSControl) {
                return event
            }
            isDraggingWindow = true
            dragStartMouse = NSEvent.mouseLocation
            dragStartOrigin = panel.frame.origin
            return nil
        case .leftMouseDragged:
            guard isDraggingWindow else { return event }
            let cur = NSEvent.mouseLocation
            var newX = dragStartOrigin.x + (cur.x - dragStartMouse.x)
            var newY = dragStartOrigin.y + (cur.y - dragStartMouse.y)

            let frameW = panel.frame.width
            let frameH = panel.frame.height
            let screenVis = (panel.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let snapThreshold: CGFloat = 14

            var snapL = false, snapR = false, snapT = false, snapB = false, snapCX = false, snapCY = false
            if abs(newX - screenVis.minX) <= snapThreshold { newX = screenVis.minX; snapL = true }
            else if abs((newX + frameW) - screenVis.maxX) <= snapThreshold { newX = screenVis.maxX - frameW; snapR = true }
            else if abs((newX + frameW * 0.5) - screenVis.midX) <= snapThreshold { newX = screenVis.midX - frameW * 0.5; snapCX = true }

            if abs((newY + frameH) - screenVis.maxY) <= snapThreshold { newY = screenVis.maxY - frameH; snapT = true }
            else if abs(newY - screenVis.minY) <= snapThreshold { newY = screenVis.minY; snapB = true }
            else if abs((newY + frameH * 0.5) - screenVis.midY) <= snapThreshold { newY = screenVis.midY - frameH * 0.5; snapCY = true }

            panel.setFrameOrigin(NSPoint(x: newX, y: newY))
            snapGuideLeft.isHidden = !snapL
            snapGuideRight.isHidden = !snapR
            snapGuideTop.isHidden = !snapT
            snapGuideBottom.isHidden = !snapB
            snapGuideCenterX.isHidden = !snapCX
            snapGuideCenterY.isHidden = !snapCY
            return nil
        case .leftMouseUp:
            if isDraggingWindow {
                isDraggingWindow = false
                hideAllSnapGuides()
                saveCurrentBounds()
                return nil
            }
            if isResizingWidget {
                releaseResizeHold(reflow: true)
                saveCurrentBounds()
            }
            return event
        default:
            return event
        }
    }

    private func beginResizeHold() {
        guard !isResizingWidget else { return }
        isResizingWidget = true
        lyricsOnlyMoonlight?.holdLayout = true
        sideMoonlight?.holdLayout = true
    }

    private func releaseResizeHold(reflow: Bool) {
        layoutSettleWorkItem?.cancel()
        layoutSettleWorkItem = nil
        let wasHeld = isResizingWidget
            || (lyricsOnlyMoonlight?.holdLayout == true)
            || (sideMoonlight?.holdLayout == true)
        isResizingWidget = false
        lyricsOnlyMoonlight?.holdLayout = false
        sideMoonlight?.holdLayout = false
        if reflow && wasHeld && !isClosing {
            computeStaticLineLayouts()
            ensureRenderingStarted()
        }
    }

    private func handleResizeDelta(dx: CGFloat, dy: CGFloat) {
        guard !isLocked else {
            releaseResizeHold(reflow: false)
            return
        }
        beginResizeHold()
        var fr = panel.frame
        let minW: CGFloat = 320
        let minH: CGFloat = isLocked ? 160 : (currentToolbarHeight + 96)
        let newW = max(minW, fr.width + dx)
        let newH = max(minH, fr.height + dy)
        let dh = newH - fr.height
        fr.size = NSSize(width: newW, height: newH)
        fr.origin.y -= dh // keep top-left pinned!
        panel.setFrame(fr, display: true)
        relayoutAll()
        ensureRenderingStarted()
        scheduleLayoutRefresh()
    }

    private func scheduleLayoutRefresh() {
        layoutSettleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isClosing else { return }
            self.releaseResizeHold(reflow: true)
        }
        layoutSettleWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    private func hideAllSnapGuides() {
        [snapGuideLeft, snapGuideRight, snapGuideTop, snapGuideBottom, snapGuideCenterX, snapGuideCenterY].forEach {
            $0.isHidden = true
        }
    }

    // MARK: - Settings & Lifecycle

    private func restoreSettingsAndPosition() {
        isLocked = settings.isLocked
        isManuallyHidden = settings.isHidden
        isAutoHidden = false

        placeWidgetOnConnectedDisplay()
        syncControlsToSettings()

        refreshVibeMonitors()
        refreshPresetsUI()
        applyAlbumArtSize()
        applyGamingMode(settings.gamingMode)
        applyLockState(isLocked)
        applyDisplayModeAndTheme()

        if isManuallyHidden {
            panel.orderOut(nil)
        }
    }

    private func syncControlsToSettings() {
        sliderFontSize.doubleValue = settings.fontSize
        lblFontSize.stringValue = String(format: "%.0fpx", settings.fontSize)

        sliderOpacity.doubleValue = settings.opacity
        lblOpacity.stringValue = "\(Int(settings.opacity * 100))%"
        cardBorder.layer?.opacity = Float(settings.opacity)

        sliderSyncOffset.doubleValue = Double(settings.syncOffsetMs)
        lblSyncOffset.stringValue = "\(settings.syncOffsetMs >= 0 ? "+" : "")\(settings.syncOffsetMs) ms"

        sliderAlbumArt.doubleValue = settings.widgetAlbumArtSize
        albumArtReady = true

        chkThemeLyrics.state = settings.themeColoredLyrics ? .on : .off
        chkAutoHide.state = settings.autoHideWhenPaused ? .on : .off
        chkPacingPill.state = settings.showKineticPacingPill ? .on : .off
        chkIdleClock.state = settings.showIdleClock ? .on : .off
        chkSubLines.state = settings.showSubLines ? .on : .off
        chkAudioReactive.state = settings.audioReactiveGlow ? .on : .off
        chkTrackBanner.state = settings.showTrackSwitchBanner ? .on : .off
        chkGamingMode.state = settings.gamingMode ? .on : .off
        chkEcoFps.state = settings.fpsCap <= 30 ? .on : .off
    }

    private func placeWidgetOnConnectedDisplay() {
        let w = max(320.0, settings.width)
        let h = max(160.0, settings.height)
        guard settings.hasCustomPosition else { return }
        let saved = Self.macRectFromTopDown(left: settings.left, top: settings.top, width: w, height: h)
        let onScreen = NSScreen.screens.contains { screen in
            let vis = screen.visibleFrame.intersection(saved)
            return !vis.isNull && vis.width >= 48 && vis.height >= 32
        }
        if onScreen {
            panel.setFrame(saved, display: false)
        } else if let vis = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            let clampedX = min(max(saved.origin.x, vis.minX), max(vis.minX, vis.maxX - w))
            let clampedY = min(max(saved.origin.y, vis.minY), max(vis.minY, vis.maxY - h))
            panel.setFrame(NSRect(x: clampedX, y: clampedY, width: w, height: h), display: false)
        }
        relayoutAll()
    }

    func showAfterWelcome(centerIfNeeded: Bool) {
        if centerIfNeeded && !settings.hasCustomPosition {
            let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let fr = panel.frame
            let centered = NSRect(
                x: screen.midX - fr.width * 0.5,
                y: screen.midY - fr.height * 0.5,
                width: fr.width,
                height: fr.height
            )
            panel.setFrame(centered, display: true)
            saveCurrentBounds()
        }
        applyEffectiveVisibility()
        panel.alphaValue = 0
        if !isManuallyHidden && !isFullscreenActive {
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.30
                panel.animator().alphaValue = 1.0
            }, completionHandler: { [weak self] in
                self?.updateFullscreenPill()
            })
        }
        updateFullscreenPill()
        ensureRenderingStarted()
    }

    private func saveCurrentBounds(debounced: Bool = false) {
        guard !isClosing, !applyingPreset else { return }
        let fr = panel.frame
        let topDown = Self.topDownOrigin(fromMacRect: fr)
        settings.left = topDown.left
        settings.top = topDown.top
        settings.width = Double(fr.width)
        settings.height = Double(fr.height)
        settings.isLocked = isLocked
        settings.isHidden = isManuallyHidden
        settings.hasCustomPosition = true
        updatePresetHighlight()
        if debounced {
            scheduleSettingsSave()
        } else {
            flushSettingsSave()
        }
    }

    private func scheduleSettingsSave() {
        settingsSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isClosing else { return }
            SettingsService.save(self.settings)
        }
        settingsSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    private func flushSettingsSave() {
        settingsSaveWorkItem?.cancel()
        settingsSaveWorkItem = nil
        SettingsService.save(settings)
    }

    // MARK: - Media Wiring & Track Handling

    private func wireMediaService() {
        mediaService.onTrackChanged = { [weak self] track in
            self?.onTrackChanged(track)
        }
        mediaService.onArtworkUpdated = { [weak self] track in
            self?.onArtworkUpdated(track)
        }
        mediaService.onPlaybackStateChanged = { [weak self] playing in
            self?.onPlaybackStateChanged(playing)
        }
        mediaService.onBrowserSuppressionChanged = { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, !self.isFullscreenActive else { return }
                self.updateAutoHideState(self.mediaService.isPlaying)
            }
        }
        mediaService.onTimelineResynced = { [weak self] _ in
            self?.lyricsOnlyMoonlight?.notifySeek()
            self?.sideMoonlight?.notifySeek()
            self?.ensureRenderingStarted()
            self?.vibeWindow?.handleTimelineResyncedFromMainWindow()
        }
        audioBeatService.onBassEnergyChanged = { [weak self] bass in
            self?.currentBassEnergy = bass
        }
        audioBeatService.onBeatUpdated = { [weak self] bass, impulse in
            self?.currentBassEnergy = bass
            self?.vibeWindow?.handleBeatUpdatedFromMainWindow(bass: bass, impulse: impulse)
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, !self.isClosing else { return }
            self.refreshVibeMonitors()
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.releaseResizeHold(reflow: true)
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            self?.releaseResizeHold(reflow: true)
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeScreenNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            self?.handleMoonlightStageBackingOrSizeChanged()
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeBackingPropertiesNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            self?.handleMoonlightStageBackingOrSizeChanged()
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleSystemWake()
        }
    }

    func handleSystemWake() {
        guard !isClosing else { return }
        lastFrameTimestamp = ProcessInfo.processInfo.systemUptime
        guard !isFullscreenActive, !isManuallyHidden else { return }
        if isInIdleClockMode {
            updateClockTime(dt: 0.016, forceUpdate: true)
            restClockUntilNextMinute()
        } else {
            ensureRenderingStarted()
        }
    }

    private func onTrackChanged(_ track: TrackInfo) {
        trackSequenceId += 1
        let seqId = trackSequenceId
        trackLoadTask?.cancel()

        bannerHideWorkItem?.cancel()
        trackSwitchBanner.isHidden = true
        currentActiveIndex = -1
        lastRenderEffectivePos = 0
        beginBrowserLookup(track)
        currentLyrics = .empty()
        rebuildLyricsViews()

        if !track.isValid {
            applyInvalidTrackState(track)
            return
        }
        if track.isDjOrInterstitial {
            resolveBrowserClock(track)
            applyInterstitialTrackState(track)
            return
        }

        if let vw = vibeWindow, isFullscreenActive {
            vw.updateTrackFromMainWindow(track)
        }

        updateTrackMetadataDisplay(track)
        applyAlbumArtThumbnail(track.thumbnail)
        applyDisplayModeAndTheme()
        if !clockForBrowser {
            triggerTrackSwitchBanner(track)
        }

        if !isFullscreenActive {
            updateAutoHideState(mediaService.isPlaying)
            ensureRenderingStarted()
        }

        trackLoadTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard let self = self, !Task.isCancelled, seqId == self.trackSequenceId else { return }

            if let thumb = track.thumbnail {
                let pal = ColorExtractor.extractPalette(from: thumb)
                guard !Task.isCancelled, seqId == self.trackSequenceId else { return }
                self.applyExtractedPalette(pal)

                if !self.isFullscreenActive {
                    Task.detached(priority: .utility) {
                        let baked = ColorExtractor.bakeAmbientBackdrop(from: thumb)
                        if let baked = baked {
                            DispatchQueue.main.async {
                                guard seqId == self.trackSequenceId else { return }
                                self.crossfadeBackdrop(baked)
                            }
                        }
                    }
                }
            } else {
                self.applyExtractedPalette(.default())
            }

            let doc = await self.lyricsService.getLyrics(for: track) { upgraded in
                DispatchQueue.main.async {
                    guard seqId == self.trackSequenceId else { return }
                    self.currentLyrics = upgraded
                    self.rebuildLyricsViews(isLateUpgrade: true)
                    self.applyDisplayModeAndTheme()
                    if let vw = self.vibeWindow, self.isFullscreenActive {
                        vw.updateLyricsFromMainWindow(upgraded, for: track)
                    } else {
                        self.ensureRenderingStarted()
                    }
                }
            }
            guard !Task.isCancelled, seqId == self.trackSequenceId else { return }
            self.currentLyrics = doc
            self.resolveBrowserClock(track)
            self.rebuildLyricsViews()
            self.applyDisplayModeAndTheme()
            if let vw = self.vibeWindow, self.isFullscreenActive {
                vw.updateLyricsFromMainWindow(doc, for: track)
            } else {
                self.updateAutoHideState(self.mediaService.isPlaying)
                self.ensureRenderingStarted()
            }
        }
    }

    private func onArtworkUpdated(_ track: TrackInfo) {
        guard track.isValid, track.cacheKey == mediaService.currentTrack.cacheKey else { return }
        let seqId = trackSequenceId
        applyAlbumArtThumbnail(track.thumbnail)
        applyDisplayModeAndTheme()

        if let vw = vibeWindow, isFullscreenActive {
            vw.updateArtworkFromMainWindow(track)
        } else if let thumb = track.thumbnail {
            Task.detached(priority: .utility) { [weak self] in
                let baked = ColorExtractor.bakeAmbientBackdrop(from: thumb)
                if let baked = baked {
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self, seqId == self.trackSequenceId else { return }
                        self.crossfadeBackdrop(baked)
                    }
                }
            }
        }
    }

    private func onPlaybackStateChanged(_ isPlaying: Bool) {
        updateMediaControlsPlayPauseIcon(isPlaying)
        if let vw = vibeWindow, isFullscreenActive {
            vw.updatePlaybackStateFromMainWindow(isPlaying)
        } else {
            if isPlaying { ensureRenderingStarted() }
            updateAutoHideState(isPlaying)
            audioBeatService.updateState(isPlaying: isPlaying, isGamingMode: settings.gamingMode, isAudioReactiveEnabled: settings.audioReactiveGlow)
        }
    }

    private func applyInvalidTrackState(_ track: TrackInfo) {
        vibeWindow?.updateTrackFromMainWindow(track)
        sideTrackTitle.stringValue = "No Track Playing"
        sideTrackArtist.stringValue = "Play music in Spotify, Apple Music, or browser"
        albumOnlyTrackTitle.stringValue = "No Track Playing"
        albumOnlyTrackArtist.stringValue = "Play music in Spotify, Apple Music, or browser"
        sideAlbumArtImage.image = nil; albumOnlyImage.image = nil; bannerAlbumArt.image = nil
        sideFallbackIcon.isHidden = false; albumOnlyFallbackIcon.isHidden = false
        backdropImageA.image = nil; backdropImageB.image = nil
        sideProgressFill.frame.size.width = 0; albumOnlyProgressFill.frame.size.width = 0
        sideCurrentTime.stringValue = "0:00"; albumOnlyCurrentTime.stringValue = "0:00"
        sideTotalTime.stringValue = "0:00"; albumOnlyTotalTime.stringValue = "0:00"
        applyExtractedPalette(.default())
        applyDisplayModeAndTheme()
        if !isFullscreenActive { updateAutoHideState(false) }
    }

    private func applyInterstitialTrackState(_ track: TrackInfo) {
        vibeWindow?.updateTrackFromMainWindow(track)
        let title = track.title.trimmingCharacters(in: .whitespaces).isEmpty ? "Spotify DJ" : track.title
        let artist = track.artist.trimmingCharacters(in: .whitespaces).isEmpty ? "Commentary" : track.artist
        sideTrackTitle.stringValue = title; sideTrackArtist.stringValue = artist
        albumOnlyTrackTitle.stringValue = title; albumOnlyTrackArtist.stringValue = artist
        sideProgressFill.frame.size.width = 0; albumOnlyProgressFill.frame.size.width = 0
        sideCurrentTime.stringValue = "0:00"; albumOnlyCurrentTime.stringValue = "0:00"
        let totStr = Self.formatTime(track.duration)
        sideTotalTime.stringValue = totStr; albumOnlyTotalTime.stringValue = totStr
        applyAlbumArtThumbnail(track.thumbnail)
        applyDisplayModeAndTheme()
        if !isFullscreenActive {
            updateAutoHideState(mediaService.isPlaying)
            ensureRenderingStarted()
        }
    }

    private func updateTrackMetadataDisplay(_ track: TrackInfo) {
        sideTrackTitle.stringValue = track.title; sideTrackArtist.stringValue = track.artist
        albumOnlyTrackTitle.stringValue = track.title; albumOnlyTrackArtist.stringValue = track.artist
        sideProgressFill.frame.size.width = 0; albumOnlyProgressFill.frame.size.width = 0
        sideCurrentTime.stringValue = "0:00"; albumOnlyCurrentTime.stringValue = "0:00"
        let totStr = Self.formatTime(track.duration)
        sideTotalTime.stringValue = totStr; albumOnlyTotalTime.stringValue = totStr
        lastDisplayedCurSec = -1
        lastDisplayedTotalSec = Int(track.duration)
    }

    private func applyAlbumArtThumbnail(_ thumbnail: NSImage?) {
        if let thumb = thumbnail {
            sideAlbumArtImage.image = thumb
            albumOnlyImage.image = thumb
            sideFallbackIcon.isHidden = true
            albumOnlyFallbackIcon.isHidden = true
            applyExtractedPalette(ColorExtractor.extractPalette(from: thumb))
        } else {
            sideAlbumArtImage.image = nil
            albumOnlyImage.image = nil
            sideFallbackIcon.isHidden = false
            albumOnlyFallbackIcon.isHidden = false
            applyExtractedPalette(.default())
        }
    }

    private func applyExtractedPalette(_ palette: VibePalette) {
        currentPalette = palette
        updateAccentColors(palette.primary)
        applyThemedLyricColors(palette)
        if isFullscreenActive {
            vibeWindow?.applyPaletteImmediate(palette)
        }
    }

    private func updateAccentColors(_ accent: NSColor) {
        currentAccentColor = accent
        let srgb = accent.usingColorSpace(.sRGB) ?? accent
        let r2 = min(1.0, srgb.redComponent + 45.0 / 255.0)
        let g2 = min(1.0, srgb.greenComponent + 35.0 / 255.0)
        let b2 = min(1.0, srgb.blueComponent + 55.0 / 255.0)
        let endCol = NSColor(srgbRed: r2, green: g2, blue: b2, alpha: 1.0)

        sideProgressFill.colors = [accent.cgColor, endCol.cgColor]
        albumOnlyProgressFill.colors = [accent.cgColor, endCol.cgColor]
        sideAlbumBorder.layer?.shadowColor = accent.cgColor
        albumOnlyBorder.layer?.shadowColor = accent.cgColor

        if settings.backgroundStyle == "Glass" && !isInIdleClockMode && !settings.isMoonlightBloom {
            cardBorder.layer?.borderColor = accent.withAlphaComponent(0.35).cgColor
        }

        FluidLyricWaveHelper.updateAccentColor(visuals: lyricsOnlyVisuals, slot: lyricsOnlyInterludeSlot, accent: accent, isGamingMode: settings.gamingMode)
        FluidLyricWaveHelper.updateAccentColor(visuals: sideLyricsVisuals, slot: sideLyricsInterludeSlot, accent: accent, isGamingMode: settings.gamingMode)
    }

    private func applyThemedLyricColors(_ palette: VibePalette) {
        currentThemedColors = settings.themeColoredLyrics
            ? ColorExtractor.computeThemedLyricColors(palette: palette, enabled: true)
            : .defaultWhite()
        FluidLyricWaveHelper.applyLyricColors(visuals: lyricsOnlyVisuals, colors: currentThemedColors, isGamingMode: settings.gamingMode)
        FluidLyricWaveHelper.applyLyricColors(visuals: sideLyricsVisuals, colors: currentThemedColors, isGamingMode: settings.gamingMode)

        let tint = settings.themeColoredLyrics ? MoonlightTint.fromPalette(palette) : nil
        lyricsOnlyMoonlight?.setTint(tint)
        sideMoonlight?.setTint(tint)

        let edgeColor = tint?.outerGlowColor ?? .white
        moonlightEdgeLayer.colors = [
            NSColor.clear.cgColor,
            edgeColor.withAlphaComponent(0.045).cgColor,
            edgeColor.withAlphaComponent(0.15).cgColor
        ]
        renderActiveFisheyeIfNeeded(force: false)
    }

    private func crossfadeBackdrop(_ newBackdrop: NSImage) {
        if activeBackdropIsA {
            backdropImageB.image = newBackdrop
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                backdropImageB.animator().alphaValue = 0.32
                backdropImageA.animator().alphaValue = 0.0
            }
            activeBackdropIsA = false
        } else {
            backdropImageA.image = newBackdrop
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                backdropImageA.animator().alphaValue = 0.32
                backdropImageB.animator().alphaValue = 0.0
            }
            activeBackdropIsA = true
        }
    }

    // MARK: - Rebuild Lyrics & Static Layout

    private func rebuildLyricsViews(isLateUpgrade: Bool = false) {
        lyricsOnlyMoonlight?.maxFontSize = settings.fontSize * 1.7
        sideMoonlight?.maxFontSize = settings.fontSize * 1.5
        lyricsOnlyMoonlight?.wordLeadMs = settings.moonlightWordLeadMs
        sideMoonlight?.wordLeadMs = settings.moonlightWordLeadMs
        lyricsOnlyMoonlight?.updateLyrics(currentLyrics, preserveActivePhrase: isLateUpgrade)
        sideMoonlight?.updateLyrics(currentLyrics, preserveActivePhrase: isLateUpgrade)

        lyricsOnlyViewport.canvasView.subviews.forEach { $0.removeFromSuperview() }
        sideLyricsViewport.canvasView.subviews.forEach { $0.removeFromSuperview() }
        lyricsOnlyVisuals.removeAll()
        sideLyricsVisuals.removeAll()
        currentActiveIndex = -1

        guard currentLyrics.hasSyncedLyrics else { return }

        let isLeftAlign = settings.lyricAlignment == "Left"
        let widthOnly = max(200.0, Double(lyricsOnlyViewport.bounds.width) - 6.0)
        let widthSide = max(200.0, Double(sideLyricsViewport.bounds.width) - 6.0)
        let scale = panel.backingScaleFactor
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
            let endMs = calcLineEnd * 1000.0

            let v1 = FluidLyricWaveHelper.buildLineVisual(
                line: line,
                centered: !isLeftAlign,
                viewportWidth: widthOnly,
                fontSize: settings.fontSize,
                showSubLines: settings.showSubLines,
                colors: currentThemedColors,
                isGamingMode: settings.gamingMode,
                backingScale: scale
            )
            v1.hasPrecedingInterlude = hasInterlude
            v1.interludeStart = prevEnd
            v1.interludeEnd = line.timestamp
            v1.lineEndMs = endMs
            lyricsOnlyVisuals.append(v1)
            lyricsOnlyViewport.canvasView.addSubview(v1.container)

            let v2 = FluidLyricWaveHelper.buildLineVisual(
                line: line,
                centered: false,
                viewportWidth: widthSide,
                fontSize: settings.fontSize,
                showSubLines: settings.showSubLines,
                colors: currentThemedColors,
                isGamingMode: settings.gamingMode,
                backingScale: scale
            )
            v2.hasPrecedingInterlude = hasInterlude
            v2.interludeStart = prevEnd
            v2.interludeEnd = line.timestamp
            v2.lineEndMs = endMs
            sideLyricsVisuals.append(v2)
            sideLyricsViewport.canvasView.addSubview(v2.container)
        }

        let slot1 = FluidLyricWaveHelper.buildInterludeSlot(centered: true, viewportWidth: widthOnly, accentColor: currentAccentColor, isGamingMode: settings.gamingMode)
        lyricsOnlyInterludeSlot = slot1
        lyricsOnlyViewport.canvasView.addSubview(slot1.container)

        let slot2 = FluidLyricWaveHelper.buildInterludeSlot(centered: false, viewportWidth: widthSide, accentColor: currentAccentColor, isGamingMode: settings.gamingMode)
        sideLyricsInterludeSlot = slot2
        sideLyricsViewport.canvasView.addSubview(slot2.container)

        computeStaticLineLayouts()
    }

    private func computeStaticLineLayouts() {
        FluidLyricWaveHelper.computeStaticLayout(visuals: lyricsOnlyVisuals, interludeSlot: lyricsOnlyInterludeSlot)
        FluidLyricWaveHelper.computeStaticLayout(visuals: sideLyricsVisuals, interludeSlot: sideLyricsInterludeSlot)
    }

    // MARK: - 60 / 30 FPS & Idle Throttled Render Loop

    static func targetRenderCadence(
        hasSyncedLyrics: Bool,
        displayMode: String,
        isPlaying: Bool,
        isInIdleClockMode: Bool,
        anyClockRolling: Bool,
        fpsCap: Int,
        gamingMode: Bool
    ) -> WidgetRenderCadence {
        let fullFps = AppSettings.effectiveWidgetFps(fpsCap: fpsCap, gamingMode: gamingMode)
        if isInIdleClockMode {
            return anyClockRolling ? .active(fps: fullFps) : .stopped
        }
        if !hasSyncedLyrics || displayMode == "AlbumOnly" {
            return isPlaying ? .progressOnly(hz: 4.0) : .stopped
        }
        return .active(fps: fullFps)
    }

    static func delayUntilNextMinuteBoundary(from now: Date = Date(), calendar: Calendar = .current) -> TimeInterval {
        let comps = calendar.dateComponents([.second, .nanosecond], from: now)
        let sec = Double(comps.second ?? 0) + Double(comps.nanosecond ?? 0) / 1_000_000_000.0
        return max(0.05, (60.0 - sec) + 0.03)
    }

    private func desiredTimerInterval(forceActiveClock: Bool = false) -> TimeInterval? {
        if isInIdleClockMode {
            if forceActiveClock || anyClockSlotRolling() {
                let fullFps = AppSettings.effectiveWidgetFps(fpsCap: settings.fpsCap, gamingMode: settings.gamingMode)
                return 1.0 / Double(fullFps)
            }
            return nil
        }
        let cadence = Self.targetRenderCadence(
            hasSyncedLyrics: currentLyrics.hasSyncedLyrics,
            displayMode: settings.displayMode,
            isPlaying: mediaService.isPlaying,
            isInIdleClockMode: false,
            anyClockRolling: false,
            fpsCap: settings.fpsCap,
            gamingMode: settings.gamingMode
        )
        // Run one immediate refresh tick when paused so UI/progress snaps before stopping.
        return cadence.timerInterval ?? (1.0 / Double(AppSettings.effectiveWidgetFps(fpsCap: settings.fpsCap, gamingMode: settings.gamingMode)))
    }

    private func ensureRenderingStarted(forceActiveClock: Bool = false) {
        guard !isClosing, !isFullscreenActive, !isManuallyHidden else { return }
        if isAutoHidden && !showsIdleClockWhenHidden { return }

        if isInIdleClockMode && !forceActiveClock && !anyClockSlotRolling() {
            restClockUntilNextMinute()
            return
        }

        if !isInIdleClockMode || forceActiveClock || anyClockSlotRolling() {
            cancelClockWakeTimer()
        }

        let interval = desiredTimerInterval(forceActiveClock: forceActiveClock)
            ?? (1.0 / Double(AppSettings.effectiveWidgetFps(fpsCap: settings.fpsCap, gamingMode: settings.gamingMode)))

        if renderTimer != nil && abs(currentTimerInterval - interval) < 0.001 {
            return
        }

        renderTimer?.invalidate()
        renderTimer = nil
        currentTimerInterval = interval
        lastFrameTimestamp = ProcessInfo.processInfo.systemUptime

        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.onRenderTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        renderTimer = timer
    }

    private func stopRenderingLoop(cancelClockWake: Bool = true) {
        renderTimer?.invalidate()
        renderTimer = nil
        currentTimerInterval = 0
        if cancelClockWake {
            cancelClockWakeTimer()
        }
    }

    private func cancelClockWakeTimer() {
        clockWakeTimer?.invalidate()
        clockWakeTimer = nil
    }

    private func restClockUntilNextMinute() {
        stopRenderingLoop(cancelClockWake: false)
        guard !isClosing, isInIdleClockMode, !isFullscreenActive, !isManuallyHidden else { return }

        cancelClockWakeTimer()
        let delay = Self.delayUntilNextMinuteBoundary()
        let wake = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.clockWakeTimer = nil
            guard !self.isClosing, self.isInIdleClockMode, !self.isFullscreenActive, !self.isManuallyHidden else { return }
            self.updateClockTime(dt: 1.0 / 60.0)
            if self.anyClockSlotRolling() {
                self.ensureRenderingStarted(forceActiveClock: true)
            } else {
                self.restClockUntilNextMinute()
            }
        }
        RunLoop.main.add(wake, forMode: .common)
        clockWakeTimer = wake
    }

    private func onRenderTick() {
        if isFullscreenActive {
            stopRenderingLoop()
            return
        }
        guard !isClosing, panel.isVisible, !isManuallyHidden else {
            stopRenderingLoop()
            return
        }
        if isAutoHidden && !showsIdleClockWhenHidden {
            stopRenderingLoop()
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        var dt = now - lastFrameTimestamp
        lastFrameTimestamp = now
        let targetFps = Double(AppSettings.effectiveWidgetFps(fpsCap: settings.fpsCap, gamingMode: settings.gamingMode))
        if dt <= 0 || dt > 1.0 { dt = 1.0 / targetFps }

        if isAutoHidden && showsIdleClockWhenHidden {
            updateClockTime(dt: dt)
            return
        }

        if let wanted = desiredTimerInterval(), abs(wanted - currentTimerInterval) > 0.001 {
            ensureRenderingStarted()
        }

        if !settings.gamingMode && settings.audioReactiveGlow {
            let bp = currentBassEnergy
            sideAlbumBorder.layer?.shadowRadius = CGFloat(20.0 + bp * 16.0)
            sideAlbumBorder.layer?.shadowOpacity = Float(0.55 + bp * 0.35)
            albumOnlyBorder.layer?.shadowRadius = CGFloat(20.0 + bp * 16.0)
            albumOnlyBorder.layer?.shadowOpacity = Float(0.55 + bp * 0.35)
        }

        let currentPos = mediaService.currentPosition
        let duration = mediaService.currentTrack.duration
        let totalOffsetSec = Double(settings.syncOffsetMs + currentLyrics.userOffsetMs) / 1000.0
        let effectivePos = max(0.0, currentPos + totalOffsetSec)

        if lastRenderEffectivePos > 0 && abs(effectivePos - lastRenderEffectivePos) > 0.25 {
            currentActiveIndex = -999
            FluidLyricWaveHelper.resetVisualsOnSeek(visuals: lyricsOnlyVisuals, effectivePos: effectivePos)
            FluidLyricWaveHelper.resetVisualsOnSeek(visuals: sideLyricsVisuals, effectivePos: effectivePos)
        }
        lastRenderEffectivePos = effectivePos

        let ratio = duration > 0 ? max(0.0, min(1.0, currentPos / duration)) : 0.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        sideProgressFill.frame = CGRect(x: 0, y: 0, width: Double(computedSideInfoW) * ratio, height: 3)
        albumOnlyProgressFill.frame = CGRect(x: 0, y: 0, width: Double(computedAlbumOnlyInfoW) * ratio, height: 3.5)

        let curSecInt = Int(currentPos)
        if curSecInt != lastDisplayedCurSec {
            lastDisplayedCurSec = curSecInt
            let s = Self.formatTime(currentPos)
            sideCurrentTime.stringValue = s
            albumOnlyCurrentTime.stringValue = s
        }
        let totSecInt = Int(duration)
        if totSecInt != lastDisplayedTotalSec {
            lastDisplayedTotalSec = totSecInt
            let s = Self.formatTime(duration)
            sideTotalTime.stringValue = s
            albumOnlyTotalTime.stringValue = s
        }

        guard currentLyrics.hasSyncedLyrics, settings.displayMode != "AlbumOnly" else {
            CATransaction.commit()
            if !mediaService.isPlaying { stopRenderingLoop() }
            return
        }

        if settings.isMoonlightBloom {
            CATransaction.commit()
            var settled = true
            let clock = mediaService.clockSnapshot()
            let totalOffsetMs = settings.syncOffsetMs + currentLyrics.userOffsetMs
            lyricsOnlyMoonlight?.wordLeadMs = settings.moonlightWordLeadMs
            sideMoonlight?.wordLeadMs = settings.moonlightWordLeadMs
            lyricsOnlyMoonlight?.syncDebugOffsetMs = totalOffsetMs
            sideMoonlight?.syncDebugOffsetMs = totalOffsetMs
            lyricsOnlyMoonlight?.syncDebugDriftMs = clock.driftMs
            sideMoonlight?.syncDebugDriftMs = clock.driftMs
            lyricsOnlyMoonlight?.liteEffects = settings.gamingMode
            sideMoonlight?.liteEffects = settings.gamingMode
            if !lyricsOnlyView.isHidden {
                settled = lyricsOnlyMoonlight?.updateFrame(
                    dt: dt,
                    positionSec: effectivePos,
                    isPlaying: mediaService.isPlaying,
                    beatImpulse: audioBeatService.beatImpulse,
                    snareImpulse: audioBeatService.snareImpulse
                ) ?? true
            } else if !sideBySideView.isHidden {
                settled = sideMoonlight?.updateFrame(
                    dt: dt,
                    positionSec: effectivePos,
                    isPlaying: mediaService.isPlaying,
                    beatImpulse: audioBeatService.beatImpulse,
                    snareImpulse: audioBeatService.snareImpulse
                ) ?? true
            }
            renderActiveFisheyeIfNeeded()
            if !mediaService.isPlaying && settled {
                stopRenderingLoop()
            }
            return
        }

        let activeIndex = FluidLyricWaveHelper.findCurrentLyricLineIndex(lines: currentLyrics.lines, current: effectivePos)
        if activeIndex != currentActiveIndex {
            currentActiveIndex = activeIndex
            FluidLyricWaveHelper.triggerStaggeredWaveOffsets(visuals: lyricsOnlyVisuals, activeIndex: activeIndex, currentTimeSec: now)
            FluidLyricWaveHelper.triggerStaggeredWaveOffsets(visuals: sideLyricsVisuals, activeIndex: activeIndex, currentTimeSec: now)
        }

        var settled = true
        if !lyricsOnlyView.isHidden && !lyricsOnlyVisuals.isEmpty {
            if !simulateFluidWave(visuals: lyricsOnlyVisuals, activeIndex: activeIndex, effectivePos: effectivePos, viewportHeight: Double(lyricsOnlyViewport.bounds.height), dt: dt, currentTimeSec: now, interludeSlot: lyricsOnlyInterludeSlot) {
                settled = false
            }
        }
        if !sideBySideView.isHidden && !sideLyricsVisuals.isEmpty {
            if !simulateFluidWave(visuals: sideLyricsVisuals, activeIndex: activeIndex, effectivePos: effectivePos, viewportHeight: Double(sideLyricsViewport.bounds.height), dt: dt, currentTimeSec: now, interludeSlot: sideLyricsInterludeSlot) {
                settled = false
            }
        }

        CATransaction.commit()

        if !mediaService.isPlaying && settled {
            stopRenderingLoop()
        }
    }

    private func simulateFluidWave(
        visuals: [LyricLineVisualItem],
        activeIndex: Int,
        effectivePos: TimeInterval,
        viewportHeight: Double,
        dt: Double,
        currentTimeSec: Double,
        interludeSlot: InterludeSlotItem?
    ) -> Bool {
        guard !visuals.isEmpty, viewportHeight > 10 else { return true }

        let maxDist = determineMaxLineDistance(viewportHeight: viewportHeight)
        let isCompact = maxDist <= 1
        let anchorRatio = isCompact ? 0.50 : 0.42
        let targetCenterY = viewportHeight * anchorRatio

        let refIndex = max(0, min(visuals.count - 1, activeIndex >= 0 ? activeIndex : 0))
        let targetTopA = targetCenterY - (visuals[refIndex].measuredHeight * 0.5)

        let minVisible = max(0, activeIndex - 4)
        let maxVisible = min(visuals.count - 1, activeIndex + 4)

        var allSettled = true
        let numSubSteps = max(1, min(8, Int(round(dt / 0.016))))
        let subDt = dt / Double(numSubSteps)

        for (i, line) in visuals.enumerated() {
            if i < minVisible || i > maxVisible {
                if !line.container.isHidden {
                    line.container.isHidden = true
                    line.currentOpacity = 0
                }
                line.isSettled = true
                continue
            }

            let dist = abs(i - activeIndex)
            line.targetY = targetTopA + (line.staticTop - visuals[refIndex].staticTop)

            var targetOpacity = 0.0
            var targetScale = 0.85
            if i == activeIndex {
                targetOpacity = 1.0; targetScale = 1.045
            } else if dist <= maxDist {
                if dist == 1 { targetOpacity = isCompact ? 0.32 : 0.36; targetScale = 0.92 }
                else if dist == 2 { targetOpacity = 0.16; targetScale = 0.86 }
                else { targetOpacity = 0.08; targetScale = 0.82 }
            }

            if currentTimeSec >= line.startTimeOffset {
                let settledY: Bool
                if dt > 0.25 {
                    line.currentY = line.targetY; line.velocityY = 0
                    line.currentOpacity = targetOpacity; line.currentScale = targetScale
                    settledY = true
                } else {
                    var curY = line.currentY, vY = line.velocityY
                    var sY = false
                    for _ in 0..<numSubSteps {
                        sY = SpringDamper.lineFluid.step(position: &curY, velocity: &vY, target: line.targetY, dt: subDt, threshold: 0.05)
                    }
                    line.currentY = curY; line.velocityY = vY
                    line.currentOpacity += (targetOpacity - line.currentOpacity) * min(1.0, 14.0 * dt)
                    line.currentScale += (targetScale - line.currentScale) * min(1.0, 14.0 * dt)
                    settledY = sY
                }

                let settledOpacity = abs(targetOpacity - line.currentOpacity) < 0.01
                let settledScale = abs(targetScale - line.currentScale) < 0.01
                let wasSettled = line.isSettled
                line.isSettled = settledY && settledOpacity && settledScale

                let vpW = Double(line.container.bounds.width)
                if !(wasSettled && line.isSettled && i != activeIndex) {
                    FluidLyricWaveHelper.applyLineTransform(
                        line: line,
                        viewportWidth: vpW,
                        currentY: line.currentY,
                        currentScale: line.currentScale,
                        opacity: line.currentOpacity
                    )
                }
            } else {
                line.isSettled = false
            }

            if !line.isSettled { allSettled = false }

            if i == activeIndex && !line.words.isEmpty {
                if !FluidLyricWaveHelper.updateWordWave(line: line, effectivePos: effectivePos, dt: dt, isGamingMode: settings.gamingMode) {
                    allSettled = false
                }
            } else if !line.words.isEmpty {
                FluidLyricWaveHelper.updateInactiveWords(line: line, isPast: i < activeIndex, dt: dt)
            }
        }

        if updateInterludeOrbs(activeIndex: activeIndex, effectivePos: effectivePos, visuals: visuals, targetTopA: targetTopA, dt: dt, currentTimeSec: currentTimeSec, slot: interludeSlot) {
            allSettled = false
        }

        return allSettled
    }

    private func updateInterludeOrbs(
        activeIndex: Int,
        effectivePos: TimeInterval,
        visuals: [LyricLineVisualItem],
        targetTopA: Double,
        dt: Double,
        currentTimeSec: Double,
        slot: InterludeSlotItem?
    ) -> Bool {
        guard let slot = slot else { return false }
        let lines = currentLyrics.lines
        var isBreak = false
        var breakStart: TimeInterval = 0
        var breakEnd: TimeInterval = 0

        if activeIndex < 0 && !lines.isEmpty {
            if lines[0].timestamp - effectivePos >= 2.0 {
                isBreak = true; breakStart = 0; breakEnd = lines[0].timestamp
            }
        } else if activeIndex >= 0 && activeIndex + 1 < lines.count {
            let curEnd = lines[activeIndex].endTime
            let nextStart = lines[activeIndex + 1].timestamp
            if nextStart - curEnd >= 4.0 && effectivePos >= curEnd && effectivePos <= nextStart {
                isBreak = true; breakStart = curEnd; breakEnd = nextStart
            }
        }

        if isBreak {
            let totalSec = breakEnd - breakStart
            let elapsedSec = effectivePos - breakStart
            let remainingSec = breakEnd - effectivePos
            let progress = totalSec > 0 ? max(0.0, min(1.0, elapsedSec / totalSec)) : 0.0

            if remainingSec <= 0.35 {
                let collapseP = max(0.0, min(1.0, remainingSec / 0.35))
                slot.currentScale += (collapseP - slot.currentScale) * min(1.0, 20.0 * dt)
                slot.currentOpacity += (collapseP - slot.currentOpacity) * min(1.0, 20.0 * dt)
            } else {
                let breathScale = 1.0 + (0.09 * sin(currentTimeSec * 2.4))
                slot.currentScale += (breathScale - slot.currentScale) * min(1.0, 10.0 * dt)
                slot.currentOpacity += (1.0 - slot.currentOpacity) * min(1.0, 12.0 * dt)
            }

            let targetOp: Double = slot.currentOpacity
            let targetSc: Double = slot.currentScale

            let p1 = max(0.0, min(1.0, progress / 0.33))
            let p2 = max(0.0, min(1.0, (progress - 0.33) / 0.33))
            let p3 = max(0.0, min(1.0, (progress - 0.66) / 0.34))
            let ps = [p1, p2, p3]
            let phases = [0.0, 0.5, 1.0]

            for idx in 0..<min(3, slot.dots.count) {
                let p = ps[idx]
                let ph = phases[idx]
                let base = slot.dotBasePositions[idx]
                slot.dots[idx].opacity = Float(0.35 + 0.65 * p)
                let dy = -3.5 * sin(p * .pi) + sin(currentTimeSec * 2.6 - ph)
                slot.dots[idx].position = CGPoint(x: base.x, y: base.y + CGFloat(dy))
                let sc = CGFloat(1.0 + 0.12 * sin(currentTimeSec * 2.6 - ph))
                slot.dots[idx].transform = CATransform3DMakeScale(sc, sc, 1.0)
            }

            let refIdx = max(0, min(visuals.count - 1, activeIndex >= 0 ? activeIndex : 0))
            let targetY = targetTopA + (slot.staticTop - visuals[refIdx].staticTop)
            if dt > 0.25 { slot.currentY = targetY }
            else { slot.currentY += (targetY - slot.currentY) * min(1.0, 14.0 * dt) }
            FluidLyricWaveHelper.applyInterludeTransform(
                slot: slot,
                currentY: slot.currentY,
                currentScale: targetSc,
                opacity: targetOp
            )
            slot.isActive = true
            return true
        } else {
            slot.container.isHidden = true
            slot.currentOpacity = 0
            slot.currentScale = 0
            slot.isActive = false
            return false
        }
    }

    private func determineMaxLineDistance(viewportHeight: Double) -> Int {
        switch settings.visibleLinesMode {
        case "2", "3": return 1
        case "5": return 2
        default:
            if viewportHeight < 300 { return 1 }
            if viewportHeight < 420 { return 2 }
            return 3
        }
    }

    // MARK: - Display Modes, Theme, Visibility, Idle Clock

    func setDisplayMode(_ mode: String) {
        settings.displayMode = mode
        statusBarService?.updateDisplayModeState(mode)
        applyDisplayModeAndTheme()
        ensureRenderingStarted()
        saveCurrentBounds()
    }

    func setBackgroundStyle(_ style: String) {
        settings.backgroundStyle = style
        statusBarService?.updateBackgroundStyleState(style)
        applyDisplayModeAndTheme()
        ensureRenderingStarted()
        saveCurrentBounds()
    }

    func setLyricAlignment(_ align: String) {
        settings.lyricAlignment = align
        applyDisplayModeAndTheme()
        rebuildLyricsViews()
        ensureRenderingStarted()
        saveCurrentBounds()
    }

    func setVisibleLinesMode(_ linesMode: String) {
        settings.visibleLinesMode = linesMode
        updateToolbarButtons()
        ensureRenderingStarted()
        saveCurrentBounds()
    }

    func setAnimationStyle(_ style: String) {
        let norm = AppSettings.normalizeAnimationStyle(style)
        let wasMoonlight = settings.isMoonlightBloom
        settings.restoreVibeLayout = false
        settings.animationStyle = norm
        statusBarService?.updateAnimationStyleState(norm)

        if settings.isMoonlightBloom {
            settings.fullscreenKineticPreset = "MoonlightBloom"
            vibeWindow?.enterMoonlightBloom()
        } else if wasMoonlight {
            vibeWindow?.leaveMoonlightBloom()
        }

        currentActiveIndex = -1
        lastRenderEffectivePos = 0
        rebuildLyricsViews()
        applyDisplayModeAndTheme()
        ensureRenderingStarted()
        saveCurrentBounds()
    }

    func setBrowserMediaBehavior(_ behavior: BrowserMediaBehavior) {
        settings.browserMediaBehavior = behavior
        mediaService.browserBehavior = behavior
        statusBarService?.updateBrowserMediaState(behavior)
        updateToolbarButtons()

        if !browserLyricsPending {
            resolveBrowserClock(mediaService.currentTrack)
        }
        if behavior != .youTubeLyricsWithClockFallback {
            clockForBrowser = false
        }

        mediaService.reevaluateSessions()
        if !isFullscreenActive {
            updateAutoHideState(mediaService.isPlaying)
        }
        saveCurrentBounds()
    }

    private func usesBrowserClockFallback(_ track: TrackInfo) -> Bool {
        track.isBrowserSource && settings.browserMediaBehavior == .youTubeLyricsWithClockFallback
    }

    private func beginBrowserLookup(_ track: TrackInfo) {
        let wasShowingLyrics = currentLyrics.hasSyncedLyrics || (browserLyricsPending && !clockForBrowser)
        let usesFallback = usesBrowserClockFallback(track)
        browserLyricsPending = usesFallback
        clockForBrowser = usesFallback && !wasShowingLyrics
    }

    private func resolveBrowserClock(_ track: TrackInfo) {
        browserLyricsPending = false
        clockForBrowser = usesBrowserClockFallback(track) && !currentLyrics.hasSyncedLyrics
    }

    func setPreferredVibeMonitor(_ deviceName: String) {
        settings.preferredVibeMonitor = deviceName
        SettingsService.save(settings)
        vibeWindow?.moveToMonitor(deviceName)
        refreshVibeMonitors()
    }

    func refreshVibeMonitors() {
        let monitors = MonitorService.getMonitors()
        let selected = MonitorService.resolve(monitors, preferredDevice: settings.preferredVibeMonitor)?.deviceName
        statusBarService?.updateVibeMonitors(monitors, selectedDevice: selected)

        vibeMonitorButtons.forEach { $0.button.removeFromSuperview() }
        vibeMonitorButtons.removeAll()
        vibeMonitorRow.subviews.forEach { $0.removeFromSuperview() }

        let prevMulti = hasMultiMonitorRow
        hasMultiMonitorRow = monitors.count > 1
        vibeMonitorRow.isHidden = !hasMultiMonitorRow

        if hasMultiMonitorRow {
            let lbl = makeMicroLabel("Vibe Display / Monitor:")
            lbl.frame = CGRect(x: 0, y: 4, width: 122, height: 14)
            vibeMonitorRow.addSubview(lbl)

            let activeBg = NSColor.white.withAlphaComponent(0.24).cgColor
            let defaultBg = NSColor.white.withAlphaComponent(0.10).cgColor
            let activeBd = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0).cgColor
            let defaultBd = NSColor.white.withAlphaComponent(0.15).cgColor

            var curX: CGFloat = 126
            for monitor in monitors {
                let isSel = monitor.deviceName == selected
                let btn = NSButton()
                btn.isBordered = false
                btn.wantsLayer = true
                btn.layer?.cornerRadius = 6
                btn.layer?.borderWidth = 1
                btn.layer?.backgroundColor = isSel ? activeBg : defaultBg
                btn.layer?.borderColor = isSel ? activeBd : defaultBd
                btn.attributedTitle = NSAttributedString(
                    string: monitor.label,
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                        .foregroundColor: NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)
                    ]
                )
                let w = max(68.0, CGFloat(monitor.label.count) * 6.4 + 18.0)
                btn.frame = CGRect(x: curX, y: 1, width: w, height: 20)
                btn.identifier = NSUserInterfaceItemIdentifier(monitor.deviceName)
                btn.target = self
                btn.action = #selector(onVibeMonitorPillClicked(_:))
                vibeMonitorRow.addSubview(btn)
                vibeMonitorButtons.append((monitor.deviceName, btn))
                curX += w + 4
            }
        }

        if prevMulti != hasMultiMonitorRow {
            relayoutAll()
        }
    }

    func setAlbumArtSize(_ size: Double) {
        let clamped = AppSettings.clampAlbumArtSize(round(size))
        guard abs(clamped - settings.widgetAlbumArtSize) >= 0.5 else { return }
        settings.widgetAlbumArtSize = clamped
        sliderAlbumArt.doubleValue = clamped
        applyAlbumArtSize()
        saveCurrentBounds()
    }

    private func applyAlbumArtSize() {
        guard albumArtReady else { return }

        let cardW = Double(cardBorder.bounds.width)
        let cardH = Double(cardBorder.bounds.height)
        let wanted = settings.widgetAlbumArtSize

        // Side-by-side column
        let sideRes = fitToCard(wanted: wanted, cardW: cardW, cardH: cardH, textHeight: 35.0, timeHeight: 15.0)
        let side = CGFloat(sideRes.size)
        let sideInfo = max(side, 96.0)
        computedSideArtSize = side
        computedSideInfoW = sideInfo

        sizeCover(
            frame: sideAlbumBorder,
            hoverZone: sideAlbumHoverZone,
            artView: sideAlbumArtImage,
            fallbackIcon: sideFallbackIcon,
            controls: sideMediaControlsOverlay,
            size: side,
            infoWidth: sideInfo,
            maxRadius: 14.0,
            iconRatio: 0.24
        )
        let leftBlockH = side + 8 + 17 + 2 + 14 + 8 + 3 + (sideRes.showTime ? 15 : 0)
        let leftY = max(0, (sideBySideView.bounds.height - leftBlockH) * 0.5)
        let sideArtX = max(0, (sideInfo - side) * 0.5)
        sideAlbumHoverZone.frame = CGRect(x: sideArtX, y: leftY, width: side, height: side)
        sideTrackTitle.frame = CGRect(x: 0, y: leftY + side + 8, width: sideInfo, height: 17)
        sideTrackArtist.frame = CGRect(x: 0, y: leftY + side + 26, width: sideInfo, height: 14)
        sideProgressTrack.frame = CGRect(x: 0, y: leftY + side + 44, width: sideInfo, height: 3)
        sideCurrentTime.isHidden = !sideRes.showTime
        sideTotalTime.isHidden = !sideRes.showTime
        sideCurrentTime.frame = CGRect(x: 0, y: leftY + side + 50, width: min(50, sideInfo * 0.48), height: 12)
        sideTotalTime.frame = CGRect(x: sideInfo - min(50, sideInfo * 0.48), y: leftY + side + 50, width: min(50, sideInfo * 0.48), height: 12)
        sideLyricsViewport.frame = CGRect(x: sideInfo + 18, y: 0, width: max(120, sideBySideView.bounds.width - sideInfo - 18), height: sideBySideView.bounds.height)
        sideLyricsViewport.fadeMargin = sideLyricsViewport.bounds.height < 200 ? 0.08 : 0.12
        sideMoonlightStage.frame = sideLyricsViewport.bounds
        applyLensStageLayout(
            stage: sideMoonlightStage,
            holder: sideMoonlightSourceHolder,
            canvas: sideMoonlightCanvas,
            lens: usesWidgetLens && !isInIdleClockMode
        )

        // Album-only mode (10% larger)
        let onlyRes = fitToCard(wanted: round(wanted * 1.1), cardW: cardW, cardH: cardH, textHeight: 46.0, timeHeight: 15.0)
        let only = CGFloat(onlyRes.size)
        let onlyInfo = max(only, 96.0)
        computedAlbumOnlyArtSize = only
        computedAlbumOnlyInfoW = onlyInfo

        sizeCover(
            frame: albumOnlyBorder,
            hoverZone: albumOnlyHoverZone,
            artView: albumOnlyImage,
            fallbackIcon: albumOnlyFallbackIcon,
            controls: albumOnlyMediaControlsOverlay,
            size: only,
            infoWidth: onlyInfo,
            maxRadius: 16.0,
            iconRatio: 0.27
        )
        let aoH = only + 10 + 4 + (onlyRes.showTime ? 15 : 0) + 42
        let aoTop = max(6, (albumOnlyView.bounds.height - aoH) * 0.5)
        let aoArtX = (albumOnlyView.bounds.width - only) * 0.5
        let aoInfoX = (albumOnlyView.bounds.width - onlyInfo) * 0.5
        albumOnlyHoverZone.frame = CGRect(x: aoArtX, y: aoTop, width: only, height: only)
        albumOnlyProgressTrack.frame = CGRect(x: aoInfoX, y: aoTop + only + 10, width: onlyInfo, height: 3.5)
        albumOnlyCurrentTime.isHidden = !onlyRes.showTime
        albumOnlyTotalTime.isHidden = !onlyRes.showTime
        albumOnlyCurrentTime.frame = CGRect(x: aoInfoX, y: aoTop + only + 16, width: min(50, onlyInfo * 0.48), height: 12)
        albumOnlyTotalTime.frame = CGRect(x: aoInfoX + onlyInfo - min(50, onlyInfo * 0.48), y: aoTop + only + 16, width: min(50, onlyInfo * 0.48), height: 12)
        let metaW: CGFloat = min(280, albumOnlyView.bounds.width - 24)
        let metaTop = aoTop + only + (onlyRes.showTime ? 32 : 18)
        albumOnlyTrackTitle.frame = CGRect(x: (albumOnlyView.bounds.width - metaW) * 0.5, y: metaTop, width: metaW, height: 20)
        albumOnlyTrackArtist.frame = CGRect(x: (albumOnlyView.bounds.width - metaW) * 0.5, y: metaTop + 22, width: metaW, height: 16)

        // Update slider readout and presets
        lblAlbumArt.stringValue = Double(side) < wanted - 0.5
            ? "\(Int(wanted))px (fits \(Int(side)))"
            : "\(Int(wanted))px"

        let activeBg = NSColor.white.withAlphaComponent(0.24).cgColor
        let defaultBg = NSColor.white.withAlphaComponent(0.10).cgColor
        let activeBd = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0).cgColor
        let defaultBd = NSColor.white.withAlphaComponent(0.15).cgColor
        for (btn, presetSize) in [(btnArtCompact, 44.0), (btnArtSmall, 54.0), (btnArtMedium, 64.0), (btnArtLarge, 80.0), (btnArtDefault, AppSettings.defaultAlbumArtSize)] {
            let active = abs(presetSize - wanted) < 0.5
            btn.layer?.backgroundColor = active ? activeBg : defaultBg
            btn.layer?.borderColor = active ? activeBd : defaultBd
        }
    }

    private func fitToCard(wanted: Double, cardW: Double, cardH: Double, textHeight: Double, timeHeight: Double) -> (size: Double, showTime: Bool) {
        guard cardW >= 10, cardH >= 10 else { return (wanted, true) }
        let margins = 30.0
        var room = cardH - margins - textHeight
        let showTime = (room - timeHeight) >= AppSettings.minAlbumArtSize
        if showTime { room -= timeHeight }
        let fit = min(wanted, min(room, cardW * 0.42))
        return (round(max(AppSettings.minAlbumArtSize * 0.6, fit)), showTime)
    }

    private func sizeCover(
        frame: FlippedView,
        hoverZone: HoverTrackingView,
        artView: NSView,
        fallbackIcon: NSImageView,
        controls: FlippedView,
        size: CGFloat,
        infoWidth: CGFloat,
        maxRadius: CGFloat,
        iconRatio: CGFloat
    ) {
        let radius = max(6.0, min(maxRadius, size * 0.14))
        frame.frame = CGRect(x: 0, y: 0, width: size, height: size)
        frame.layer?.cornerRadius = radius
        artView.frame = CGRect(x: 0, y: 0, width: size, height: size)
        artView.layer?.cornerRadius = radius

        let iconDim = size * iconRatio
        fallbackIcon.frame = CGRect(x: (size - iconDim) * 0.5, y: (size - iconDim) * 0.5, width: iconDim, height: iconDim)

        let scale = min(1.0, max(size, infoWidth) / 122.0)
        controls.frame = CGRect(x: 0, y: 0, width: 116, height: 40)
        if let cl = controls.layer {
            var t = CATransform3DIdentity
            t = CATransform3DTranslate(t, size * 0.5, size * 0.5, 0)
            if scale < 1.0 {
                t = CATransform3DScale(t, scale, scale, 1.0)
            }
            t = CATransform3DTranslate(t, -58.0, -20.0, 0)
            cl.anchorPoint = .zero
            cl.position = .zero
            cl.transform = t
        }
        _ = hoverZone
    }

    func setThemeColoredLyrics(_ enabled: Bool) {
        settings.themeColoredLyrics = enabled
        chkThemeLyrics.state = enabled ? .on : .off
        statusBarService?.updateThemeColoredLyricsState(enabled)
        SettingsService.save(settings)
        updatePresetHighlight()
        applyThemedLyricColors(currentPalette)
        ensureRenderingStarted()
        vibeWindow?.setThemeColoredLyrics(enabled)
    }

    func setAudioReactiveGlow(_ enabled: Bool) {
        settings.audioReactiveGlow = enabled
        statusBarService?.updateAudioReactiveGlowState(enabled)
        chkAudioReactive.state = enabled ? .on : .off
        SettingsService.save(settings)
        updatePresetHighlight()
        audioBeatService.updateState(isPlaying: mediaService.isPlaying, isGamingMode: settings.gamingMode, isAudioReactiveEnabled: enabled)
        ensureRenderingStarted()
    }

    func applyGamingMode(_ enabled: Bool) {
        settings.gamingMode = enabled
        statusBarService?.updateGamingModeState(enabled)
        chkGamingMode.state = enabled ? .on : .off
        updateFullscreenPill()
        audioBeatService.updateState(isPlaying: mediaService.isPlaying, isGamingMode: enabled, isAudioReactiveEnabled: settings.audioReactiveGlow)

        let auraOp: Float = enabled ? 0.0 : 0.55
        sideAlbumBorder.layer?.shadowOpacity = auraOp
        albumOnlyBorder.layer?.shadowOpacity = auraOp

        if enabled {
            for list in [lyricsOnlyVisuals, sideLyricsVisuals] {
                for line in list {
                    for w in line.words {
                        w.glowTextLayer.shadowOpacity = 0.0
                        w.currentGlowOpacity = 0.0
                    }
                }
            }
        }
        stopRenderingLoop()
        ensureRenderingStarted()
        applyWidgetFisheye()
        saveCurrentBounds()
    }

    func setFpsCap(_ fps: Int) {
        settings.fpsCap = fps <= 30 ? 30 : 60
        statusBarService?.updateFpsCapState(settings.fpsCap)
        chkEcoFps.state = settings.fpsCap <= 30 ? .on : .off
        stopRenderingLoop()
        ensureRenderingStarted()
        applyWidgetFisheye()
        saveCurrentBounds()
    }

    private var usesMoonlightCard: Bool {
        settings.isMoonlightBloom && settings.backgroundStyle == "Glass"
    }

    private func applyDisplayModeAndTheme() {
        let mode = settings.displayMode
        let bg = settings.backgroundStyle
        let hasLyrics = currentLyrics.hasSyncedLyrics
        let moonlight = settings.isMoonlightBloom
        let moonlightCard = usesMoonlightCard

        updateToolbarButtons()

        if isInIdleClockMode {
            applyIdleClockStyling()
            return
        }

        moonlightBackdrop.isHidden = !moonlightCard
        lyricsOnlyMoonlightStage.isHidden = !moonlight
        sideMoonlightStage.isHidden = !moonlight
        lyricsOnlyViewport.canvasView.isHidden = moonlight
        sideLyricsViewport.canvasView.isHidden = moonlight

        if moonlightCard {
            cardBorder.layer?.backgroundColor = NSColor.clear.cgColor
            glassBackgroundContainer.isHidden = true
            glassBorderGradient.isHidden = true
            cardBorder.layer?.borderWidth = 1.0
            cardBorder.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        } else if bg == "Glass" && !moonlight {
            cardBorder.layer?.backgroundColor = NSColor(srgbRed: 0x0A / 255.0, green: 0x0C / 255.0, blue: 0x12 / 255.0, alpha: 0xDD / 255.0).cgColor
            glassBackgroundContainer.isHidden = false
            updateGlassSpecularBorder()
            glassBorderGradient.isHidden = false
            cardBorder.layer?.borderWidth = 0
            cardBorder.layer?.borderColor = NSColor.clear.cgColor
        } else {
            cardBorder.layer?.backgroundColor = NSColor.clear.cgColor
            glassBackgroundContainer.isHidden = true
            glassBorderGradient.isHidden = true
            if isLocked {
                cardBorder.layer?.borderWidth = 0
                cardBorder.layer?.borderColor = NSColor.clear.cgColor
            } else {
                cardBorder.layer?.borderWidth = 1.5
                cardBorder.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
            }
        }

        if !hasLyrics || mode == "AlbumOnly" {
            lyricsOnlyView.isHidden = true
            sideBySideView.isHidden = true
            albumOnlyView.isHidden = false
            alignTogglePanel.isHidden = true
            trackSwitchBanner.isHidden = true
        } else if mode == "LyricsOnly" {
            lyricsOnlyView.isHidden = false
            sideBySideView.isHidden = true
            albumOnlyView.isHidden = true
            alignTogglePanel.isHidden = false
        } else {
            lyricsOnlyView.isHidden = true
            sideBySideView.isHidden = false
            albumOnlyView.isHidden = true
            alignTogglePanel.isHidden = true
            trackSwitchBanner.isHidden = true
        }
        applyWidgetFisheye()
    }

    private func updateToolbarButtons() {
        let activeBg = NSColor.white.withAlphaComponent(0.24).cgColor
        let defaultBg = NSColor.white.withAlphaComponent(0.10).cgColor
        let activeBd = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0).cgColor
        let defaultBd = NSColor.white.withAlphaComponent(0.15).cgColor

        func setPill(_ b: NSButton, active: Bool) {
            b.layer?.backgroundColor = active ? activeBg : defaultBg
            b.layer?.borderColor = active ? activeBd : defaultBd
        }

        setPill(btnModeLyricsOnly, active: settings.displayMode == "LyricsOnly")
        setPill(btnModeSideBySide, active: settings.displayMode == "AlbumAndLyrics")
        setPill(btnModeAlbumOnly, active: settings.displayMode == "AlbumOnly")
        setPill(btnBgTransparent, active: settings.backgroundStyle == "Transparent")
        setPill(btnBgGlass, active: settings.backgroundStyle == "Glass")
        setPill(btnLinesAuto, active: settings.visibleLinesMode == "Auto")
        setPill(btnLines2, active: settings.visibleLinesMode == "2")
        setPill(btnLines3, active: settings.visibleLinesMode == "3")
        setPill(btnLines5, active: settings.visibleLinesMode == "5")
        setPill(btnMotionFluid, active: !settings.isMoonlightBloom)
        setPill(btnMotionMoonlight, active: settings.isMoonlightBloom)
        btnFisheye.isHidden = !settings.isMoonlightBloom
        setPill(btnFisheye, active: settings.widgetFisheyeEnabled)
        statusBarService?.updateWidgetFisheyeState(settings.widgetFisheyeEnabled, isMoonlight: settings.isMoonlightBloom)
        setPill(btnBrowserClock, active: settings.browserMediaBehavior == .showClock)
        setPill(btnBrowserLyrics, active: settings.browserMediaBehavior == .youTubeLyricsWithClockFallback)
        setPill(btnBrowserPlayer, active: settings.browserMediaBehavior == .alwaysShowPlayer)
        setPill(btnAlignCenter, active: settings.lyricAlignment == "Center")
        setPill(btnAlignLeft, active: settings.lyricAlignment == "Left")
        chkThemeLyrics.state = settings.themeColoredLyrics ? .on : .off
        chkPacingPill.state = settings.showKineticPacingPill ? .on : .off
    }

    private func triggerTrackSwitchBanner(_ track: TrackInfo) {
        if isFullscreenActive { return }
        guard settings.showTrackSwitchBanner, settings.displayMode == "LyricsOnly", track.isValid else {
            trackSwitchBanner.isHidden = true
            relayoutAll()
            return
        }
        bannerAlbumArt.image = track.thumbnail
        showBannerToast(microLabel: "NOW PLAYING", title: track.title, artist: track.artist)
    }

    private func showBannerToast(microLabel: String, title: String, artist: String) {
        bannerHideWorkItem?.cancel()
        bannerMicroLabel.stringValue = microLabel
        bannerTrackTitle.stringValue = title
        bannerTrackArtist.stringValue = artist

        if settings.backgroundStyle == "Glass" {
            trackSwitchBanner.layer?.backgroundColor = NSColor(srgbRed: 0x11 / 255.0, green: 0x13 / 255.0, blue: 0x1D / 255.0, alpha: 0.90).cgColor
            trackSwitchBanner.layer?.borderWidth = 1
            trackSwitchBanner.layer?.borderColor = currentAccentColor.withAlphaComponent(0.35).cgColor
        } else {
            trackSwitchBanner.layer?.backgroundColor = NSColor.clear.cgColor
            trackSwitchBanner.layer?.borderWidth = 0
        }

        trackSwitchBanner.isHidden = false
        relayoutAll()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24
            trackSwitchBanner.animator().alphaValue = 1.0
        }

        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.26
                self.trackSwitchBanner.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                self?.trackSwitchBanner.isHidden = true
                self?.relayoutAll()
            })
        }
        bannerHideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: item)
    }

    private func updateAutoHideState(_ isPlaying: Bool) {
        forceIdleClock = clockForBrowser || (mediaService.isBrowserSuppressed && !isPlaying)
        isAutoHidden = forceIdleClock || (settings.autoHideWhenPaused && (!isPlaying || !mediaService.currentTrack.isValid))
        applyEffectiveVisibility()
    }

    private func applyEffectiveVisibility() {
        if isFullscreenActive || isManuallyHidden {
            panel.orderOut(nil)
            statusBarService?.updateVisibilityState(false)
            stopRenderingLoop()
            return
        }

        panel.orderFrontRegardless()
        statusBarService?.updateVisibilityState(true)

        let showClock = isAutoHidden && (forceIdleClock || (settings.autoHideWhenPaused && settings.showIdleClock))
        if isAutoHidden {
            if showClock {
                transitionToIdleClock()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.26
                    cardBorder.animator().alphaValue = CGFloat(settings.opacity)
                }
            } else {
                transitionFromIdleClock()
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.25
                    cardBorder.animator().alphaValue = 0.0
                }, completionHandler: { [weak self] in
                    if let self = self, self.isAutoHidden && !self.showsIdleClockWhenHidden {
                        self.stopRenderingLoop()
                    }
                })
            }
        } else {
            ensureRenderingStarted()
            transitionFromIdleClock()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.28
                cardBorder.animator().alphaValue = CGFloat(settings.opacity)
            }
        }
    }

    private func transitionToIdleClock() {
        if isFullscreenActive || isInIdleClockMode { return }
        isInIdleClockMode = true
        mediaContentRoot.isHidden = true
        idleClockRoot.isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.26
            idleClockRoot.animator().alphaValue = 1.0
        }
        applyIdleClockStyling()
        applyWidgetFisheye()
        updateClockTime(dt: 0.016, forceUpdate: true)
    }

    private func applyIdleClockStyling() {
        guard isInIdleClockMode else { return }
        moonlightBackdrop.isHidden = true
        if settings.backgroundStyle == "Glass" {
            cardBorder.layer?.backgroundColor = NSColor(srgbRed: 0x0A / 255.0, green: 0x0C / 255.0, blue: 0x12 / 255.0, alpha: 0xDD / 255.0).cgColor
            glassBackgroundContainer.isHidden = false
            updateGlassSpecularBorder()
            glassBorderGradient.isHidden = false
            cardBorder.layer?.borderWidth = 0
            cardBorder.layer?.borderColor = NSColor.clear.cgColor
        } else {
            cardBorder.layer?.backgroundColor = NSColor.clear.cgColor
            glassBackgroundContainer.isHidden = true
            glassBorderGradient.isHidden = true
            if isLocked {
                cardBorder.layer?.borderWidth = 0
                cardBorder.layer?.borderColor = NSColor.clear.cgColor
            } else {
                cardBorder.layer?.borderWidth = 1.5
                cardBorder.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
            }
        }
    }

    private func transitionFromIdleClock() {
        if isFullscreenActive || !isInIdleClockMode { return }
        isInIdleClockMode = false
        cancelClockWakeTimer()
        idleClockRoot.isHidden = true
        mediaContentRoot.isHidden = false
        mediaContentRoot.alphaValue = 1.0
        applyDisplayModeAndTheme()
        ensureRenderingStarted()
    }

    private func anyClockSlotRolling() -> Bool {
        clockSlots.contains { $0.isRolling }
    }

    private static let clockTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HHmm"
        return f
    }()

    private static let clockDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMMM d"
        return f
    }()

    private func updateClockTime(dt: Double, forceUpdate: Bool = false) {
        let now = Date()
        let comps = Calendar.current.dateComponents([.hour, .minute], from: now)
        let minuteKey = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let newMinute = minuteKey != shownClockMinute
        if !newMinute && !forceUpdate && !anyClockSlotRolling() {
            restClockUntilNextMinute()
            return
        }
        shownClockMinute = minuteKey

        let timeStr = Array(Self.clockTimeFormatter.string(from: now))
        if newMinute || forceUpdate {
            idleClockDateText.stringValue = Self.clockDateFormatter.string(from: now)
        }

        guard timeStr.count == 4, clockSlots.count == 4 else { return }
        for i in 0..<4 {
            let slot = clockSlots[i]
            let c = timeStr[i]
            if forceUpdate || slot.displayedChar == " " {
                slot.displayedChar = c
                slot.targetChar = c
                slot.currentLabel.stringValue = String(c)
                slot.currentLabel.frame.origin.y = 0
                slot.currentLabel.layer?.opacity = 1.0
                slot.nextLabel.frame.origin.y = 58
                slot.nextLabel.layer?.opacity = 0.0
                slot.isRolling = false
                slot.currentY = 0; slot.velocityY = 0
            } else if slot.targetChar != c && !slot.isRolling {
                slot.targetChar = c
                slot.nextLabel.stringValue = String(c)
                slot.currentY = 0; slot.velocityY = 0
                slot.isRolling = true
            }

            if slot.isRolling {
                let settled = SpringDamper.lineFluid.step(position: &slot.currentY, velocity: &slot.velocityY, target: -58.0, dt: dt, threshold: 0.5)
                let progress = max(0.0, min(1.0, -slot.currentY / 58.0))
                slot.currentLabel.frame.origin.y = CGFloat(slot.currentY)
                slot.currentLabel.layer?.opacity = Float(1.0 - progress)
                slot.nextLabel.frame.origin.y = CGFloat(58.0 + slot.currentY)
                slot.nextLabel.layer?.opacity = Float(progress)

                if settled || progress >= 0.99 {
                    slot.displayedChar = slot.targetChar
                    slot.currentLabel.stringValue = String(slot.targetChar)
                    slot.currentLabel.frame.origin.y = 0
                    slot.currentLabel.layer?.opacity = 1.0
                    slot.nextLabel.frame.origin.y = 58
                    slot.nextLabel.layer?.opacity = 0.0
                    slot.isRolling = false
                    slot.currentY = 0; slot.velocityY = 0
                }
            }
        }
    }

    // MARK: - Lock, Visibility, Vibe, Nudge

    func toggleLock() {
        applyLockState(!isLocked)
        saveCurrentBounds()
    }

    func applyLockState(_ locked: Bool) {
        isLocked = locked
        settings.isLocked = locked
        panel.ignoresMouseEvents = locked && !isHoldingMediaShortcut
        panel.allowKeyFocus = !locked
        panel.minSize = locked ? NSSize(width: 320, height: 160) : NSSize(width: 320, height: currentToolbarHeight + 96)

        unlockToolbar.isHidden = locked
        resizeGrip.isHidden = locked
        if locked {
            releaseResizeHold(reflow: true)
            endPresetNaming()
            hideAllSnapGuides()
            showMediaControls(false)
        }
        relayoutAll()
        computeStaticLineLayouts()
        applyDisplayModeAndTheme()
        updateFullscreenPill()
        updateFisheyeWarning()
        statusBarService?.updateLockState(locked)
        if !locked {
            ensureRenderingStarted()
        }
    }

    func handleMediaShortcutHold(_ holding: Bool) {
        isHoldingMediaShortcut = holding
        if holding {
            panel.ignoresMouseEvents = false
            showMediaControls(true)
        } else {
            showMediaControls(false)
            if isLocked {
                panel.ignoresMouseEvents = true
            }
        }
    }

    func toggleVisibility() {
        if isFullscreenActive { return }
        isManuallyHidden.toggle()
        settings.isHidden = isManuallyHidden
        applyEffectiveVisibility()
        saveCurrentBounds()
    }

    func nudgeSongOffset(_ deltaMs: Int) {
        currentLyrics.userOffsetMs += deltaMs
        lyricsService.updateCachedUserOffset(for: mediaService.currentTrack, userOffsetMs: currentLyrics.userOffsetMs)
        let total = settings.syncOffsetMs + currentLyrics.userOffsetMs
        let sign = total >= 0 ? "+" : ""
        showBannerToast(microLabel: "SYNC NUDGE", title: "\(sign)\(total) ms (\(deltaMs >= 0 ? "+\(deltaMs)" : "\(deltaMs)")ms live shift)", artist: "Saved for this song")
    }

    func toggleFullscreenVibe() {
        releaseResizeHold(reflow: true)
        if let vw = vibeWindow {
            vw.closeVibe()
            return
        }

        let pal = mediaService.currentTrack.thumbnail != nil
            ? ColorExtractor.extractPalette(from: mediaService.currentTrack.thumbnail)
            : .default()

        let vw = FullscreenVibeWindow(
            mediaService: mediaService,
            lyricsService: lyricsService,
            audioBeatService: audioBeatService,
            settings: settings,
            initialLyrics: currentLyrics,
            initialTrack: mediaService.currentTrack,
            initialPalette: pal,
            targetScreen: panel.screen ?? NSScreen.main
        )
        vibeWindow = vw
        isFullscreenActive = true
        updateFullscreenPill()
        updateFisheyeWarning()
        panel.orderOut(nil)
        stopRenderingLoop()

        vw.onUnlockOverlayCallback = { [weak self] in
            self?.applyLockState(false)
            self?.saveCurrentBounds()
        }
        vw.onClosedCallback = { [weak self] in
            guard let self = self else { return }
            self.vibeWindow = nil
            self.isFullscreenActive = false
            self.chkPacingPill.state = self.settings.showKineticPacingPill ? .on : .off
            self.applyGamingMode(self.settings.gamingMode)
            self.applyEffectiveVisibility()
            self.updateFullscreenPill()
            self.updatePresetHighlight()
            self.ensureRenderingStarted()
        }
        vw.present()
    }

    func resetOverlayPosition() {
        if isFullscreenActive { return }
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w: CGFloat = 640
        let h: CGFloat = 280
        let fr = NSRect(x: screen.midX - w * 0.5, y: screen.midY - h * 0.5, width: w, height: h)
        panel.setFrame(fr, display: true)
        relayoutAll()
        computeStaticLineLayouts()
        if isManuallyHidden {
            isManuallyHidden = false
            settings.isHidden = false
        }
        isAutoHidden = false
        applyEffectiveVisibility()
        saveCurrentBounds()
    }

    func forceRefreshAndReconnect() {
        trackSequenceId += 1
        trackLoadTask?.cancel()
        bannerHideWorkItem?.cancel()
        trackSwitchBanner.isHidden = true
        currentActiveIndex = -1
        lastRenderEffectivePos = 0
        currentLyrics = .empty()
        rebuildLyricsViews()
        applyDisplayModeAndTheme()

        let previous = mediaService.currentTrack
        lyricsService.requestRefetch(for: previous)
        mediaService.forceReconnect()
        let current = mediaService.currentTrack
        if current.cacheKey != previous.cacheKey {
            lyricsService.requestRefetch(for: current)
        }
        onTrackChanged(current)
    }

    func updateLockShortcutLabel(_ shortcut: String) {
        lblLockShortcut.stringValue = shortcut.replacingOccurrences(of: "+", with: " + ")
    }

    // MARK: - Media Controls Overlay & Actions

    private func updateMediaControlsPlayPauseIcon(_ isPlaying: Bool) {
        let sym = isPlaying ? "pause.fill" : "play.fill"
        if let img = NSImage(systemSymbolName: sym, accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            sidePlayPauseBtn.image = img.withSymbolConfiguration(cfg)
            albumOnlyPlayPauseBtn.image = img.withSymbolConfiguration(cfg)
        }
    }

    private func showMediaControls(_ show: Bool) {
        for overlay in [sideMediaControlsOverlay, albumOnlyMediaControlsOverlay] {
            if show { overlay.isHidden = false }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.16
                overlay.animator().alphaValue = show ? 1.0 : 0.0
            }, completionHandler: { [weak self] in
                if !show && !(self?.isHoldingMediaShortcut ?? false) {
                    overlay.isHidden = true
                }
            })
        }
    }

    @objc private func onMediaPrevClicked() { mediaService.trySkipPrevious() }
    @objc private func onMediaPlayPauseClicked() { mediaService.tryTogglePlayPause() }
    @objc private func onMediaNextClicked() { mediaService.trySkipNext() }

    // MARK: - Toolbar Selectors

    @objc private func onModeLyricsOnlyClicked() { setDisplayMode("LyricsOnly") }
    @objc private func onModeSideBySideClicked() { setDisplayMode("AlbumAndLyrics") }
    @objc private func onModeAlbumOnlyClicked() { setDisplayMode("AlbumOnly") }
    @objc private func onBgTransparentClicked() { setBackgroundStyle("Transparent") }
    @objc private func onBgGlassClicked() { setBackgroundStyle("Glass") }
    @objc private func onLinesAutoClicked() { setVisibleLinesMode("Auto") }
    @objc private func onLines2Clicked() { setVisibleLinesMode("2") }
    @objc private func onLines3Clicked() { setVisibleLinesMode("3") }
    @objc private func onLines5Clicked() { setVisibleLinesMode("5") }
    @objc private func onAlignCenterClicked() { setLyricAlignment("Center") }
    @objc private func onAlignLeftClicked() { setLyricAlignment("Left") }
    @objc private func onMotionFluidClicked() { setAnimationStyle("Fluid Wave") }
    @objc private func onMotionMoonlightClicked() { setAnimationStyle(AppSettings.moonlightBloomStyle) }
    @objc private func onBrowserClockClicked() { setBrowserMediaBehavior(.showClock) }
    @objc private func onBrowserLyricsClicked() { setBrowserMediaBehavior(.youTubeLyricsWithClockFallback) }
    @objc private func onBrowserPlayerClicked() { setBrowserMediaBehavior(.alwaysShowPlayer) }
    @objc private func onFullscreenVibeClicked() { toggleFullscreenVibe() }
    @objc private func onLockClicked() { toggleLock() }

    @objc private func onVibeMonitorPillClicked(_ sender: NSButton) {
        if let dev = sender.identifier?.rawValue, !dev.isEmpty {
            setPreferredVibeMonitor(dev)
        }
    }

    @objc private func onAlbumArtPresetClicked(_ sender: NSButton) {
        let presets: [(NSButton, Double)] = [
            (btnArtCompact, 44.0),
            (btnArtSmall, 54.0),
            (btnArtMedium, 64.0),
            (btnArtLarge, 80.0),
            (btnArtDefault, AppSettings.defaultAlbumArtSize)
        ]
        for (button, size) in presets where button === sender {
            setAlbumArtSize(size)
            break
        }
    }

    @objc private func onAlbumArtSizeChanged() {
        guard albumArtReady else { return }
        setAlbumArtSize(sliderAlbumArt.doubleValue)
    }

    @objc private func onPacingPillChecked() {
        settings.showKineticPacingPill = chkPacingPill.state == .on
        saveCurrentBounds()
    }

    @objc private func onFontSizeChanged() {
        settings.fontSize = sliderFontSize.doubleValue
        lblFontSize.stringValue = String(format: "%.0fpx", settings.fontSize)
        rebuildLyricsViews()
        saveCurrentBounds()
    }

    @objc private func onOpacityChanged() {
        settings.opacity = sliderOpacity.doubleValue
        lblOpacity.stringValue = "\(Int(settings.opacity * 100))%"
        cardBorder.layer?.opacity = Float(settings.opacity)
        saveCurrentBounds()
    }

    @objc private func onSyncOffsetChanged() {
        let offset = Int(round(sliderSyncOffset.doubleValue / 50.0)) * 50
        settings.syncOffsetMs = offset
        lblSyncOffset.stringValue = "\(offset >= 0 ? "+" : "")\(offset) ms"
        saveCurrentBounds()
    }

    @objc private func onThemeLyricsChecked() { setThemeColoredLyrics(chkThemeLyrics.state == .on) }
    @objc private func onGamingModeChecked() { applyGamingMode(chkGamingMode.state == .on) }
    @objc private func onEcoFpsChecked() { setFpsCap(chkEcoFps.state == .on ? 30 : 60) }
    @objc private func onTrackBannerChecked() {
        settings.showTrackSwitchBanner = chkTrackBanner.state == .on
        statusBarService?.updateTrackBannerState(settings.showTrackSwitchBanner)
        saveCurrentBounds()
    }
    @objc private func onAutoHideChecked() {
        settings.autoHideWhenPaused = chkAutoHide.state == .on
        statusBarService?.updateAutoHideState(settings.autoHideWhenPaused)
        updateAutoHideState(mediaService.isPlaying)
        saveCurrentBounds()
    }
    @objc private func onIdleClockChecked() {
        settings.showIdleClock = chkIdleClock.state == .on
        statusBarService?.updateIdleClockState(settings.showIdleClock)
        updateAutoHideState(mediaService.isPlaying)
        saveCurrentBounds()
    }
    @objc private func onSubLinesChecked() {
        settings.showSubLines = chkSubLines.state == .on
        statusBarService?.updateSubLinesState(settings.showSubLines)
        rebuildLyricsViews()
        ensureRenderingStarted()
        saveCurrentBounds()
    }
    @objc private func onAudioReactiveChecked() { setAudioReactiveGlow(chkAudioReactive.state == .on) }

    // MARK: - Helpers

    private static func formatTime(_ sec: TimeInterval) -> String {
        let s = max(0, Int(sec))
        let h = s / 3600
        let m = (s % 3600) / 60
        let r = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%d:%02d", m, r)
    }

    func cleanupAndClose() {
        isClosing = true
        stopRenderingLoop()
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            wakeObserver = nil
        }
        releaseResizeHold(reflow: false)
        presetDeleteDisarmTimers.values.forEach { $0.invalidate() }
        presetDeleteDisarmTimers.removeAll()
        trackLoadTask?.cancel()
        bannerHideWorkItem?.cancel()
        vibeWindow?.closeVibe()
        saveCurrentBounds()
        flushSettingsSave()
        panel.close()
    }

    // MARK: - Presets & Discovery Pill (v2.5.1)

    func setOnboardingActive(_ active: Bool) {
        isOnboardingActive = active
        updateFullscreenPill()
    }

    private func buildFullscreenDiscoveryPill() {
        fullscreenPill.wantsLayer = true
        fullscreenPill.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 0.94).cgColor
        fullscreenPill.layer?.cornerRadius = 14
        fullscreenPill.layer?.borderWidth = 1
        fullscreenPill.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        fullscreenPill.isHidden = true

        let prompt = makeMicroLabel("Have you tried Vibe Mode?")
        prompt.textColor = NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0)
        prompt.frame = CGRect(x: 12, y: 7, width: 146, height: 14)
        fullscreenPill.addSubview(prompt)

        let btnTry = NSButton(frame: CGRect(x: 162, y: 4, width: 82, height: 20))
        styleToolbarPill(btnTry, title: "Vibe (⌥+F)", action: #selector(onTryFullscreenPillClicked))
        fullscreenPill.addSubview(btnTry)

        let btnHide = NSButton(frame: CGRect(x: 248, y: 4, width: 22, height: 20))
        styleToolbarPill(btnHide, title: "✕", action: #selector(onDismissFullscreenPillClicked))
        fullscreenPill.addSubview(btnHide)

        layoutRoot.addSubview(fullscreenPill)
    }

    private func updateFullscreenPill() {
        let shouldShow = settings.hasCompletedOnboarding
            && !settings.dismissedFullscreenPill
            && !isOnboardingActive
            && !pillLeaving
            && !isLocked
            && !settings.gamingMode
            && !isClosing
            && !isFullscreenActive
            && panel.isVisible
            && !isManuallyHidden
        if shouldShow == !fullscreenPill.isHidden { return }
        fullscreenPill.alphaValue = 1.0
        fullscreenPill.isHidden = !shouldShow
    }

    // MARK: - Widget Fisheye & Game Mode Warning

    private var usesWidgetLens: Bool {
        settings.widgetFisheyeEnabled && settings.isMoonlightBloom
    }

    func toggleWidgetFisheye() {
        settings.widgetFisheyeEnabled.toggle()
        applyWidgetFisheye()
        updateToolbarButtons()
        saveCurrentBounds()
        if !isInIdleClockMode {
            ensureRenderingStarted()
        }
    }

    @objc private func onFisheyeClicked() {
        toggleWidgetFisheye()
    }

    private func applyLensStageLayout(stage: NSView, holder: NSView, canvas: NSView, lens: Bool) {
        holder.frame = stage.bounds
        let sw = stage.bounds.width
        let sh = stage.bounds.height
        if lens && sw > 20 && sh > 20 {
            canvas.frame = stage.bounds.insetBy(dx: sw * 0.12, dy: sh * 0.10)
        } else {
            canvas.frame = stage.bounds
        }
    }

    private func applyWidgetFisheye() {
        let lens = usesWidgetLens && !isInIdleClockMode && settings.displayMode != "AlbumOnly" && currentLyrics.hasSyncedLyrics
        let backingScale = panel.backingScaleFactor
        lyricsOnlyMoonlight?.syncBackingScale(backingScale)
        sideMoonlight?.syncBackingScale(backingScale)
        lyricsOnlyMoonlight?.lensMode = lens
        sideMoonlight?.lensMode = lens

        applyLensStageLayout(stage: lyricsOnlyMoonlightStage, holder: lyricsOnlyMoonlightSourceHolder, canvas: lyricsOnlyMoonlightCanvas, lens: lens)
        applyLensStageLayout(stage: sideMoonlightStage, holder: sideMoonlightSourceHolder, canvas: sideMoonlightCanvas, lens: lens)

        let showLyricsOnly = lens && !lyricsOnlyView.isHidden
        let showSide = lens && !sideBySideView.isHidden
        lyricsOnlyFisheye?.setActive(showLyricsOnly)
        sideFisheye?.setActive(showSide)
        if showLyricsOnly || showSide {
            syncActiveMoonlightCatchUpFrameIfPaused()
            renderActiveFisheyeIfNeeded(force: false)
        }
        updateFisheyeWarning()
    }

    private func syncActiveMoonlightCatchUpFrameIfPaused() {
        guard !mediaService.isPlaying else { return }
        let totalOffsetSec = Double(settings.syncOffsetMs + currentLyrics.userOffsetMs) / 1000.0
        let effectivePos = max(0.0, mediaService.currentPosition + totalOffsetSec)
        if !lyricsOnlyView.isHidden {
            _ = lyricsOnlyMoonlight?.updateFrame(dt: 0, positionSec: effectivePos, isPlaying: false)
        } else if !sideBySideView.isHidden {
            _ = sideMoonlight?.updateFrame(dt: 0, positionSec: effectivePos, isPlaying: false)
        }
    }

    private func renderActiveFisheyeIfNeeded(force: Bool = false) {
        guard usesWidgetLens, !isInIdleClockMode, !isFullscreenActive else { return }
        if !lyricsOnlyView.isHidden, let rev = lyricsOnlyMoonlight?.visualRevision {
            _ = lyricsOnlyFisheye?.renderIfNeeded(contentRevision: rev, force: force)
        } else if !sideBySideView.isHidden, let rev = sideMoonlight?.visualRevision {
            _ = sideFisheye?.renderIfNeeded(contentRevision: rev, force: force)
        }
    }

    private func handleMoonlightStageBackingOrSizeChanged() {
        let scale = panel.backingScaleFactor
        lyricsOnlyMoonlight?.syncBackingScale(scale)
        sideMoonlight?.syncBackingScale(scale)
        lyricsOnlyFisheye?.syncScaleAndWindowObservers()
        sideFisheye?.syncScaleAndWindowObservers()
        if usesWidgetLens && !isInIdleClockMode {
            syncActiveMoonlightCatchUpFrameIfPaused()
            renderActiveFisheyeIfNeeded(force: false)
        }
    }

    private func buildFisheyeWarningBanner() {
        fisheyeWarningBanner.wantsLayer = true
        fisheyeWarningBanner.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 0.95).cgColor
        fisheyeWarningBanner.layer?.cornerRadius = 12
        fisheyeWarningBanner.layer?.borderWidth = 1
        fisheyeWarningBanner.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        fisheyeWarningBanner.isHidden = true

        let msg = makeMicroLabel("Fisheye runs a GPU filter during Game Mode")
        msg.textColor = NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0)
        msg.frame = CGRect(x: 12, y: 4, width: 316, height: 14)
        fisheyeWarningBanner.addSubview(msg)

        let btnGotIt = NSButton(frame: CGRect(x: 12, y: 21, width: 64, height: 18))
        styleToolbarPill(btnGotIt, title: "Got it", action: #selector(onFisheyeWarningGotItClicked))
        fisheyeWarningBanner.addSubview(btnGotIt)

        let btnDontShow = NSButton(frame: CGRect(x: 82, y: 21, width: 108, height: 18))
        styleToolbarPill(btnDontShow, title: "Don't show again", action: #selector(onFisheyeWarningDontShowClicked))
        fisheyeWarningBanner.addSubview(btnDontShow)

        layoutRoot.addSubview(fisheyeWarningBanner)
    }

    private func updateFisheyeWarning() {
        let shouldShow = usesWidgetLens
            && settings.gamingMode
            && !fisheyeWarningSeen
            && !settings.dismissedFisheyeGameModeWarning
            && !isLocked
            && !isClosing
            && !isFullscreenActive
            && panel.isVisible
            && !isManuallyHidden
        fisheyeWarningBanner.isHidden = !shouldShow
    }

    @objc private func onFisheyeWarningGotItClicked() {
        fisheyeWarningSeen = true
        updateFisheyeWarning()
    }

    @objc private func onFisheyeWarningDontShowClicked() {
        settings.dismissedFisheyeGameModeWarning = true
        SettingsService.save(settings)
        updateFisheyeWarning()
    }

    @objc private func onTryFullscreenPillClicked() {
        dismissFullscreenPill { [weak self] in
            guard let self, !self.isFullscreenActive else { return }
            self.toggleFullscreenVibe()
        }
    }

    @objc private func onDismissFullscreenPillClicked() {
        dismissFullscreenPill(nil)
    }

    private func dismissFullscreenPill(_ then: (() -> Void)?) {
        guard !pillLeaving else { return }
        settings.dismissedFullscreenPill = true
        SettingsService.save(settings)
        pillLeaving = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            fullscreenPill.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            self?.fullscreenPill.isHidden = true
            self?.pillLeaving = false
            then?()
        })
    }

    func refreshPresetsUI() {
        presetDeleteDisarmTimers.values.forEach { $0.invalidate() }
        presetDeleteDisarmTimers.removeAll()
        presetsScrollHost.subviews.forEach { $0.removeFromSuperview() }
        presetButtons.removeAll()

        var curX: CGFloat = 0
        let maxHostW = presetsScrollHost.bounds.width
        for preset in settings.presets {
            let titleWidth = ceil((preset.name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold)]).width)
            let btnW = max(46, min(110, titleWidth + 14))
            let delW: CGFloat = 20
            if curX + btnW + delW > maxHostW { break }

            let btn = NSButton(frame: CGRect(x: curX, y: 1, width: btnW, height: 20))
            styleToolbarPill(btn, title: preset.name, action: #selector(onPresetPillClicked(_:)))
            btn.identifier = NSUserInterfaceItemIdentifier(preset.name)
            btn.toolTip = "Load preset \"\(preset.name)\""
            presetsScrollHost.addSubview(btn)

            let delBtn = NSButton(frame: CGRect(x: curX + btnW + 1, y: 1, width: delW, height: 20))
            styleToolbarPill(delBtn, title: "✕", action: #selector(onPresetDeleteClicked(_:)))
            delBtn.identifier = NSUserInterfaceItemIdentifier(preset.name)
            delBtn.toolTip = "Delete \"\(preset.name)\""
            presetsScrollHost.addSubview(delBtn)

            presetButtons.append((btn, delBtn, preset))
            curX += btnW + delW + 5
        }

        txtNoPresets.isHidden = !settings.presets.isEmpty
        btnPresetSaveAs.toolTip = settings.presets.count >= WidgetPreset.maxUserPresets
            ? "All preset slots used: save over an existing name to replace or delete one"
            : "Save current setup as a preset"
        shownActivePreset = nil
        updatePresetHighlight(force: true)
    }

    private func updatePresetHighlight(force: Bool = false) {
        if applyingPreset { return }
        let active = settings.presets.first(where: { $0.state.matches(settings) })?.name
        if !force && active == shownActivePreset { return }
        shownActivePreset = active

        let activeBg = NSColor.white.withAlphaComponent(0.24).cgColor
        let defaultBg = NSColor.white.withAlphaComponent(0.10).cgColor
        let activeBd = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0).cgColor
        let defaultBd = NSColor.white.withAlphaComponent(0.15).cgColor

        for (btn, _, preset) in presetButtons {
            let isActive = (active != nil && preset.name == active)
            btn.layer?.backgroundColor = isActive ? activeBg : defaultBg
            btn.layer?.borderColor = isActive ? activeBd : defaultBd
        }
        statusBarService?.updatePresets(settings.presets.map { $0.name }, active: active)
    }

    @objc private func onPresetPillClicked(_ sender: NSButton) {
        if let name = sender.identifier?.rawValue {
            loadPreset(name)
        }
    }

    @objc private func onPresetDeleteClicked(_ sender: NSButton) {
        guard let name = sender.identifier?.rawValue else { return }
        if presetDeleteDisarmTimers[name] == nil {
            sender.attributedTitle = NSAttributedString(
                string: "?",
                attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .bold), .foregroundColor: NSColor.systemRed]
            )
            let timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { [weak self, weak sender] _ in
                self?.presetDeleteDisarmTimers.removeValue(forKey: name)
                sender?.attributedTitle = NSAttributedString(
                    string: "✕",
                    attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)]
                )
            }
            presetDeleteDisarmTimers[name] = timer
            return
        }
        presetDeleteDisarmTimers[name]?.invalidate()
        presetDeleteDisarmTimers.removeValue(forKey: name)
        settings.presets.removeAll { WidgetPreset.sameName($0.name, name) }
        saveCurrentBounds()
        refreshPresetsUI()
    }

    @objc private func onPresetSaveAsClicked() {
        btnPresetSaveAs.isHidden = true
        presetNamePanel.isHidden = false
        let prefill = (shownActivePreset != nil && settings.presets.contains { $0.name == shownActivePreset }) ? (shownActivePreset ?? "") : ""
        txtPresetName.stringValue = prefill
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(txtPresetName)
        txtPresetName.selectText(nil)
    }

    @objc private func onPresetSaveConfirmClicked() {
        let name = WidgetPreset.cleanName(txtPresetName.stringValue)
        guard !name.isEmpty else { return }
        let exists = settings.presets.contains { WidgetPreset.sameName($0.name, name) }
        guard exists || settings.presets.count < WidgetPreset.maxUserPresets else { return }

        saveCurrentBounds()
        let preset = WidgetPreset(name: name, state: WidgetState.capture(settings))
        if let idx = settings.presets.firstIndex(where: { WidgetPreset.sameName($0.name, name) }) {
            settings.presets[idx] = preset
        } else {
            settings.presets.append(preset)
        }
        endPresetNaming()
        saveCurrentBounds()
        refreshPresetsUI()
    }

    @objc private func onPresetSaveCancelClicked() {
        endPresetNaming()
    }

    private func endPresetNaming() {
        presetNamePanel.isHidden = true
        btnPresetSaveAs.isHidden = false
    }

    func loadPreset(_ name: String) {
        guard let preset = settings.presets.first(where: { WidgetPreset.sameName($0.name, name) }) else { return }
        presetRun += 1
        let myRun = presetRun
        if isFullscreenActive || !panel.isVisible {
            applyPresetState(preset.state)
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            layoutRoot.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            guard let self, myRun == self.presetRun, !self.isClosing else { return }
            self.applyPresetState(preset.state)
            DispatchQueue.main.async {
                guard myRun == self.presetRun else { return }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.26
                    self.layoutRoot.animator().alphaValue = 1.0
                }
            }
        })
    }

    private func applyPresetState(_ state: WidgetState) {
        applyingPreset = true
        defer {
            applyingPreset = false
            saveCurrentBounds()
            updatePresetHighlight(force: true)
        }

        let targetStyle = state.animationStyle ?? settings.animationStyle
        setAnimationStyle(targetStyle)
        state.apply(to: settings)
        if state.vibeLayoutMode != nil { settings.restoreVibeLayout = true }
        settings.sanitize()
        let targetForVibe = WidgetState.capture(settings)

        syncControlsToSettings()
        setThemeColoredLyrics(settings.themeColoredLyrics)
        setAudioReactiveGlow(settings.audioReactiveGlow)
        setBrowserMediaBehavior(settings.browserMediaBehavior)
        placeWidgetOnConnectedDisplay()
        applyAlbumArtSize()

        currentActiveIndex = -1
        lastRenderEffectivePos = 0
        rebuildLyricsViews()
        applyDisplayModeAndTheme()

        if let vw = vibeWindow {
            vw.applyPreset(targetForVibe)
            audioBeatService.updateState(isPlaying: mediaService.isPlaying, isGamingMode: false, isAudioReactiveEnabled: settings.audioReactiveGlow)
        } else {
            applyGamingMode(settings.gamingMode)
            updateAutoHideState(mediaService.isPlaying)
            ensureRenderingStarted()
        }

        statusBarService?.updateDisplayModeState(settings.displayMode)
        statusBarService?.updateBackgroundStyleState(settings.backgroundStyle)
        statusBarService?.updateAnimationStyleState(settings.animationStyle)
        statusBarService?.updateAutoHideState(settings.autoHideWhenPaused)
        statusBarService?.updateIdleClockState(settings.showIdleClock)
        statusBarService?.updateSubLinesState(settings.showSubLines)
        statusBarService?.updateTrackBannerState(settings.showTrackSwitchBanner)
        refreshVibeMonitors()
    }

    var hasSyncedLyricsActive: Bool {
        currentLyrics.hasSyncedLyrics
    }
    var isOverlayLocked: Bool { isLocked }
    var isOverlayHidden: Bool { isManuallyHidden }

    func toggleVisibilityIfAutoHideNeeded() {
        updateAutoHideState(mediaService.isPlaying)
        saveCurrentBounds()
    }

    func refreshLyricsAfterSublineToggle() {
        chkSubLines.state = settings.showSubLines ? .on : .off
        rebuildLyricsViews()
        ensureRenderingStarted()
        saveCurrentBounds()
    }
}
