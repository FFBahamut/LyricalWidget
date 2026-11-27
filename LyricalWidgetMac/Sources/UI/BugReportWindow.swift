import AppKit

final class BugReportWindow: NSWindow {
    private let settings: AppSettings
    private let currentTrack: TrackInfo
    private let hasSyncedLyrics: Bool

    private let descriptionTextView = NSTextView()
    private let copyButton = NSButton()

    init(settings: AppSettings, currentTrack: TrackInfo, hasSyncedLyrics: Bool) {
        self.settings = settings
        self.currentTrack = currentTrack
        self.hasSyncedLyrics = hasSyncedLyrics

        let size = NSSize(width: 540, height: 420)
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(x: screenFrame.midX - size.width * 0.5, y: screenFrame.midY - size.height * 0.5)

        super.init(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false

        buildUI(size: size)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { close() }
        else { super.keyDown(with: event) }
    }

    private func buildUI(size: NSSize) {
        let root = FlippedView(frame: NSRect(origin: .zero, size: size))
        root.wantsLayer = true
        contentView = root

        let card = FlippedView(frame: CGRect(x: 16, y: 16, width: size.width - 32, height: size.height - 32))
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor(srgbRed: 0x0B / 255.0, green: 0x0E / 255.0, blue: 0x14 / 255.0, alpha: 0.94).cgColor
        card.layer?.cornerRadius = 22
        card.layer?.borderWidth = 1.0
        card.layer?.borderColor = NSColor(srgbRed: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0, alpha: 0.35).cgColor
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.75
        card.layer?.shadowRadius = 20
        root.addSubview(card)

        let w = card.bounds.width

        let title = NSTextField(labelWithString: "Report an Issue")
        title.font = NSFont.systemFont(ofSize: 17, weight: .bold)
        title.textColor = NSColor(srgbRed: 0xF8 / 255.0, green: 0xFA / 255.0, blue: 0xFC / 255.0, alpha: 1.0)
        title.frame = CGRect(x: 24, y: 20, width: 160, height: 22)
        card.addSubview(title)

        let sub = NSTextField(labelWithString: "Report bugs & feature requests on GitHub: github.com/9headache/LyricalWidget")
        sub.font = NSFont.systemFont(ofSize: 11)
        sub.textColor = NSColor(srgbRed: 0x94 / 255.0, green: 0xA3 / 255.0, blue: 0xB8 / 255.0, alpha: 1.0)
        sub.frame = CGRect(x: 24, y: 44, width: w - 80, height: 16)
        card.addSubview(sub)

        let closeBtn = NSButton(frame: CGRect(x: w - 50, y: 20, width: 28, height: 28))
        closeBtn.isBordered = false; closeBtn.wantsLayer = true
        closeBtn.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        closeBtn.layer?.cornerRadius = 14
        closeBtn.title = "✕"
        closeBtn.target = self; closeBtn.action = #selector(onClose)
        card.addSubview(closeBtn)

        let descHeader = NSTextField(labelWithString: "DESCRIBE WHAT HAPPENED")
        descHeader.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        descHeader.textColor = NSColor(srgbRed: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0, alpha: 1.0)
        descHeader.frame = CGRect(x: 24, y: 76, width: 250, height: 14)
        card.addSubview(descHeader)

        let descScroll = NSScrollView(frame: CGRect(x: 24, y: 96, width: w - 48, height: 90))
        descScroll.wantsLayer = true
        descScroll.layer?.cornerRadius = 8
        descScroll.layer?.borderWidth = 1
        descScroll.layer?.borderColor = NSColor(srgbRed: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0, alpha: 0.25).cgColor
        descScroll.drawsBackground = true
        descScroll.backgroundColor = NSColor(srgbRed: 0x16 / 255.0, green: 0x19 / 255.0, blue: 0x24 / 255.0, alpha: 1.0)
        descriptionTextView.frame = CGRect(x: 0, y: 0, width: w - 48, height: 90)
        descriptionTextView.backgroundColor = NSColor(srgbRed: 0x16 / 255.0, green: 0x19 / 255.0, blue: 0x24 / 255.0, alpha: 1.0)
        descriptionTextView.textColor = .white
        descriptionTextView.insertionPointColor = NSColor(srgbRed: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0, alpha: 1.0)
        descriptionTextView.font = NSFont.systemFont(ofSize: 12)
        descriptionTextView.textContainerInset = NSSize(width: 8, height: 8)
        descScroll.documentView = descriptionTextView
        card.addSubview(descScroll)

        let diagHeader = NSTextField(labelWithString: "ATTACHED DIAGNOSTICS (READ-ONLY)")
        diagHeader.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        diagHeader.textColor = NSColor(srgbRed: 0x94 / 255.0, green: 0xA3 / 255.0, blue: 0xB8 / 255.0, alpha: 1.0)
        diagHeader.frame = CGRect(x: 24, y: 198, width: 280, height: 14)
        card.addSubview(diagHeader)

        let diagScroll = NSScrollView(frame: CGRect(x: 24, y: 218, width: w - 48, height: 105))
        diagScroll.wantsLayer = true
        diagScroll.layer?.cornerRadius = 8
        diagScroll.layer?.borderWidth = 1
        diagScroll.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        diagScroll.backgroundColor = NSColor(srgbRed: 0x0F / 255.0, green: 0x11 / 255.0, blue: 0x1A / 255.0, alpha: 1.0)
        let diagTV = NSTextView(frame: CGRect(x: 0, y: 0, width: w - 48, height: 105))
        diagTV.isEditable = false
        diagTV.backgroundColor = NSColor(srgbRed: 0x0F / 255.0, green: 0x11 / 255.0, blue: 0x1A / 255.0, alpha: 1.0)
        diagTV.textColor = NSColor(srgbRed: 0xCB / 255.0, green: 0xD5 / 255.0, blue: 0xE1 / 255.0, alpha: 1.0)
        diagTV.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        diagTV.textContainerInset = NSSize(width: 8, height: 8)
        diagTV.string = buildDiagnostics()
        diagScroll.documentView = diagTV
        card.addSubview(diagScroll)

        let btnY = card.bounds.height - 52
        let openBtn = NSButton(frame: CGRect(x: 24, y: btnY, width: (w - 56) * 0.56, height: 34))
        openBtn.isBordered = false; openBtn.wantsLayer = true
        openBtn.layer?.backgroundColor = NSColor(srgbRed: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0, alpha: 0.22).cgColor
        openBtn.layer?.borderColor = NSColor(srgbRed: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0, alpha: 1.0).cgColor
        openBtn.layer?.borderWidth = 1; openBtn.layer?.cornerRadius = 10
        openBtn.attributedTitle = NSAttributedString(
            string: "Open GitHub Issues",
            attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .bold), .foregroundColor: NSColor(srgbRed: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0, alpha: 1.0)]
        )
        openBtn.target = self; openBtn.action = #selector(onOpenGitHub)
        card.addSubview(openBtn)

        copyButton.frame = CGRect(x: openBtn.frame.maxX + 8, y: btnY, width: (w - 56) * 0.44, height: 34)
        copyButton.isBordered = false; copyButton.wantsLayer = true
        copyButton.layer?.backgroundColor = NSColor(srgbRed: 0x1E / 255.0, green: 0x23 / 255.0, blue: 0x35 / 255.0, alpha: 1.0).cgColor
        copyButton.layer?.borderColor = NSColor.white.withAlphaComponent(0.2).cgColor
        copyButton.layer?.borderWidth = 1; copyButton.layer?.cornerRadius = 10
        setCopyButtonTitle("Copy Report", color: NSColor(srgbRed: 0xE2 / 255.0, green: 0xE8 / 255.0, blue: 0xF0 / 255.0, alpha: 1.0))
        copyButton.target = self; copyButton.action = #selector(onCopyReport)
        card.addSubview(copyButton)
    }

    private func setCopyButtonTitle(_ text: String, color: NSColor) {
        copyButton.attributedTitle = NSAttributedString(
            string: text,
            attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: color]
        )
    }

    private func buildDiagnostics() -> String {
        let osVer = ProcessInfo.processInfo.operatingSystemVersionString
        let trackStr = currentTrack.isValid ? "\(currentTrack.title) - \(currentTrack.artist)" : "None / No Media Detected"
        let appStr = currentTrack.sourceAppId.isEmpty ? "None" : currentTrack.sourceAppId
        return """
        App Version: \(AppVersionInfo.displayVersion) (macOS)
        OS Version:  macOS \(osVer)
        Display Mode: \(settings.displayMode) | Background: \(settings.backgroundStyle) | Motion: \(settings.animationStyle)
        Low-Shader Mode: \(settings.gamingMode ? "Enabled" : "Disabled") | FPS Cap: \(settings.fpsCap) FPS
        Current Song: \(trackStr)
        Media App:    \(appStr)
        Lyrics Sync:  \(hasSyncedLyrics ? "Synced lyrics active" : "No synced lyrics / Album mode")
        """
    }

    @objc private func onOpenGitHub() {
        if let url = URL(string: AppVersionInfo.supportUrl) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func onCopyReport() {
        let desc = descriptionTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let report = """
        Issue Report (\(AppVersionInfo.supportUrl))

        === LyricalWidget Bug Report (\(AppVersionInfo.versionTag)) ===

        --- User Description ---
        \(desc.isEmpty ? "(No additional description provided)" : desc)

        --- Diagnostic Information ---
        \(buildDiagnostics())
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        setCopyButtonTitle("Copied!", color: NSColor(srgbRed: 0x4A / 255.0, green: 0xDE / 255.0, blue: 0x80 / 255.0, alpha: 1.0))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            self?.setCopyButtonTitle("Copy Report", color: NSColor(srgbRed: 0xE2 / 255.0, green: 0xE8 / 255.0, blue: 0xF0 / 255.0, alpha: 1.0))
        }
    }

    @objc private func onClose() { close() }
}
