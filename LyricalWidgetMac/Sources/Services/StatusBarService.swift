import AppKit

/// Native macOS Menu Bar StatusItem & Context Menu matching TrayIconService.cs (v2.5.0).
final class StatusBarService: NSObject {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    private let lockMenuItem: NSMenuItem
    private let visibilityMenuItem: NSMenuItem
    private let fullscreenVibeMenuItem: NSMenuItem
    private let reconnectMenuItem: NSMenuItem

    private let modeLyricsOnlyItem: NSMenuItem
    private let modeSideBySideItem: NSMenuItem
    private let modeAlbumOnlyItem: NSMenuItem

    private let bgTransparentItem: NSMenuItem
    private let bgGlassItem: NSMenuItem

    private let animFluidWaveItem: NSMenuItem
    private let animMoonlightItem: NSMenuItem
    private let widgetFisheyeItem: NSMenuItem

    private let browserClockItem: NSMenuItem
    private let browserLyricsItem: NSMenuItem
    private let browserPlayerItem: NSMenuItem

    private let vibeMonitorParentItem: NSMenuItem
    private let vibeMonitorMenu = NSMenu()
    private let presetsParentItem: NSMenuItem
    private let presetsMenu = NSMenu()

    private let themeColoredLyricsItem: NSMenuItem
    private let trackBannerItem: NSMenuItem
    private let autoHideItem: NSMenuItem
    private let idleClockItem: NSMenuItem
    private let subLinesItem: NSMenuItem
    private let audioReactiveItem: NSMenuItem
    private let startAtLoginItem: NSMenuItem

    private let gamingModeItem: NSMenuItem
    private let fpsCapItem: NSMenuItem

    private var currentLockShortcut = "⌥+L"
    private var isLocked = false

    var onToggleLock: (() -> Void)?
    var onToggleVisibility: (() -> Void)?
    var onToggleFullscreenVibe: (() -> Void)?
    var onForceReconnect: (() -> Void)?
    var onDisplayModeSelected: ((String) -> Void)?
    var onBackgroundStyleSelected: ((String) -> Void)?
    var onAnimationStyleSelected: ((String) -> Void)?
    var onWidgetFisheyeToggled: (() -> Void)?
    var onBrowserMediaBehaviorSelected: ((BrowserMediaBehavior) -> Void)?
    var onVibeMonitorSelected: ((String) -> Void)?
    var onPresetSelected: ((String) -> Void)?
    var onThemeColoredLyricsToggled: ((Bool) -> Void)?
    var onAutoHideToggled: ((Bool) -> Void)?
    var onIdleClockToggled: ((Bool) -> Void)?
    var onSubLinesToggled: ((Bool) -> Void)?
    var onAudioReactiveGlowToggled: ((Bool) -> Void)?
    var onTrackBannerToggled: ((Bool) -> Void)?
    var onGamingModeToggled: ((Bool) -> Void)?
    var onFpsCapToggled: ((Int) -> Void)?
    var onShowStartupGuide: (() -> Void)?
    var onShowWhatsNew: (() -> Void)?
    var onShowAbout: (() -> Void)?
    var onCheckForUpdates: (() -> Void)?
    var onResetPosition: (() -> Void)?
    var onReportBug: (() -> Void)?
    var onClearLyricsCache: (() -> Void)?
    var onQuit: (() -> Void)?

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        lockMenuItem = NSMenuItem(title: "Unlock Overlay (⌥+L)", action: #selector(handleLock), keyEquivalent: "")
        visibilityMenuItem = NSMenuItem(title: "Hide Overlay (⌥+H)", action: #selector(handleVisibility), keyEquivalent: "")
        fullscreenVibeMenuItem = NSMenuItem(title: "Vibe Mode (⌥+F)", action: #selector(handleVibe), keyEquivalent: "")
        reconnectMenuItem = NSMenuItem(title: "Refresh Lyrics (⌥+R)", action: #selector(handleReconnect), keyEquivalent: "")

        modeLyricsOnlyItem = NSMenuItem(title: "Lyrics Only", action: #selector(handleModeLyricsOnly), keyEquivalent: "")
        modeSideBySideItem = NSMenuItem(title: "Album Art + Lyrics", action: #selector(handleModeSideBySide), keyEquivalent: "")
        modeAlbumOnlyItem = NSMenuItem(title: "Album Art Only", action: #selector(handleModeAlbumOnly), keyEquivalent: "")

        bgTransparentItem = NSMenuItem(title: "Transparent (No Background)", action: #selector(handleBgTransparent), keyEquivalent: "")
        bgGlassItem = NSMenuItem(title: "Glassify (Fluid Glass)", action: #selector(handleBgGlass), keyEquivalent: "")

        animFluidWaveItem = NSMenuItem(title: "Fluid Wave", action: #selector(handleAnimFluidWave), keyEquivalent: "")
        animMoonlightItem = NSMenuItem(title: AppSettings.moonlightBloomStyle, action: #selector(handleAnimMoonlight), keyEquivalent: "")
        widgetFisheyeItem = NSMenuItem(title: "Widget Fisheye (Moonlight Bloom)", action: #selector(handleWidgetFisheye), keyEquivalent: "")

        browserClockItem = NSMenuItem(title: "Show Clock", action: #selector(handleBrowserClock), keyEquivalent: "")
        browserLyricsItem = NSMenuItem(title: "Lyrics (Clock if none)", action: #selector(handleBrowserLyrics), keyEquivalent: "")
        browserPlayerItem = NSMenuItem(title: "Always Show Player", action: #selector(handleBrowserPlayer), keyEquivalent: "")

        vibeMonitorParentItem = NSMenuItem(title: "Vibe Display / Monitor", action: nil, keyEquivalent: "")
        vibeMonitorParentItem.isHidden = true
        presetsParentItem = NSMenuItem(title: "Presets", action: nil, keyEquivalent: "")
        presetsParentItem.isHidden = true

        themeColoredLyricsItem = NSMenuItem(title: "Theme-Colored Lyrics", action: #selector(handleThemeLyrics), keyEquivalent: "")
        trackBannerItem = NSMenuItem(title: "Show Track Switch Banner", action: #selector(handleTrackBanner), keyEquivalent: "")
        autoHideItem = NSMenuItem(title: "Auto-hide When Paused", action: #selector(handleAutoHide), keyEquivalent: "")
        idleClockItem = NSMenuItem(title: "Idle Clock When Auto-Hidden", action: #selector(handleIdleClock), keyEquivalent: "")
        subLinesItem = NSMenuItem(title: "Sub-lines (Romaji/Trans)", action: #selector(handleSubLines), keyEquivalent: "")
        audioReactiveItem = NSMenuItem(title: "Audio-Reactive Glow", action: #selector(handleAudioReactive), keyEquivalent: "")
        startAtLoginItem = NSMenuItem(title: "Start at Login", action: #selector(handleStartAtLogin), keyEquivalent: "")
        startAtLoginItem.state = StartupService.isStartupEnabled() ? .on : .off

        gamingModeItem = NSMenuItem(title: "Low-Shader / Game Mode", action: #selector(handleGamingMode), keyEquivalent: "")
        fpsCapItem = NSMenuItem(title: "30 FPS Eco Cap", action: #selector(handleFpsCap), keyEquivalent: "")

        super.init()
        configureStatusButton()
        buildMenu()
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        if let trayURL = Bundle.main.url(forResource: "tray_icon", withExtension: "png"),
           let img = NSImage(contentsOf: trayURL) {
            img.size = NSSize(width: 18, height: 18)
            img.isTemplate = false
            button.image = img
        } else if let sym = NSImage(systemSymbolName: "music.quarternote.3", accessibilityDescription: "LyricalWidget") {
            sym.isTemplate = true
            button.image = sym
        } else {
            button.title = "♪"
        }
        button.toolTip = "LyricalWidget"
    }

    private func buildMenu() {
        let allItems: [NSMenuItem] = [
            lockMenuItem, visibilityMenuItem, fullscreenVibeMenuItem, reconnectMenuItem,
            modeLyricsOnlyItem, modeSideBySideItem, modeAlbumOnlyItem,
            bgTransparentItem, bgGlassItem, animFluidWaveItem, animMoonlightItem, widgetFisheyeItem,
            browserClockItem, browserLyricsItem, browserPlayerItem,
            themeColoredLyricsItem, trackBannerItem, autoHideItem, idleClockItem,
            subLinesItem, audioReactiveItem, startAtLoginItem, gamingModeItem, fpsCapItem
        ]
        allItems.forEach { $0.target = self }

        menu.addItem(lockMenuItem)
        menu.addItem(visibilityMenuItem)
        menu.addItem(fullscreenVibeMenuItem)
        menu.addItem(reconnectMenuItem)
        menu.addItem(.separator())

        let modeMenu = NSMenu()
        modeMenu.addItem(modeLyricsOnlyItem)
        modeMenu.addItem(modeSideBySideItem)
        modeMenu.addItem(modeAlbumOnlyItem)
        let modeParent = NSMenuItem(title: "Display Mode", action: nil, keyEquivalent: "")
        modeParent.submenu = modeMenu
        menu.addItem(modeParent)

        let bgMenu = NSMenu()
        bgMenu.addItem(bgTransparentItem)
        bgMenu.addItem(bgGlassItem)
        let bgParent = NSMenuItem(title: "Background Style", action: nil, keyEquivalent: "")
        bgParent.submenu = bgMenu
        menu.addItem(bgParent)

        let styleMenu = NSMenu()
        styleMenu.addItem(animFluidWaveItem)
        styleMenu.addItem(animMoonlightItem)
        styleMenu.addItem(.separator())
        styleMenu.addItem(widgetFisheyeItem)
        let styleParent = NSMenuItem(title: "Lyric Animation", action: nil, keyEquivalent: "")
        styleParent.submenu = styleMenu
        menu.addItem(styleParent)

        let browserMenu = NSMenu()
        browserMenu.addItem(browserClockItem)
        browserMenu.addItem(browserLyricsItem)
        browserMenu.addItem(browserPlayerItem)
        let browserParent = NSMenuItem(title: "YouTube / Browser Media", action: nil, keyEquivalent: "")
        browserParent.submenu = browserMenu
        menu.addItem(browserParent)

        vibeMonitorParentItem.submenu = vibeMonitorMenu
        menu.addItem(vibeMonitorParentItem)

        presetsParentItem.submenu = presetsMenu
        menu.addItem(presetsParentItem)

        menu.addItem(themeColoredLyricsItem)
        menu.addItem(.separator())

        menu.addItem(trackBannerItem)
        menu.addItem(autoHideItem)
        menu.addItem(idleClockItem)
        menu.addItem(subLinesItem)
        menu.addItem(audioReactiveItem)
        menu.addItem(startAtLoginItem)
        menu.addItem(.separator())

        menu.addItem(gamingModeItem)
        menu.addItem(fpsCapItem)
        menu.addItem(.separator())

        let guideItem = NSMenuItem(title: "Quick Guide", action: #selector(handleStartupGuide), keyEquivalent: "")
        guideItem.target = self
        menu.addItem(guideItem)

        let whatsNewItem = NSMenuItem(title: "What's New", action: #selector(handleWhatsNew), keyEquivalent: "")
        whatsNewItem.target = self
        menu.addItem(whatsNewItem)

        let supportMenu = NSMenu()
        let checkUpdatesItem = NSMenuItem(title: "Check for Updates...", action: #selector(handleCheckUpdates), keyEquivalent: "")
        let resetPosItem = NSMenuItem(title: "Reset Overlay Position", action: #selector(handleResetPos), keyEquivalent: "")
        let reportBugItem = NSMenuItem(title: "Report a Bug...", action: #selector(handleReportBug), keyEquivalent: "")
        let aboutItem = NSMenuItem(title: "About LyricalWidget...", action: #selector(handleShowAbout), keyEquivalent: "")
        let repoItem = NSMenuItem(title: "Original GitHub (9headache)", action: #selector(handleOpenRepository), keyEquivalent: "")
        let websiteItem = NSMenuItem(title: "Original Website (9headache)", action: #selector(handleOpenWebsite), keyEquivalent: "")
        let verItem = NSMenuItem(title: "\(AppVersionInfo.displayVersion) — Non-Commercial", action: nil, keyEquivalent: "")
        verItem.isEnabled = false
        [checkUpdatesItem, resetPosItem, reportBugItem, aboutItem, repoItem, websiteItem].forEach { $0.target = self }
        supportMenu.addItem(checkUpdatesItem)
        supportMenu.addItem(resetPosItem)
        supportMenu.addItem(.separator())
        supportMenu.addItem(reportBugItem)
        supportMenu.addItem(aboutItem)
        supportMenu.addItem(repoItem)
        supportMenu.addItem(websiteItem)
        supportMenu.addItem(verItem)
        let supportParent = NSMenuItem(title: "Release & Support", action: nil, keyEquivalent: "")
        supportParent.submenu = supportMenu
        menu.addItem(supportParent)

        let openFolderItem = NSMenuItem(title: "Open Data Folder", action: #selector(handleOpenFolder), keyEquivalent: "")
        openFolderItem.target = self
        menu.addItem(openFolderItem)

        let clearCacheItem = NSMenuItem(title: "Clear Lyrics Cache", action: #selector(handleClearCache), keyEquivalent: "")
        clearCacheItem.target = self
        menu.addItem(clearCacheItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    // MARK: - State Updaters

    func updateLockShortcutText(_ shortcut: String) {
        currentLockShortcut = shortcut
        updateLockState(isLocked)
    }

    func updateLockState(_ locked: Bool) {
        isLocked = locked
        lockMenuItem.title = locked ? "Unlock Overlay (\(currentLockShortcut))" : "Lock Overlay (\(currentLockShortcut))"
    }

    func updateVisibilityState(_ visible: Bool) {
        visibilityMenuItem.title = visible ? "Hide Overlay (⌥+H)" : "Show Overlay (⌥+H)"
    }

    func updateDisplayModeState(_ mode: String) {
        modeLyricsOnlyItem.state = mode == "LyricsOnly" ? .on : .off
        modeSideBySideItem.state = mode == "AlbumAndLyrics" ? .on : .off
        modeAlbumOnlyItem.state = mode == "AlbumOnly" ? .on : .off
    }

    func updateBackgroundStyleState(_ bg: String) {
        bgTransparentItem.state = bg == "Transparent" ? .on : .off
        bgGlassItem.state = bg == "Glass" ? .on : .off
    }

    func updateAnimationStyleState(_ style: String) {
        let isMoonlight = (style == AppSettings.moonlightBloomStyle)
        animMoonlightItem.state = isMoonlight ? .on : .off
        animFluidWaveItem.state = isMoonlight ? .off : .on
        widgetFisheyeItem.isEnabled = isMoonlight
    }

    func updateWidgetFisheyeState(_ enabled: Bool, isMoonlight: Bool) {
        widgetFisheyeItem.isEnabled = isMoonlight
        widgetFisheyeItem.state = (isMoonlight && enabled) ? .on : .off
    }

    func updateBrowserMediaState(_ behavior: BrowserMediaBehavior) {
        browserClockItem.state = behavior == .showClock ? .on : .off
        browserLyricsItem.state = behavior == .youTubeLyricsWithClockFallback ? .on : .off
        browserPlayerItem.state = behavior == .alwaysShowPlayer ? .on : .off
    }

    func updateVibeMonitors(_ monitors: [MonitorTarget], selectedDevice: String?) {
        vibeMonitorMenu.removeAllItems()
        vibeMonitorParentItem.isHidden = monitors.count < 2
        guard monitors.count > 1 else { return }
        for m in monitors {
            let item = NSMenuItem(title: m.label, action: #selector(handleVibeMonitorSelected(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = m.deviceName
            item.state = (m.deviceName == selectedDevice) ? .on : .off
            vibeMonitorMenu.addItem(item)
        }
    }

    func updatePresets(_ names: [String], active: String?) {
        presetsMenu.removeAllItems()
        presetsParentItem.isHidden = names.isEmpty
        for name in names {
            let item = NSMenuItem(title: name, action: #selector(handlePresetSelected(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
            item.state = (active != nil && WidgetPreset.sameName(name, active!)) ? .on : .off
            presetsMenu.addItem(item)
        }
    }

    func updateThemeColoredLyricsState(_ enabled: Bool) {
        themeColoredLyricsItem.state = enabled ? .on : .off
    }

    func updateAutoHideState(_ enabled: Bool) {
        autoHideItem.state = enabled ? .on : .off
    }

    func updateIdleClockState(_ enabled: Bool) {
        idleClockItem.state = enabled ? .on : .off
    }

    func updateSubLinesState(_ enabled: Bool) {
        subLinesItem.state = enabled ? .on : .off
    }

    func updateAudioReactiveGlowState(_ enabled: Bool) {
        audioReactiveItem.state = enabled ? .on : .off
    }

    func updateTrackBannerState(_ enabled: Bool) {
        trackBannerItem.state = enabled ? .on : .off
    }

    func updateGamingModeState(_ enabled: Bool) {
        gamingModeItem.state = enabled ? .on : .off
    }

    func updateFpsCapState(_ fps: Int) {
        fpsCapItem.state = fps <= 30 ? .on : .off
    }

    // MARK: - Actions

    @objc private func handleLock() { onToggleLock?() }
    @objc private func handleVisibility() { onToggleVisibility?() }
    @objc private func handleVibe() { onToggleFullscreenVibe?() }
    @objc private func handleReconnect() { onForceReconnect?() }
    @objc private func handleModeLyricsOnly() { onDisplayModeSelected?("LyricsOnly") }
    @objc private func handleModeSideBySide() { onDisplayModeSelected?("AlbumAndLyrics") }
    @objc private func handleModeAlbumOnly() { onDisplayModeSelected?("AlbumOnly") }
    @objc private func handleBgTransparent() { onBackgroundStyleSelected?("Transparent") }
    @objc private func handleBgGlass() { onBackgroundStyleSelected?("Glass") }
    @objc private func handleAnimFluidWave() { onAnimationStyleSelected?("Fluid Wave") }
    @objc private func handleAnimMoonlight() { onAnimationStyleSelected?(AppSettings.moonlightBloomStyle) }
    @objc private func handleWidgetFisheye() { onWidgetFisheyeToggled?() }
    @objc private func handleBrowserClock() { onBrowserMediaBehaviorSelected?(.showClock) }
    @objc private func handleBrowserLyrics() { onBrowserMediaBehaviorSelected?(.youTubeLyricsWithClockFallback) }
    @objc private func handleBrowserPlayer() { onBrowserMediaBehaviorSelected?(.alwaysShowPlayer) }

    @objc private func handleVibeMonitorSelected(_ sender: NSMenuItem) {
        if let dev = sender.representedObject as? String {
            onVibeMonitorSelected?(dev)
        }
    }

    @objc private func handlePresetSelected(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String {
            onPresetSelected?(name)
        }
    }

    @objc private func handleOpenRepository() {
        if let url = URL(string: AppVersionInfo.repositoryUrl) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func handleOpenWebsite() {
        if let url = URL(string: AppVersionInfo.websiteUrl) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func handleThemeLyrics() {
        let next = themeColoredLyricsItem.state != .on
        themeColoredLyricsItem.state = next ? .on : .off
        onThemeColoredLyricsToggled?(next)
    }

    @objc private func handleTrackBanner() {
        let next = trackBannerItem.state != .on
        trackBannerItem.state = next ? .on : .off
        onTrackBannerToggled?(next)
    }

    @objc private func handleAutoHide() {
        let next = autoHideItem.state != .on
        autoHideItem.state = next ? .on : .off
        onAutoHideToggled?(next)
    }

    @objc private func handleIdleClock() {
        let next = idleClockItem.state != .on
        idleClockItem.state = next ? .on : .off
        onIdleClockToggled?(next)
    }

    @objc private func handleSubLines() {
        let next = subLinesItem.state != .on
        subLinesItem.state = next ? .on : .off
        onSubLinesToggled?(next)
    }

    @objc private func handleAudioReactive() {
        let next = audioReactiveItem.state != .on
        audioReactiveItem.state = next ? .on : .off
        onAudioReactiveGlowToggled?(next)
    }

    @objc private func handleStartAtLogin() {
        let next = startAtLoginItem.state != .on
        StartupService.setStartup(next)
        startAtLoginItem.state = StartupService.isStartupEnabled() ? .on : .off
    }

    @objc private func handleGamingMode() {
        let next = gamingModeItem.state != .on
        gamingModeItem.state = next ? .on : .off
        onGamingModeToggled?(next)
    }

    @objc private func handleFpsCap() {
        let nextEco = fpsCapItem.state != .on
        fpsCapItem.state = nextEco ? .on : .off
        onFpsCapToggled?(nextEco ? 30 : 60)
    }

    @objc private func handleStartupGuide() { onShowStartupGuide?() }
    @objc private func handleWhatsNew() { onShowWhatsNew?() }
    @objc private func handleShowAbout() { onShowAbout?() }
    @objc private func handleCheckUpdates() { onCheckForUpdates?() }
    @objc private func handleResetPos() { onResetPosition?() }
    @objc private func handleReportBug() { onReportBug?() }

    @objc private func handleOpenFolder() {
        NSWorkspace.shared.open(AppPaths.baseDirectory)
    }

    @objc private func handleClearCache() { onClearLyricsCache?() }
    @objc private func handleQuit() { onQuit?() }
}
