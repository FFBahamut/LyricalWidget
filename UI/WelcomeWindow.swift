import AppKit
import QuartzCore

final class WelcomeWindow: NSWindow {
    private let isFirstBoot: Bool
    private let isReplay: Bool
    private let onClosedCallback: (() -> Void)?
    private var isClosingWindow = false

    private let cardView = NSView()

    init(isFirstBoot: Bool, isReplay: Bool = false, closedCallback: (() -> Void)? = nil) {
        self.isFirstBoot = isFirstBoot
        self.isReplay = isReplay
        self.onClosedCallback = closedCallback

        let size: NSSize = (!isFirstBoot && !isReplay)
            ? NSSize(width: 440, height: 96)
            : NSSize(width: 590, height: 502)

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
        isReleasedWhenClosed = false

        if !isFirstBoot && !isReplay {
            ignoresMouseEvents = true
        } else {
            isMovableByWindowBackground = true
        }

        buildUI(size: size)
    }

    override var canBecomeKey: Bool { isFirstBoot || isReplay }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            closeWithAnimation()
        } else {
            super.keyDown(with: event)
        }
    }

    private func buildUI(size: NSSize) {
        let root = FlippedView(frame: NSRect(origin: .zero, size: size))
        root.wantsLayer = true
        contentView = root

        let margin: CGFloat = 16
        let cardFrame = NSRect(x: margin, y: margin, width: size.width - margin * 2, height: size.height - margin * 2)
        cardView.frame = cardFrame
        cardView.wantsLayer = true
        cardView.layer?.backgroundColor = NSColor(srgbRed: 0x07 / 255.0, green: 0x08 / 255.0, blue: 0x0B / 255.0, alpha: 0.96).cgColor
        cardView.layer?.cornerRadius = 22
        cardView.layer?.borderWidth = 1.0
        cardView.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        cardView.layer?.shadowColor = NSColor.black.cgColor
        cardView.layer?.shadowOpacity = 0.75
        cardView.layer?.shadowRadius = 20
        cardView.layer?.shadowOffset = CGSize(width: 0, height: -4)
        root.addSubview(cardView)

        let cardFlipped = FlippedView(frame: CGRect(origin: .zero, size: cardFrame.size))
        cardFlipped.wantsLayer = true
        cardView.addSubview(cardFlipped)

        let sheen = CAGradientLayer()
        sheen.frame = CGRect(x: 24, y: 0, width: cardFrame.width - 48, height: 1.5)
        sheen.colors = [
            NSColor.clear.cgColor,
            NSColor.white.withAlphaComponent(0.35).cgColor,
            NSColor.clear.cgColor
        ]
        sheen.startPoint = CGPoint(x: 0, y: 0.5)
        sheen.endPoint = CGPoint(x: 1, y: 0.5)
        cardFlipped.layer?.addSublayer(sheen)

        if !isFirstBoot && !isReplay {
            buildQuickSplash(in: cardFlipped)
        } else {
            buildFullGuide(in: cardFlipped)
        }
    }

    private func loadAppIconImage() -> NSImage? {
        if let url = Bundle.main.url(forResource: "app_icon", withExtension: "png") {
            return NSImage(contentsOf: url)
        }
        return NSApp.applicationIconImage
    }

    private func buildQuickSplash(in parent: FlippedView) {
        let iconBox = NSView(frame: CGRect(x: 16, y: 16, width: 32, height: 32))
        iconBox.wantsLayer = true
        iconBox.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
        iconBox.layer?.cornerRadius = 8
        iconBox.layer?.borderWidth = 1
        iconBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        let iv = NSImageView(frame: CGRect(x: 3, y: 3, width: 26, height: 26))
        iv.image = loadAppIconImage()
        iv.imageScaling = .scaleProportionallyUpOrDown
        iconBox.addSubview(iv)
        parent.addSubview(iconBox)

        let title = makeLabel("LyricalWidget", size: 14.5, weight: .bold, color: NSColor(srgbRed: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF5 / 255.0, alpha: 1.0))
        title.frame = CGRect(x: 60, y: 14, width: 120, height: 20)
        parent.addSubview(title)

        let badge = makeVersionBadge(text: AppVersionInfo.versionTag, compact: true)
        badge.frame.origin = CGPoint(x: 168, y: 15)
        parent.addSubview(badge)

        let sub = makeLabel("Unofficial macOS port • Original by \(AppVersionInfo.originalAuthor)", size: 10.5, weight: .regular, color: NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0))
        sub.frame = CGRect(x: 60, y: 36, width: 336, height: 15)
        parent.addSubview(sub)
    }

    private func buildFullGuide(in parent: FlippedView) {
        let w = parent.bounds.width

        let iconBox = NSView(frame: CGRect(x: 24, y: 20, width: 38, height: 38))
        iconBox.wantsLayer = true
        iconBox.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
        iconBox.layer?.cornerRadius = 10
        iconBox.layer?.borderWidth = 1
        iconBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        let iv = NSImageView(frame: CGRect(x: 4, y: 4, width: 30, height: 30))
        iv.image = loadAppIconImage()
        iv.imageScaling = .scaleProportionallyUpOrDown
        iconBox.addSubview(iv)
        parent.addSubview(iconBox)

        let title = makeLabel("LyricalWidget", size: 19, weight: .bold, color: NSColor(srgbRed: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF5 / 255.0, alpha: 1.0))
        title.frame = CGRect(x: 76, y: 18, width: 135, height: 24)
        parent.addSubview(title)

        let badge = makeVersionBadge(text: "\(AppVersionInfo.versionTag) • Moonlight Bloom", compact: false)
        badge.frame.origin = CGPoint(x: 214, y: 21)
        parent.addSubview(badge)

        let author = makeLabel("Unofficial macOS port • Original Windows app by \(AppVersionInfo.originalAuthor) • Non-commercial", size: 10.5, weight: .regular, color: NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0))
        author.frame = CGRect(x: 76, y: 42, width: w - 134, height: 15)
        parent.addSubview(author)

        let repoLink = NSButton(frame: CGRect(x: 76, y: 58, width: 205, height: 17))
        repoLink.isBordered = false
        repoLink.attributedTitle = NSAttributedString(
            string: "github.com/9headache/LyricalWidget",
            attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0),
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ]
        )
        repoLink.target = self
        repoLink.action = #selector(onOpenRepositoryClicked)
        parent.addSubview(repoLink)

        let webLink = NSButton(frame: CGRect(x: 288, y: 58, width: 205, height: 17))
        webLink.isBordered = false
        webLink.attributedTitle = NSAttributedString(
            string: "9headache.github.io/LyricalWidget",
            attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0),
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ]
        )
        webLink.target = self
        webLink.action = #selector(onOpenWebsiteClicked)
        parent.addSubview(webLink)

        let closeBtn = NSButton(frame: CGRect(x: w - 52, y: 20, width: 28, height: 28))
        closeBtn.isBordered = false
        closeBtn.wantsLayer = true
        closeBtn.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
        closeBtn.layer?.borderWidth = 1
        closeBtn.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
        closeBtn.layer?.cornerRadius = 14
        closeBtn.attributedTitle = NSAttributedString(
            string: "✕",
            attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)]
        )
        closeBtn.target = self
        closeBtn.action = #selector(onCloseClicked)
        parent.addSubview(closeBtn)

        let sep = NSView(frame: CGRect(x: 24, y: 82, width: w - 48, height: 1))
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        parent.addSubview(sep)

        let section = makeLabel("QUICK START & MACOS TIPS", size: 10, weight: .bold, color: NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0))
        section.frame = CGRect(x: 26, y: 95, width: 300, height: 15)
        parent.addSubview(section)

        let keyCol = NSColor(srgbRed: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF5 / 255.0, alpha: 1.0)
        let bgCol = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0)
        let bdCol = NSColor.white.withAlphaComponent(0.14)

        let tips: [(key: String, bold: String, desc: String)] = [
            ("⌥ + L", "Unlock overlay", " — drag anywhere, resize album art & toggle Midnight Bloom"),
            ("⌥ + H", "Instant hide / show", " — toggle overlay visibility on the fly"),
            ("⌥ + F", "Vibe Mode", " — Moonlight Bloom, Fisheye, LiveCode, SpotlightFog & Split (K)"),
            ("⌥ + [ / ]", "Nudge lyrics sync", " — shift timing live (+/- 100ms, saved per song)"),
            ("Media Sync", "Spotify, Apple Music & Browsers", " — customizable browser behavior & Ambient Idle clock"),
            ("Menu Bar", "Click ♪ icon in Menu Bar", " — display selector, themes, updates & What's New")
        ]

        var curY: CGFloat = 118
        for tip in tips {
            let pill = NSView(frame: CGRect(x: 24, y: curY, width: 96, height: 24))
            pill.wantsLayer = true
            pill.layer?.backgroundColor = bgCol.cgColor
            pill.layer?.borderColor = bdCol.cgColor
            pill.layer?.borderWidth = 1
            pill.layer?.cornerRadius = 7

            let kLabel = makeLabel(tip.key, size: 11, weight: .bold, color: keyCol)
            kLabel.alignment = .center
            kLabel.frame = CGRect(x: 4, y: 4, width: 88, height: 16)
            pill.addSubview(kLabel)
            parent.addSubview(pill)

            let attr = NSMutableAttributedString(
                string: tip.bold,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                    .foregroundColor: NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0)
                ]
            )
            attr.append(NSAttributedString(
                string: tip.desc,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                    .foregroundColor: NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
                ]
            ))
            let descLabel = NSTextField(wrappingLabelWithString: "")
            descLabel.attributedStringValue = attr
            descLabel.isEditable = false; descLabel.isSelectable = false; descLabel.isBezeled = false; descLabel.drawsBackground = false
            descLabel.frame = CGRect(x: 132, y: curY + 2, width: w - 156, height: 34)
            parent.addSubview(descLabel)

            curY += tip.key == "⌥ + F" ? 44 : 40
        }

        let startBtn = NSButton(frame: CGRect(x: (w - 280) * 0.5, y: parent.bounds.height - 58, width: 152, height: 36))
        startBtn.isBordered = false
        startBtn.wantsLayer = true
        let grad = CAGradientLayer()
        grad.frame = startBtn.bounds
        grad.colors = [
            NSColor.white.cgColor,
            NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0).cgColor,
            NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0).cgColor
        ]
        grad.startPoint = CGPoint(x: 0.5, y: 0)
        grad.endPoint = CGPoint(x: 0.5, y: 1)
        grad.cornerRadius = 18
        startBtn.layer?.addSublayer(grad)
        startBtn.layer?.cornerRadius = 18
        startBtn.attributedTitle = NSAttributedString(
            string: "Start Listening",
            attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                .foregroundColor: NSColor(srgbRed: 0x07 / 255.0, green: 0x08 / 255.0, blue: 0x0B / 255.0, alpha: 1.0)
            ]
        )
        startBtn.target = self
        startBtn.action = #selector(onCloseClicked)
        parent.addSubview(startBtn)

        let hint = makeLabel("Press Esc or ✕ to close", size: 10.5, weight: .regular, color: NSColor(srgbRed: 0x71 / 255.0, green: 0x71 / 255.0, blue: 0x7A / 255.0, alpha: 1.0))
        hint.frame = CGRect(x: startBtn.frame.maxX + 14, y: parent.bounds.height - 47, width: 150, height: 16)
        parent.addSubview(hint)
    }

    private func makeLabel(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
        let tf = NSTextField(labelWithString: text)
        tf.font = NSFont.systemFont(ofSize: size, weight: weight)
        tf.textColor = color
        tf.isBezeled = false
        tf.drawsBackground = false
        tf.isEditable = false
        return tf
    }

    private func makeVersionBadge(text: String, compact: Bool) -> NSView {
        let font = NSFont.systemFont(ofSize: compact ? 9.5 : 10.5, weight: .bold)
        let sz = (text as NSString).size(withAttributes: [.font: font])
        let w = ceil(sz.width) + 14
        let h = ceil(sz.height) + (compact ? 4 : 6)
        let v = NSView(frame: CGRect(x: 0, y: 0, width: w, height: h))
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        v.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        v.layer?.borderWidth = 1
        v.layer?.cornerRadius = compact ? 6 : 8

        let tf = makeLabel(text, size: compact ? 9.5 : 10.5, weight: .bold, color: NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0))
        tf.alignment = .center
        tf.frame = CGRect(x: 0, y: (h - sz.height) * 0.5, width: w, height: sz.height)
        v.addSubview(tf)
        return v
    }

    func presentWithAnimation() {
        alphaValue = 0.0
        orderFrontRegardless()
        if isFirstBoot || isReplay {
            NSApp.activate(ignoringOtherApps: true)
            makeKeyAndOrderFront(nil)
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = (!isFirstBoot && !isReplay) ? 0.26 : 0.36
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1.0
        }

        if !isFirstBoot && !isReplay {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                self?.closeWithAnimation()
            }
        }
    }

    @objc private func onCloseClicked() {
        closeWithAnimation()
    }

    @objc private func onOpenRepositoryClicked() {
        if let url = URL(string: AppVersionInfo.repositoryUrl) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func onOpenWebsiteClicked() {
        if let url = URL(string: AppVersionInfo.websiteUrl) {
            NSWorkspace.shared.open(url)
        }
    }

    func closeWithAnimation() {
        guard !isClosingWindow else { return }
        isClosingWindow = true

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            guard let self = self else { return }
            self.close()
            self.onClosedCallback?()
        })
    }
}
