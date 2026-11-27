import AppKit
import QuartzCore

final class UpdatePromptWindow: NSWindow {
    private let updateInfo: UpdateInfo

    init(updateInfo: UpdateInfo) {
        self.updateInfo = updateInfo

        let size = NSSize(width: 470, height: 348)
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

        buildUI(size: size)
    }

    override var canBecomeKey: Bool { true }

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
        card.layer?.backgroundColor = NSColor(srgbRed: 0x07 / 255.0, green: 0x08 / 255.0, blue: 0x0B / 255.0, alpha: 0.97).cgColor
        card.layer?.cornerRadius = 20
        card.layer?.borderWidth = 1.0
        card.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.75
        card.layer?.shadowRadius = 20
        root.addSubview(card)

        let w = card.bounds.width

        let micro = NSTextField(labelWithString: "UPDATE AVAILABLE")
        micro.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        micro.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        micro.frame = CGRect(x: 22, y: 18, width: 220, height: 14)
        card.addSubview(micro)

        let compare = NSTextField(labelWithString: "\(AppVersionInfo.versionTag) → \(updateInfo.tagName)")
        compare.font = NSFont.systemFont(ofSize: 16, weight: .bold)
        compare.textColor = NSColor(srgbRed: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF5 / 255.0, alpha: 1.0)
        compare.frame = CGRect(x: 22, y: 36, width: w - 80, height: 22)
        card.addSubview(compare)

        let closeBtn = NSButton(frame: CGRect(x: w - 50, y: 18, width: 28, height: 28))
        closeBtn.isBordered = false; closeBtn.wantsLayer = true
        closeBtn.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
        closeBtn.layer?.borderWidth = 1
        closeBtn.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
        closeBtn.layer?.cornerRadius = 14
        closeBtn.attributedTitle = NSAttributedString(
            string: "✕",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)]
        )
        closeBtn.target = self; closeBtn.action = #selector(onClose)
        card.addSubview(closeBtn)

        let notesLabel = NSTextField(labelWithString: "RELEASE NOTES")
        notesLabel.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        notesLabel.textColor = NSColor(srgbRed: 0x71 / 255.0, green: 0x71 / 255.0, blue: 0x7A / 255.0, alpha: 1.0)
        notesLabel.frame = CGRect(x: 22, y: 74, width: 200, height: 14)
        card.addSubview(notesLabel)

        let scroll = NSScrollView(frame: CGRect(x: 22, y: 94, width: w - 44, height: 148))
        scroll.wantsLayer = true; scroll.layer?.cornerRadius = 10
        scroll.layer?.borderWidth = 1; scroll.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
        let tv = NSTextView(frame: CGRect(x: 0, y: 0, width: w - 44, height: 148))
        tv.isEditable = false
        tv.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0)
        tv.textColor = NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0)
        tv.font = NSFont.systemFont(ofSize: 12)
        tv.textContainerInset = NSSize(width: 8, height: 8)
        tv.string = updateInfo.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "New features, bug fixes, and performance improvements."
            : updateInfo.body
        scroll.documentView = tv
        card.addSubview(scroll)

        let btnY = card.bounds.height - 54
        let openBtn = NSButton(frame: CGRect(x: 22, y: btnY, width: (w - 52) * 0.62, height: 36))
        openBtn.isBordered = false; openBtn.wantsLayer = true
        let grad = CAGradientLayer()
        grad.frame = openBtn.bounds
        grad.colors = [
            NSColor.white.cgColor,
            NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0).cgColor,
            NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0).cgColor
        ]
        grad.cornerRadius = 18
        openBtn.layer?.addSublayer(grad)
        openBtn.layer?.cornerRadius = 18
        openBtn.attributedTitle = NSAttributedString(
            string: "View & Download on GitHub",
            attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor(srgbRed: 0x07 / 255.0, green: 0x08 / 255.0, blue: 0x0B / 255.0, alpha: 1.0)]
        )
        openBtn.target = self; openBtn.action = #selector(onOpenRelease)
        card.addSubview(openBtn)

        let laterBtn = NSButton(frame: CGRect(x: openBtn.frame.maxX + 8, y: btnY, width: (w - 52) * 0.38, height: 36))
        laterBtn.isBordered = false; laterBtn.wantsLayer = true
        laterBtn.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
        laterBtn.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        laterBtn.layer?.borderWidth = 1; laterBtn.layer?.cornerRadius = 18
        laterBtn.attributedTitle = NSAttributedString(
            string: "Later",
            attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0)]
        )
        laterBtn.target = self; laterBtn.action = #selector(onClose)
        card.addSubview(laterBtn)
    }

    @objc private func onOpenRelease() {
        if let url = URL(string: updateInfo.htmlUrl) {
            NSWorkspace.shared.open(url)
        }
        close()
    }

    @objc private func onClose() { close() }
}
