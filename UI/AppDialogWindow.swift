import AppKit
import QuartzCore

enum AppDialogGlyph {
    case check
    case info
}

/// Small obsidian-and-chrome themed status dialog used in place of stock macOS alerts.
final class AppDialogWindow: NSWindow {
    private let secondaryAction: (() -> Void)?
    private let tertiaryAction: (() -> Void)?

    init(
        glyph: AppDialogGlyph,
        headline: String,
        message: String,
        secondaryText: String? = nil,
        secondaryAction: (() -> Void)? = nil,
        tertiaryText: String? = nil,
        tertiaryAction: (() -> Void)? = nil
    ) {
        self.secondaryAction = secondaryAction
        self.tertiaryAction = tertiaryAction

        let size = tertiaryText != nil ? NSSize(width: 472, height: 236) : NSSize(width: 420, height: 220)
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
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false

        buildUI(size: size, glyph: glyph, headline: headline, message: message, secondaryText: secondaryText, tertiaryText: tertiaryText)
    }

    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 || event.keyCode == 36 { close() }
        else { super.keyDown(with: event) }
    }

    private func buildUI(size: NSSize, glyph: AppDialogGlyph, headline: String, message: String, secondaryText: String?, tertiaryText: String?) {
        let root = FlippedView(frame: NSRect(origin: .zero, size: size))
        root.wantsLayer = true
        contentView = root

        let card = FlippedView(frame: CGRect(x: 16, y: 16, width: size.width - 32, height: size.height - 32))
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor(srgbRed: 0x07 / 255.0, green: 0x08 / 255.0, blue: 0x0B / 255.0, alpha: 0.97).cgColor
        card.layer?.cornerRadius = 20
        card.layer?.borderWidth = 1.0
        card.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.75
        card.layer?.shadowRadius = 20
        root.addSubview(card)

        let w = card.bounds.width

        let iconWrap = NSView(frame: CGRect(x: 24, y: 24, width: 32, height: 32))
        iconWrap.wantsLayer = true
        iconWrap.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
        iconWrap.layer?.cornerRadius = 16
        iconWrap.layer?.borderWidth = 1
        iconWrap.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor

        let symName = glyph == .check ? "checkmark" : "info"
        let iv = NSImageView(frame: CGRect(x: 8, y: 8, width: 16, height: 16))
        iv.image = NSImage(systemSymbolName: symName, accessibilityDescription: nil)?.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: 12, weight: .bold)
        )
        iv.contentTintColor = NSColor(srgbRed: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF5 / 255.0, alpha: 1.0)
        iconWrap.addSubview(iv)
        card.addSubview(iconWrap)

        let headLabel = NSTextField(wrappingLabelWithString: headline)
        headLabel.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        headLabel.textColor = NSColor(srgbRed: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF5 / 255.0, alpha: 1.0)
        headLabel.frame = CGRect(x: 68, y: 24, width: w - 92, height: 24)
        card.addSubview(headLabel)

        let msgLabel = NSTextField(wrappingLabelWithString: message)
        msgLabel.font = NSFont.systemFont(ofSize: 12)
        msgLabel.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        msgLabel.frame = CGRect(x: 68, y: 52, width: w - 92, height: card.bounds.height - 116)
        card.addSubview(msgLabel)

        let btnY = card.bounds.height - 54
        let doneWidth: CGFloat = tertiaryText != nil ? 86 : 110
        let doneBtn = NSButton(frame: CGRect(x: w - 24 - doneWidth, y: btnY, width: doneWidth, height: 34))
        doneBtn.isBordered = false; doneBtn.wantsLayer = true
        let grad = CAGradientLayer()
        grad.frame = doneBtn.bounds
        grad.colors = [
            NSColor.white.cgColor,
            NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0).cgColor,
            NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0).cgColor
        ]
        grad.cornerRadius = 17
        doneBtn.layer?.addSublayer(grad)
        doneBtn.layer?.cornerRadius = 17
        doneBtn.attributedTitle = NSAttributedString(
            string: "Done",
            attributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: NSColor(srgbRed: 0x07 / 255.0, green: 0x08 / 255.0, blue: 0x0B / 255.0, alpha: 1.0)]
        )
        doneBtn.target = self; doneBtn.action = #selector(onDone)
        card.addSubview(doneBtn)

        var nextRight = doneBtn.frame.minX
        if let secText = secondaryText {
            let secW: CGFloat = tertiaryText != nil ? 124 : 132
            let secBtn = NSButton(frame: CGRect(x: nextRight - 10 - secW, y: btnY, width: secW, height: 34))
            secBtn.isBordered = false; secBtn.wantsLayer = true
            secBtn.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
            secBtn.layer?.borderWidth = 1
            secBtn.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
            secBtn.layer?.cornerRadius = 17
            secBtn.attributedTitle = NSAttributedString(
                string: secText,
                attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0)]
            )
            secBtn.target = self; secBtn.action = #selector(onSecondary)
            card.addSubview(secBtn)
            nextRight = secBtn.frame.minX
        }
        if let terText = tertiaryText {
            let terW: CGFloat = 124
            let terBtn = NSButton(frame: CGRect(x: nextRight - 10 - terW, y: btnY, width: terW, height: 34))
            terBtn.isBordered = false; terBtn.wantsLayer = true
            terBtn.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
            terBtn.layer?.borderWidth = 1
            terBtn.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
            terBtn.layer?.cornerRadius = 17
            terBtn.attributedTitle = NSAttributedString(
                string: terText,
                attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0)]
            )
            terBtn.target = self; terBtn.action = #selector(onTertiary)
            card.addSubview(terBtn)
        }
    }

    @objc private func onSecondary() {
        close()
        secondaryAction?()
    }

    @objc private func onTertiary() {
        close()
        tertiaryAction?()
    }

    @objc private func onDone() {
        close()
    }
}
