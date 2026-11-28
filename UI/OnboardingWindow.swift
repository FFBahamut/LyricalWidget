import AppKit
import QuartzCore

/// Compact first-launch guide adapted from v2.5.1 OnboardingWindow.
/// Either action button marks `completed = true`; closing via Esc leaves it uncompleted for next launch.
final class OnboardingWindow: NSWindow {
    private var isClosingWindow = false
    private(set) var completed = false
    private let onClosedCallback: (Bool) -> Void

    init(lockShortcut: String, closedCallback: @escaping (Bool) -> Void) {
        self.onClosedCallback = closedCallback

        let size = NSSize(width: 560, height: 500)
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(
            x: screenFrame.midX - size.width * 0.5,
            y: screenFrame.midY - size.height * 0.5
        )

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
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false

        buildUI(size: size, lockShortcut: lockShortcut)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            dismiss(markCompleted: false)
        } else {
            super.keyDown(with: event)
        }
    }

    private func buildUI(size: NSSize, lockShortcut: String) {
        let root = FlippedView(frame: NSRect(origin: .zero, size: size))
        root.wantsLayer = true
        contentView = root

        let margin: CGFloat = 16
        let cardW = size.width - margin * 2
        let cardH = size.height - margin * 2
        let card = FlippedView(frame: CGRect(x: margin, y: margin, width: cardW, height: cardH))
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor(srgbRed: 0x07 / 255.0, green: 0x08 / 255.0, blue: 0x0B / 255.0, alpha: 0.97).cgColor
        card.layer?.cornerRadius = 20
        card.layer?.borderWidth = 1.0
        card.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.75
        card.layer?.shadowRadius = 20
        card.layer?.shadowOffset = CGSize(width: 0, height: -4)
        root.addSubview(card)

        let sheen = CAGradientLayer()
        sheen.frame = CGRect(x: 24, y: 0, width: cardW - 48, height: 1.5)
        sheen.colors = [NSColor.clear.cgColor, NSColor.white.withAlphaComponent(0.35).cgColor, NSColor.clear.cgColor]
        sheen.startPoint = CGPoint(x: 0, y: 0.5)
        sheen.endPoint = CGPoint(x: 1, y: 0.5)
        card.layer?.addSublayer(sheen)

        let iconBox = NSView(frame: CGRect(x: 24, y: 22, width: 42, height: 42))
        iconBox.wantsLayer = true
        iconBox.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
        iconBox.layer?.cornerRadius = 11
        iconBox.layer?.borderWidth = 1
        iconBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        let iv = NSImageView(frame: CGRect(x: 5, y: 5, width: 32, height: 32))
        if let url = Bundle.main.url(forResource: "app_icon", withExtension: "png") {
            iv.image = NSImage(contentsOf: url)
        } else {
            iv.image = NSApp.applicationIconImage
        }
        iv.imageScaling = .scaleProportionallyUpOrDown
        iconBox.addSubview(iv)
        card.addSubview(iconBox)

        let title = makeLabel("Getting Started", size: 21, weight: .bold, color: NSColor(srgbRed: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF5 / 255.0, alpha: 1.0))
        title.frame = CGRect(x: 78, y: 19, width: 170, height: 26)
        card.addSubview(title)

        let badge = makePillBadge(text: AppVersionInfo.versionTag)
        badge.frame.origin = CGPoint(x: 246, y: 22)
        card.addSubview(badge)

        let sub = makeLabel("Unofficial macOS port • Original by \(AppVersionInfo.originalAuthor) (non-commercial)", size: 10.5, weight: .regular, color: NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0))
        sub.frame = CGRect(x: 78, y: 47, width: cardW - 102, height: 16)
        card.addSubview(sub)

        // Controls card
        let controlsBox = FlippedView(frame: CGRect(x: 24, y: 78, width: cardW - 48, height: 166))
        controlsBox.wantsLayer = true
        controlsBox.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
        controlsBox.layer?.cornerRadius = 14
        controlsBox.layer?.borderWidth = 1
        controlsBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
        card.addSubview(controlsBox)

        let secCtrl = makeLabel("CONTROLS", size: 10, weight: .bold, color: NSColor(srgbRed: 0x71 / 255.0, green: 0x71 / 255.0, blue: 0x7A / 255.0, alpha: 1.0))
        secCtrl.frame = CGRect(x: 16, y: 12, width: 200, height: 14)
        controlsBox.addSubview(secCtrl)

        let prettyLock = lockShortcut.replacingOccurrences(of: "+", with: " + ")
        let controlItems: [(String, String, String)] = [
            ("Quick Access", "Themes, layout and presets", "Appears above the widget while unlocked. The Menu Bar ♪ icon has the same options."),
            (prettyLock.isEmpty ? "⌥ + L" : prettyLock, "Lock for gaming", "Locks click-through for games. Press again or use Menu Bar to unlock and move."),
            ("⌥ + F", "Vibe Mode", "Opens the visualizer window. Cmd+Ctrl+F toggles fullscreen; Esc exits.")
        ]

        var cy: CGFloat = 32
        for item in controlItems {
            let keyPill = NSView(frame: CGRect(x: 16, y: cy, width: 92, height: 22))
            keyPill.wantsLayer = true
            keyPill.layer?.backgroundColor = NSColor(srgbRed: 0x11 / 255.0, green: 0x12 / 255.0, blue: 0x18 / 255.0, alpha: 1.0).cgColor
            keyPill.layer?.cornerRadius = 6
            keyPill.layer?.borderWidth = 1
            keyPill.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
            let kl = makeLabel(item.0, size: 10.5, weight: .semibold, color: NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0))
            kl.alignment = .center
            kl.frame = CGRect(x: 4, y: 3, width: 84, height: 16)
            keyPill.addSubview(kl)
            controlsBox.addSubview(keyPill)

            let it = makeLabel(item.1, size: 12, weight: .semibold, color: NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0))
            it.frame = CGRect(x: 118, y: cy - 1, width: controlsBox.bounds.width - 134, height: 16)
            controlsBox.addSubview(it)

            let id = makeWrappingLabel(item.2, size: 11, color: NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0))
            id.frame = CGRect(x: 118, y: cy + 15, width: controlsBox.bounds.width - 134, height: 28)
            controlsBox.addSubview(id)
            cy += 44
        }

        // Styles card
        let stylesBox = FlippedView(frame: CGRect(x: 24, y: 256, width: cardW - 48, height: 150))
        stylesBox.wantsLayer = true
        stylesBox.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
        stylesBox.layer?.cornerRadius = 14
        stylesBox.layer?.borderWidth = 1
        stylesBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
        card.addSubview(stylesBox)

        let secStyles = makeLabel("KINETIC & VIBE STYLES", size: 10, weight: .bold, color: NSColor(srgbRed: 0x71 / 255.0, green: 0x71 / 255.0, blue: 0x7A / 255.0, alpha: 1.0))
        secStyles.frame = CGRect(x: 16, y: 12, width: 200, height: 14)
        stylesBox.addSubview(secStyles)

        let grid: [(String, String)] = [
            ("Moonlight Bloom", "Glowing album-tinted words over desktop or obsidian card."),
            ("Fisheye", "Wide-angle lens over Moonlight Bloom in Vibe Mode."),
            ("Live Code", "Lyrics typed out as syntax-highlighted code."),
            ("Spotlight Fog", "One word at a time rolling through soft ambient fog."),
            ("Split Mode", "Album art beside a smooth scrolling lyric sheet."),
            ("Ambient Idle", "Pause music and Vibe Mode fades to a glowing clock.")
        ]
        let colW = (stylesBox.bounds.width - 44) * 0.5
        for (idx, entry) in grid.enumerated() {
            let col = idx % 2
            let row = idx / 2
            let gx: CGFloat = 16 + CGFloat(col) * (colW + 12)
            let gy: CGFloat = 32 + CGFloat(row) * 38
            let st = makeLabel(entry.0, size: 11.5, weight: .semibold, color: NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0))
            st.frame = CGRect(x: gx, y: gy, width: colW, height: 14)
            stylesBox.addSubview(st)
            let sd = makeWrappingLabel(entry.1, size: 10.5, color: NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0))
            sd.frame = CGRect(x: gx, y: gy + 14, width: colW, height: 22)
            stylesBox.addSubview(sd)
        }

        // Bottom credit links + action buttons
        let repoBtn = NSButton(frame: CGRect(x: 24, y: cardH - 56, width: 224, height: 20))
        repoBtn.isBordered = false
        repoBtn.attributedTitle = NSAttributedString(
            string: "github.com/9headache/LyricalWidget",
            attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0),
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ]
        )
        repoBtn.target = self
        repoBtn.action = #selector(onOpenRepoClicked)
        card.addSubview(repoBtn)

        let webBtn = NSButton(frame: CGRect(x: 24, y: cardH - 36, width: 224, height: 20))
        webBtn.isBordered = false
        webBtn.attributedTitle = NSAttributedString(
            string: "9headache.github.io/LyricalWidget",
            attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0),
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ]
        )
        webBtn.target = self
        webBtn.action = #selector(onOpenWebsiteClicked)
        card.addSubview(webBtn)

        let btnNotReq = NSButton(frame: CGRect(x: cardW - 248, y: cardH - 50, width: 102, height: 32))
        btnNotReq.isBordered = false
        btnNotReq.wantsLayer = true
        btnNotReq.layer?.backgroundColor = NSColor(srgbRed: 0x11 / 255.0, green: 0x12 / 255.0, blue: 0x18 / 255.0, alpha: 1.0).cgColor
        btnNotReq.layer?.borderWidth = 1
        btnNotReq.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        btnNotReq.layer?.cornerRadius = 16
        btnNotReq.attributedTitle = NSAttributedString(
            string: "Not required",
            attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)]
        )
        btnNotReq.target = self
        btnNotReq.action = #selector(onAnswerClicked)
        card.addSubview(btnNotReq)

        let btnGotIt = NSButton(frame: CGRect(x: cardW - 138, y: cardH - 50, width: 114, height: 32))
        btnGotIt.isBordered = false
        btnGotIt.wantsLayer = true
        let grad = CAGradientLayer()
        grad.frame = btnGotIt.bounds
        grad.colors = [
            NSColor.white.cgColor,
            NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0).cgColor
        ]
        grad.cornerRadius = 16
        btnGotIt.layer?.addSublayer(grad)
        btnGotIt.layer?.cornerRadius = 16
        btnGotIt.attributedTitle = NSAttributedString(
            string: "Got it, thanks",
            attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: NSColor(srgbRed: 0x07 / 255.0, green: 0x08 / 255.0, blue: 0x0B / 255.0, alpha: 1.0)]
        )
        btnGotIt.target = self
        btnGotIt.action = #selector(onAnswerClicked)
        card.addSubview(btnGotIt)
    }

    private func makeLabel(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
        let tf = NSTextField(labelWithString: text)
        tf.font = NSFont.systemFont(ofSize: size, weight: weight)
        tf.textColor = color
        tf.isBezeled = false; tf.drawsBackground = false; tf.isEditable = false
        return tf
    }

    private func makeWrappingLabel(_ text: String, size: CGFloat, color: NSColor) -> NSTextField {
        let tf = NSTextField(wrappingLabelWithString: text)
        tf.font = NSFont.systemFont(ofSize: size, weight: .regular)
        tf.textColor = color
        tf.isBezeled = false; tf.drawsBackground = false; tf.isEditable = false
        return tf
    }

    private func makePillBadge(text: String) -> NSView {
        let font = NSFont.systemFont(ofSize: 10.5, weight: .bold)
        let sz = (text as NSString).size(withAttributes: [.font: font])
        let w = ceil(sz.width) + 14
        let h = ceil(sz.height) + 5
        let v = NSView(frame: CGRect(x: 0, y: 0, width: w, height: h))
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        v.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        v.layer?.borderWidth = 1
        v.layer?.cornerRadius = 8
        let tf = makeLabel(text, size: 10.5, weight: .bold, color: NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0))
        tf.alignment = .center
        tf.frame = CGRect(x: 0, y: (h - sz.height) * 0.5, width: w, height: sz.height)
        v.addSubview(tf)
        return v
    }

    func present() {
        alphaValue = 0.0
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1.0
        }
    }

    @objc private func onAnswerClicked() {
        dismiss(markCompleted: true)
    }

    @objc private func onOpenRepoClicked() {
        if let url = URL(string: AppVersionInfo.repositoryUrl) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func onOpenWebsiteClicked() {
        if let url = URL(string: AppVersionInfo.websiteUrl) {
            NSWorkspace.shared.open(url)
        }
    }

    private func dismiss(markCompleted: Bool) {
        guard !isClosingWindow else { return }
        isClosingWindow = true
        completed = markCompleted
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            guard let self else { return }
            self.close()
            self.onClosedCallback(self.completed)
        })
    }
}
