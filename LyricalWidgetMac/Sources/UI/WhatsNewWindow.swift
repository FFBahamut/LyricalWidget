import AppKit
import QuartzCore

final class WhatsNewWindow: NSWindow {
    private let notesStack = NSStackView()
    private let loadingLabel = NSTextField(labelWithString: "Loading release notes...")
    private var fetchTask: Task<Void, Never>?

    init() {
        let size = NSSize(width: 500, height: 470)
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
        loadNotes()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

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
        card.layer?.cornerRadius = 22
        card.layer?.borderWidth = 1.0
        card.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.75
        card.layer?.shadowRadius = 20
        root.addSubview(card)

        let w = card.bounds.width

        let sheen = CAGradientLayer()
        sheen.frame = CGRect(x: 24, y: 0, width: w - 48, height: 1.5)
        sheen.colors = [NSColor.clear.cgColor, NSColor.white.withAlphaComponent(0.35).cgColor, NSColor.clear.cgColor]
        sheen.startPoint = CGPoint(x: 0, y: 0.5)
        sheen.endPoint = CGPoint(x: 1, y: 0.5)
        card.layer?.addSublayer(sheen)

        let iconBox = NSView(frame: CGRect(x: 24, y: 20, width: 34, height: 34))
        iconBox.wantsLayer = true
        iconBox.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
        iconBox.layer?.cornerRadius = 9
        iconBox.layer?.borderWidth = 1
        iconBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        let iv = NSImageView(frame: CGRect(x: 4, y: 4, width: 26, height: 26))
        if let url = Bundle.main.url(forResource: "app_icon", withExtension: "png") {
            iv.image = NSImage(contentsOf: url)
        } else {
            iv.image = NSApp.applicationIconImage
        }
        iv.imageScaling = .scaleProportionallyUpOrDown
        iconBox.addSubview(iv)
        card.addSubview(iconBox)

        let title = NSTextField(labelWithString: "What's New in \(AppVersionInfo.versionTag)")
        title.font = NSFont.systemFont(ofSize: 17, weight: .bold)
        title.textColor = NSColor(srgbRed: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF5 / 255.0, alpha: 1.0)
        title.frame = CGRect(x: 70, y: 20, width: w - 130, height: 22)
        card.addSubview(title)

        let sub = NSTextField(labelWithString: "LyricalWidget • Moonlight Bloom Edition")
        sub.font = NSFont.systemFont(ofSize: 11)
        sub.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        sub.frame = CGRect(x: 70, y: 42, width: w - 130, height: 15)
        card.addSubview(sub)

        let closeBtn = NSButton(frame: CGRect(x: w - 50, y: 20, width: 28, height: 28))
        closeBtn.isBordered = false; closeBtn.wantsLayer = true
        closeBtn.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 1.0).cgColor
        closeBtn.layer?.borderWidth = 1
        closeBtn.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
        closeBtn.layer?.cornerRadius = 14
        closeBtn.attributedTitle = NSAttributedString(
            string: "✕",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)]
        )
        closeBtn.target = self; closeBtn.action = #selector(onGotIt)
        card.addSubview(closeBtn)

        let sep = NSView(frame: CGRect(x: 24, y: 68, width: w - 48, height: 1))
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        card.addSubview(sep)

        let scroll = NSScrollView(frame: CGRect(x: 24, y: 80, width: w - 48, height: card.bounds.height - 150))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let docView = FlippedView(frame: CGRect(x: 0, y: 0, width: scroll.frame.width, height: 400))
        notesStack.orientation = .vertical
        notesStack.alignment = .leading
        notesStack.spacing = 12
        notesStack.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(notesStack)
        NSLayoutConstraint.activate([
            notesStack.topAnchor.constraint(equalTo: docView.topAnchor, constant: 4),
            notesStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            notesStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -10),
            notesStack.widthAnchor.constraint(equalTo: docView.widthAnchor, constant: -10)
        ])

        loadingLabel.font = NSFont.systemFont(ofSize: 12)
        loadingLabel.textColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        loadingLabel.frame = CGRect(x: 0, y: 8, width: scroll.frame.width - 12, height: 18)
        docView.addSubview(loadingLabel)

        scroll.documentView = docView
        card.addSubview(scroll)

        let btn = NSButton(frame: CGRect(x: (w - 136) * 0.5, y: card.bounds.height - 54, width: 136, height: 36))
        btn.isBordered = false; btn.wantsLayer = true
        let grad = CAGradientLayer()
        grad.frame = btn.bounds
        grad.colors = [
            NSColor.white.cgColor,
            NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0).cgColor,
            NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0).cgColor
        ]
        grad.cornerRadius = 18
        btn.layer?.addSublayer(grad)
        btn.layer?.cornerRadius = 18
        btn.attributedTitle = NSAttributedString(
            string: "Got it",
            attributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: NSColor(srgbRed: 0x07 / 255.0, green: 0x08 / 255.0, blue: 0x0B / 255.0, alpha: 1.0)]
        )
        btn.target = self; btn.action = #selector(onGotIt)
        card.addSubview(btn)
    }

    private func loadNotes() {
        fetchTask = Task { [weak self] in
            let notes = await ReleaseNotesService.getForCurrentVersion()
            guard !Task.isCancelled else { return }
            DispatchQueue.main.async {
                self?.displayNotes(notes)
            }
        }
    }

    private func displayNotes(_ notes: [ReleaseNote]) {
        loadingLabel.isHidden = true
        notesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let titleCol = NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0)
        let bodyCol = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
        let maxW = (notesStack.superview?.bounds.width ?? 400) - 16

        for note in notes {
            let group = NSStackView()
            group.orientation = .vertical
            group.alignment = .leading
            group.spacing = 3

            if !note.title.isEmpty {
                let t = NSTextField(wrappingLabelWithString: note.title)
                t.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
                t.textColor = titleCol
                t.preferredMaxLayoutWidth = maxW
                group.addArrangedSubview(t)
            }
            if !note.text.isEmpty {
                let b = NSTextField(wrappingLabelWithString: note.text)
                b.font = NSFont.systemFont(ofSize: 12)
                b.textColor = bodyCol
                b.preferredMaxLayoutWidth = maxW
                group.addArrangedSubview(b)
            }
            notesStack.addArrangedSubview(group)
        }

        notesStack.layoutSubtreeIfNeeded()
        if let docView = notesStack.superview {
            let h = max(docView.superview?.bounds.height ?? 300, notesStack.fittingSize.height + 16)
            docView.frame.size.height = h
        }
    }

    @objc private func onGotIt() {
        fetchTask?.cancel()
        close()
    }

    deinit {
        fetchTask?.cancel()
    }
}
