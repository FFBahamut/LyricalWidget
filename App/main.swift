import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, @unchecked Sendable {
    private var settings = AppSettings()
    private let mediaService = MacMediaService()
    private let lyricsService = LyricsWaterfallService()
    private let audioBeatService = AudioBeatService()
    private let hotkeyService = HotkeyService()
    private var statusBarService: StatusBarService?
    private var mainController: MainOverlayController?
    private var welcomeWindow: WelcomeWindow?
    private var onboardingWindow: OnboardingWindow?
    private var whatsNewWindow: WhatsNewWindow?
    private var appDialogWindow: AppDialogWindow?
    private var updatePromptWindow: UpdatePromptWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard by bundle identifier
        if let bid = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bid)
            let others = running.filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                NSApp.terminate(nil)
                return
            }
        }

        // Keep process crisp in background
        ProcessInfo.processInfo.disableAutomaticTermination("Lyrics overlay active")

        settings = SettingsService.load()
        mediaService.browserBehavior = settings.browserMediaBehavior

        let statusBar = StatusBarService()
        self.statusBarService = statusBar

        let controller = MainOverlayController(
            settings: settings,
            mediaService: mediaService,
            lyricsService: lyricsService,
            audioBeatService: audioBeatService
        )
        controller.statusBarService = statusBar
        controller.hotkeyService = hotkeyService
        self.mainController = controller

        wireStatusBar(statusBar, controller: controller)
        wireHotkeys(controller: controller)
        hotkeyService.registerAll()
        statusBar.updateLockShortcutText(hotkeyService.lockShortcutDisplay)
        controller.updateLockShortcutLabel(hotkeyService.lockShortcutDisplay)

        // Show Onboarding (first run or upgrading before v2.5.1 onboarding) or Quick Splash (1.6s)
        if !settings.hasCompletedOnboarding {
            let returningUser = settings.hasSeenWelcome
            controller.setOnboardingActive(true)
            let onboarding = OnboardingWindow(lockShortcut: hotkeyService.lockShortcutDisplay) { [weak self] completed in
                guard let self else { return }
                if completed {
                    self.settings.hasCompletedOnboarding = true
                    self.settings.hasSeenWelcome = true
                }
                let shouldShowWhatsNew = returningUser && self.settings.lastSeenVersion != AppVersionInfo.version
                self.settings.lastSeenVersion = AppVersionInfo.version
                SettingsService.save(self.settings)
                self.onboardingWindow = nil
                self.mainController?.setOnboardingActive(false)
                self.mainController?.showAfterWelcome(centerIfNeeded: !self.settings.hasCustomPosition)

                if shouldShowWhatsNew {
                    let win = WhatsNewWindow()
                    self.whatsNewWindow = win
                    NSApp.activate(ignoringOtherApps: true)
                    win.makeKeyAndOrderFront(nil)
                }
            }
            self.onboardingWindow = onboarding
            onboarding.present()
        } else {
            let shouldShowWhatsNew = settings.lastSeenVersion != AppVersionInfo.version
            let welcome = WelcomeWindow(isFirstBoot: false, isReplay: false) { [weak self] in
                guard let self else { return }
                if self.settings.lastSeenVersion != AppVersionInfo.version {
                    self.settings.lastSeenVersion = AppVersionInfo.version
                }
                SettingsService.save(self.settings)
                self.welcomeWindow = nil
                self.mainController?.showAfterWelcome(centerIfNeeded: false)

                if shouldShowWhatsNew {
                    let win = WhatsNewWindow()
                    self.whatsNewWindow = win
                    NSApp.activate(ignoringOtherApps: true)
                    win.makeKeyAndOrderFront(nil)
                }
            }
            self.welcomeWindow = welcome
            welcome.presentWithAnimation()
        }

        mediaService.initialize()
        audioBeatService.updateState(
            isPlaying: mediaService.isPlaying,
            isGamingMode: settings.gamingMode,
            isAudioReactiveEnabled: settings.audioReactiveGlow
        )

        // Non-blocking background update check 5s after launch
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            let res = await UpdateService.checkForUpdate()
            if let upd = res.update {
                DispatchQueue.main.async {
                    guard let self else { return }
                    let win = UpdatePromptWindow(updateInfo: upd)
                    self.updatePromptWindow = win
                    win.orderFrontRegardless()
                }
            }
        }
    }

    private func wireStatusBar(_ sb: StatusBarService, controller: MainOverlayController) {
        sb.updateDisplayModeState(settings.displayMode)
        sb.updateBackgroundStyleState(settings.backgroundStyle)
        sb.updateAnimationStyleState(settings.animationStyle)
        sb.updateWidgetFisheyeState(settings.widgetFisheyeEnabled, isMoonlight: settings.isMoonlightBloom)
        sb.updateBrowserMediaState(settings.browserMediaBehavior)
        sb.updateThemeColoredLyricsState(settings.themeColoredLyrics)
        sb.updateAutoHideState(settings.autoHideWhenPaused)
        sb.updateIdleClockState(settings.showIdleClock)
        sb.updateSubLinesState(settings.showSubLines)
        sb.updateAudioReactiveGlowState(settings.audioReactiveGlow)
        sb.updateTrackBannerState(settings.showTrackSwitchBanner)
        sb.updateGamingModeState(settings.gamingMode)
        sb.updateFpsCapState(settings.fpsCap)
        sb.updateVisibilityState(!settings.isHidden)
        sb.updateLockState(settings.isLocked)

        sb.onToggleLock = { [weak controller] in controller?.toggleLock() }
        sb.onToggleVisibility = { [weak controller] in controller?.toggleVisibility() }
        sb.onToggleFullscreenVibe = { [weak controller] in controller?.toggleFullscreenVibe() }
        sb.onForceReconnect = { [weak controller] in controller?.forceRefreshAndReconnect() }
        sb.onDisplayModeSelected = { [weak controller] m in controller?.setDisplayMode(m) }
        sb.onBackgroundStyleSelected = { [weak controller] bg in controller?.setBackgroundStyle(bg) }
        sb.onAnimationStyleSelected = { [weak controller] style in controller?.setAnimationStyle(style) }
        sb.onWidgetFisheyeToggled = { [weak controller] in controller?.toggleWidgetFisheye() }
        sb.onBrowserMediaBehaviorSelected = { [weak controller] behavior in controller?.setBrowserMediaBehavior(behavior) }
        sb.onVibeMonitorSelected = { [weak controller] dev in controller?.setPreferredVibeMonitor(dev) }
        sb.onPresetSelected = { [weak controller] name in controller?.loadPreset(name) }
        controller.refreshVibeMonitors()
        controller.refreshPresetsUI()
        sb.onThemeColoredLyricsToggled = { [weak controller] e in controller?.setThemeColoredLyrics(e) }
        sb.onAutoHideToggled = { [weak self, weak controller] e in
            self?.settings.autoHideWhenPaused = e
            SettingsService.save(self?.settings ?? AppSettings())
            controller?.toggleVisibilityIfAutoHideNeeded()
        }
        sb.onIdleClockToggled = { [weak self, weak controller] e in
            self?.settings.showIdleClock = e
            SettingsService.save(self?.settings ?? AppSettings())
            controller?.toggleVisibilityIfAutoHideNeeded()
        }
        sb.onSubLinesToggled = { [weak self, weak controller] e in
            self?.settings.showSubLines = e
            SettingsService.save(self?.settings ?? AppSettings())
            controller?.refreshLyricsAfterSublineToggle()
        }
        sb.onAudioReactiveGlowToggled = { [weak controller] e in controller?.setAudioReactiveGlow(e) }
        sb.onTrackBannerToggled = { [weak self] e in
            self?.settings.showTrackSwitchBanner = e
            if let s = self?.settings { SettingsService.save(s) }
        }
        sb.onGamingModeToggled = { [weak controller] e in controller?.applyGamingMode(e) }
        sb.onFpsCapToggled = { [weak controller] fps in controller?.setFpsCap(fps) }
        sb.onShowStartupGuide = { [weak self] in
            let guide = WelcomeWindow(isFirstBoot: true, isReplay: true)
            self?.welcomeWindow = guide
            guide.presentWithAnimation()
        }
        sb.onShowWhatsNew = { [weak self] in
            let win = WhatsNewWindow()
            self?.whatsNewWindow = win
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
        }
        sb.onShowAbout = { [weak self] in
            let dlg = AppDialogWindow(
                glyph: .info,
                headline: "LyricalWidget \(AppVersionInfo.versionTag) (Unofficial macOS Port)",
                message: "Native Swift / AppKit macOS port of LyricalWidget.\nOriginal Windows app by \(AppVersionInfo.originalAuthor).\nRepo: \(AppVersionInfo.repositoryUrl)\nWebsite: \(AppVersionInfo.websiteUrl)\nShared for personal & non-commercial use only (see LICENSE).",
                secondaryText: "Project Website",
                secondaryAction: {
                    if let url = URL(string: AppVersionInfo.websiteUrl) {
                        NSWorkspace.shared.open(url)
                    }
                },
                tertiaryText: "Original GitHub",
                tertiaryAction: {
                    if let url = URL(string: AppVersionInfo.repositoryUrl) {
                        NSWorkspace.shared.open(url)
                    }
                }
            )
            self?.appDialogWindow = dlg
            NSApp.activate(ignoringOtherApps: true)
            dlg.makeKeyAndOrderFront(nil)
        }
        sb.onCheckForUpdates = { [weak self] in
            Task {
                let res = await UpdateService.checkForUpdate()
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if let upd = res.update {
                        let win = UpdatePromptWindow(updateInfo: upd)
                        self.updatePromptWindow = win
                        NSApp.activate(ignoringOtherApps: true)
                        win.makeKeyAndOrderFront(nil)
                    } else if res.isUpToDate {
                        let dlg = AppDialogWindow(
                            glyph: .check,
                            headline: "You're up to date",
                            message: "LyricalWidget \(AppVersionInfo.version) is the newest version."
                        )
                        self.appDialogWindow = dlg
                        NSApp.activate(ignoringOtherApps: true)
                        dlg.makeKeyAndOrderFront(nil)
                    } else {
                        let dlg = AppDialogWindow(
                            glyph: .info,
                            headline: "Update check unavailable",
                            message: res.errorMessage ?? "Could not check for updates right now."
                        )
                        self.appDialogWindow = dlg
                        NSApp.activate(ignoringOtherApps: true)
                        dlg.makeKeyAndOrderFront(nil)
                    }
                }
            }
        }
        sb.onResetPosition = { [weak controller] in controller?.resetOverlayPosition() }
        sb.onReportBug = {
            if let url = URL(string: AppVersionInfo.supportUrl) {
                NSWorkspace.shared.open(url)
            }
        }
        sb.onClearLyricsCache = { [weak self] in
            self?.lyricsService.clearCache()
        }
        sb.onQuit = {
            NSApp.terminate(nil)
        }
    }

    private func wireHotkeys(controller: MainOverlayController) {
        hotkeyService.onLockToggle = { [weak controller] in controller?.toggleLock() }
        hotkeyService.onHideToggle = { [weak controller] in controller?.toggleVisibility() }
        hotkeyService.onNudgeBack = { [weak controller] in controller?.nudgeSongOffset(-100) }
        hotkeyService.onNudgeForward = { [weak controller] in controller?.nudgeSongOffset(100) }
        hotkeyService.onVibeToggle = { [weak controller] in controller?.toggleFullscreenVibe() }
        hotkeyService.onReconnect = { [weak controller] in controller?.forceRefreshAndReconnect() }
        hotkeyService.onMediaShortcutHoldChanged = { [weak controller] holding in
            controller?.handleMediaShortcutHold(holding)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let controller = mainController {
            if controller.isOverlayLocked {
                controller.applyLockState(false)
            }
            if controller.isOverlayHidden {
                controller.toggleVisibility()
            }
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyService.unregisterAll()
        mainController?.cleanupAndClose()
        audioBeatService.dispose()
        mediaService.dispose()
    }
}



let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
