import AppKit
import CoreGraphics
import CoreImage
import QuartzCore

/// Renders the LiveCode fullscreen kinetic typography preset:
/// a multiplayer Live-Share IDE visualizer with virtual editor coordinates,
/// syntax-highlighted lyric code tokens, token chips, keyword doodles, and camera parallax.
final class KineticLiveCodeRenderer {
    private static let monoFontNames = ["JetBrains Mono", "SF Mono", "Menlo", "Monaco"]

    private let cameraXSpring = SpringDamper(frequencyHz: 3.4, dampingRatio: 0.76)
    private let cameraYSpring = SpringDamper(frequencyHz: 3.2, dampingRatio: 0.78)
    private let cameraZoomSpring = SpringDamper(frequencyHz: 2.2, dampingRatio: 0.85)
    private let caretXSpring = SpringDamper(frequencyHz: 5.5, dampingRatio: 0.82)

    let rootView = FlippedView()
    private let artworkGroup = FlippedView()
    private let backdropLayer = CALayer()
    private let backdropScrim = FlippedView()

    private let viewportView = FlippedView()
    private let editorLayer = CALayer()
    private let linesLayer = CALayer()

    private let highlightsLayer = CALayer()
    private let indentGuideCol0 = CALayer()
    private let indentGuideCol4 = CALayer()
    private let activeLineBand = CALayer()
    private let activeLineGutterBar = CALayer()

    private let doodleLayer = CALayer()
    private let caretContainerLayer = CALayer()
    private let caretBlockLayer = CALayer()
    private let artistPillLayer = CALayer()
    private let artistTextLayer = CATextLayer()

    private let findPill = FlippedView()
    private let findTextField = NSTextField(labelWithString: "")

    private var formattedLines: [FormattedCodeLine] = []
    private var renderedRows: [CodeLineRowVisual] = []
    private var currentTrack: TrackInfo?
    private var cachedHdArt: NSImage?

    private var accentColor = NSColor(srgbRed: 1.0, green: 0x4D / 255.0, blue: 0x6D / 255.0, alpha: 1.0)
    private var functionColor = NSColor(srgbRed: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0, alpha: 1.0)
    private let keywordColor = NSColor(srgbRed: 0xC0 / 255.0, green: 0x84 / 255.0, blue: 0xFC / 255.0, alpha: 1.0)
    private let stringColor = NSColor(srgbRed: 0x34 / 255.0, green: 0xD3 / 255.0, blue: 0x99 / 255.0, alpha: 1.0)
    private let operatorColor = NSColor(srgbRed: 0xFB / 255.0, green: 0x71 / 255.0, blue: 0x85 / 255.0, alpha: 1.0)
    private let numberColor = NSColor(srgbRed: 0xFB / 255.0, green: 0xBF / 255.0, blue: 0x24 / 255.0, alpha: 1.0)
    private let identifierColor = NSColor(srgbRed: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF8 / 255.0, alpha: 1.0)
    private let commentColor = NSColor(srgbRed: 0x64 / 255.0, green: 0x74 / 255.0, blue: 0x8B / 255.0, alpha: 1.0)
    private let punctuationColor = NSColor(srgbRed: 0x94 / 255.0, green: 0xA3 / 255.0, blue: 0xB8 / 255.0, alpha: 1.0)

    private var camXPos = 0.0
    private var camXVel = 0.0
    private var camYPos = 0.0
    private var camYVel = 0.0
    private var camZoomPos = 1.0
    private var camZoomVel = 0.0

    private var caretCurrentX = 100.0
    private var caretCurrentXVel = 0.0

    private var lastPositionMs = 0.0
    private var lastActiveLineIndex = -1
    private var lastWhipPanTime = 0.0
    private var lastDoodleLineIndex = -1

    private var viewportWidth = 1920.0
    private var viewportHeight = 1080.0
    private var artistTag = "live"

    init(hostView: FlippedView) {
        rootView.wantsLayer = true
        rootView.isHidden = true
        rootView.frame = hostView.bounds
        rootView.autoresizingMask = [.width, .height]
        hostView.wantsLayer = true
        hostView.addSubview(rootView)

        artworkGroup.wantsLayer = true
        artworkGroup.alphaValue = 0.0
        artworkGroup.frame = rootView.bounds
        artworkGroup.autoresizingMask = [.width, .height]
        rootView.addSubview(artworkGroup)

        backdropLayer.contentsGravity = .resizeAspectFill
        backdropLayer.masksToBounds = true
        backdropLayer.frame = artworkGroup.bounds
        artworkGroup.layer?.addSublayer(backdropLayer)

        backdropScrim.wantsLayer = true
        backdropScrim.layer?.backgroundColor = NSColor(srgbRed: 0x0A / 255.0, green: 0x0D / 255.0, blue: 0x14 / 255.0, alpha: 0.53).cgColor
        backdropScrim.frame = artworkGroup.bounds
        backdropScrim.autoresizingMask = [.width, .height]
        artworkGroup.addSubview(backdropScrim)

        viewportView.wantsLayer = true
        viewportView.layer?.masksToBounds = true
        viewportView.frame = rootView.bounds
        viewportView.autoresizingMask = [.width, .height]
        rootView.addSubview(viewportView)

        // Pure CALayer editor hierarchy so camera pan/zoom transforms never reset on AppKit layout passes.
        editorLayer.isGeometryFlipped = true
        editorLayer.masksToBounds = false
        editorLayer.anchorPoint = .zero
        editorLayer.position = .zero
        editorLayer.bounds = .zero
        viewportView.layer?.addSublayer(editorLayer)

        highlightsLayer.isGeometryFlipped = true
        highlightsLayer.masksToBounds = false
        highlightsLayer.anchorPoint = .zero
        highlightsLayer.position = .zero
        highlightsLayer.bounds = .zero
        editorLayer.addSublayer(highlightsLayer)
        buildAmbientHighlightElements()

        linesLayer.isGeometryFlipped = true
        linesLayer.masksToBounds = false
        linesLayer.anchorPoint = .zero
        linesLayer.position = .zero
        linesLayer.bounds = .zero
        editorLayer.addSublayer(linesLayer)

        doodleLayer.isGeometryFlipped = true
        editorLayer.addSublayer(doodleLayer)

        caretContainerLayer.isGeometryFlipped = true
        caretContainerLayer.isHidden = true
        editorLayer.addSublayer(caretContainerLayer)

        caretBlockLayer.backgroundColor = functionColor.cgColor
        caretBlockLayer.cornerRadius = 1.5
        caretContainerLayer.addSublayer(caretBlockLayer)

        artistPillLayer.isGeometryFlipped = true
        artistPillLayer.backgroundColor = accentColor.cgColor
        artistPillLayer.cornerRadius = 5.0
        artistPillLayer.frame = CGRect(x: 0, y: 0, width: 72, height: 22)
        caretContainerLayer.addSublayer(artistPillLayer)

        artistTextLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        artistTextLayer.foregroundColor = NSColor.white.cgColor
        artistTextLayer.alignmentMode = .center
        artistTextLayer.font = resolveMonoFont(size: 12, weight: .bold)
        artistTextLayer.fontSize = 12
        artistTextLayer.string = artistTag
        artistPillLayer.addSublayer(artistTextLayer)

        // Find overview pill shown when zoomed out in instrumental gaps
        findPill.wantsLayer = true
        findPill.alphaValue = 0.0
        findPill.layer?.backgroundColor = NSColor(srgbRed: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x16 / 255.0, alpha: 0.90).cgColor
        findPill.layer?.borderColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.16).cgColor
        findPill.layer?.borderWidth = 1.0
        findPill.layer?.cornerRadius = 10.0

        findTextField.font = resolveMonoFont(size: 13, weight: .medium)
        findTextField.textColor = NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0)
        findTextField.lineBreakMode = .byTruncatingTail
        findPill.addSubview(findTextField)
        rootView.addSubview(findPill)
    }

    private func buildAmbientHighlightElements() {
        highlightsLayer.sublayers?.forEach { $0.removeFromSuperlayer() }

        indentGuideCol0.frame = CGRect(x: 120, y: 0, width: 1, height: 80000)
        indentGuideCol0.backgroundColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.055).cgColor
        highlightsLayer.addSublayer(indentGuideCol0)

        indentGuideCol4.frame = CGRect(x: 200, y: 0, width: 1, height: 80000)
        indentGuideCol4.backgroundColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.03).cgColor
        highlightsLayer.addSublayer(indentGuideCol4)

        activeLineBand.frame = CGRect(x: 0, y: 0, width: 4200, height: 60)
        activeLineBand.backgroundColor = accentColor.withAlphaComponent(0.09).cgColor
        activeLineBand.borderColor = accentColor.withAlphaComponent(0.20).cgColor
        activeLineBand.borderWidth = 1.0
        activeLineBand.isHidden = true
        highlightsLayer.addSublayer(activeLineBand)

        activeLineGutterBar.frame = CGRect(x: 66, y: 0, width: 3.5, height: 44)
        activeLineGutterBar.cornerRadius = 1.75
        activeLineGutterBar.backgroundColor = accentColor.cgColor
        activeLineGutterBar.shadowColor = accentColor.cgColor
        activeLineGutterBar.shadowRadius = 10
        activeLineGutterBar.shadowOpacity = 0.85
        activeLineGutterBar.shadowOffset = .zero
        activeLineGutterBar.isHidden = true
        highlightsLayer.addSublayer(activeLineGutterBar)
    }

    func setVisible(_ visible: Bool) {
        rootView.isHidden = !visible
    }

    func activate(width: Double, height: Double) {
        if width > 0 && height > 0 {
            viewportWidth = width
            viewportHeight = height
        }
        onResize(width: viewportWidth, height: viewportHeight)
        reset()
        ensureLinesPopulated()
    }

    func deactivate() {
        lastActiveLineIndex = -1
        lastPositionMs = 0.0
        lastDoodleLineIndex = -1
        camXVel = 0.0
        camYVel = 0.0
        camZoomVel = 0.0
        caretCurrentXVel = 0.0

        caretContainerLayer.isHidden = true
        doodleLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        findPill.alphaValue = 0.0
        activeLineBand.isHidden = true
        activeLineGutterBar.isHidden = true
    }

    func onResize(width: Double, height: Double) {
        guard width > 0 && height > 0 else { return }
        viewportWidth = width
        viewportHeight = height

        let pillW = min(width - 48.0, 620.0)
        findPill.frame = NSRect(x: max(24.0, (width - pillW) * 0.5), y: 74.0, width: max(220.0, pillW), height: 34.0)
        findTextField.frame = NSRect(x: 14.0, y: 8.0, width: max(180.0, pillW - 28.0), height: 18.0)

        updateTypographyDimensions()
    }

    func updateTrack(_ track: TrackInfo?) {
        currentTrack = track
        artistTag = extractArtistTag(track?.artist)
        artistTextLayer.string = artistTag

        let title = (track?.title.isEmpty == false ? track?.title : nil) ?? "Track"
        let artist = (track?.artist.isEmpty == false ? track?.artist : nil) ?? "Artist"
        let album = (track?.album.isEmpty == false ? track?.album : nil) ?? "Album"
        findTextField.stringValue = "Find: \(title)   \(formattedLines.count) lines   \u{2022} blame: \(artist) \u{00B7} \(album)"
    }

    func updateLyrics(_ lyrics: LrcDocument?) {
        formattedLines.removeAll()
        renderedRows.removeAll()
        linesLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        doodleLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        lastDoodleLineIndex = -1

        if let lyrics = lyrics, !lyrics.lines.isEmpty {
            formattedLines = CodeLyricFormatter.formatLyrics(lines: lyrics.lines, track: currentTrack)
        }

        if let track = currentTrack {
            let title = track.title.isEmpty ? "Track" : track.title
            let artist = track.artist.isEmpty ? "Artist" : track.artist
            let album = track.album.isEmpty ? "Album" : track.album
            findTextField.stringValue = "Find: \(title)   \(formattedLines.count) lines   \u{2022} blame: \(artist) \u{00B7} \(album)"
        }

        rebuildVisualRows()
        reset()
        ensureLinesPopulated()
    }

    func updateHdAlbumArt(_ hdArt: NSImage) {
        cachedHdArt = hdArt
        backdropLayer.contents = hdArt.cgImage(forProposedRect: nil, context: nil, hints: nil) ?? hdArt
        artworkGroup.alphaValue = 1.0
    }

    func updateAlbumArt(_ art: NSImage?, palette: VibePalette) {
        if let art = art, cachedHdArt == nil {
            cachedHdArt = art
            backdropLayer.contents = art.cgImage(forProposedRect: nil, context: nil, hints: nil) ?? art
            artworkGroup.alphaValue = 1.0
        }
        updatePalette(palette)
    }

    func updatePalette(_ palette: VibePalette) {
        let candidate = palette.accent.alphaComponent > 0 ? palette.accent : palette.primary
        accentColor = ensureVibrantAccent(candidate, seed: currentTrack?.title ?? currentTrack?.artist)
        functionColor = palette.highlight.alphaComponent > 0
            ? palette.highlight
            : NSColor(srgbRed: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0, alpha: 1.0)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        artistPillLayer.backgroundColor = accentColor.cgColor
        caretBlockLayer.backgroundColor = functionColor.cgColor
        activeLineBand.backgroundColor = accentColor.withAlphaComponent(0.09).cgColor
        activeLineBand.borderColor = accentColor.withAlphaComponent(0.20).cgColor
        activeLineGutterBar.backgroundColor = accentColor.cgColor
        activeLineGutterBar.shadowColor = accentColor.cgColor
        CATransaction.commit()
    }

    func reset() {
        lastActiveLineIndex = -1
        lastPositionMs = 0.0
        lastWhipPanTime = 0.0
        lastDoodleLineIndex = -1
        camXPos = 0.0
        camXVel = 0.0
        camYPos = 0.0
        camYVel = 0.0
        camZoomPos = 1.0
        camZoomVel = 0.0
        caretCurrentX = 100.0
        caretCurrentXVel = 0.0

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        findPill.alphaValue = 0.0
        activeLineBand.isHidden = true
        activeLineGutterBar.isHidden = true
        caretContainerLayer.isHidden = true
        doodleLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        CATransaction.commit()
    }

    func updateFrame(
        dt: Double,
        effectivePos: TimeInterval,
        currentTimeSec: Double,
        bassEnergy: Double,
        beatImpulse: Double,
        isPlaying: Bool,
        isInstrumental: Bool
    ) {
        guard dt > 0 else { return }

        let baseFontSize = max(30.0, min(56.0, viewportHeight * 0.046))
        let lineHeight = max(56.0, baseFontSize * 1.85)
        let gutterWidth = max(76.0, baseFontSize * 1.70)

        let activeLineIdx = findActiveLineIndex(effectivePos: effectivePos)
        let hasLyrics = isPlaying && !isInstrumental && activeLineIdx >= 0 && activeLineIdx < formattedLines.count

        var inInstrumentalGap = false
        if activeLineIdx >= 0 && activeLineIdx < formattedLines.count {
            let curLine = formattedLines[activeLineIdx]
            if activeLineIdx + 1 < formattedLines.count {
                let nextLine = formattedLines[activeLineIdx + 1]
                if effectivePos > curLine.endTime && (nextLine.timestamp - curLine.endTime) > 3.2 {
                    inInstrumentalGap = true
                }
            } else if effectivePos > curLine.endTime + 2.0 {
                inInstrumentalGap = true
            }
        } else {
            inInstrumentalGap = true
        }

        let curClockMs = effectivePos * 1000.0
        let isSeek = lastPositionMs > 0 && abs(curClockMs - lastPositionMs) > 300.0
        lastPositionMs = curClockMs

        if activeLineIdx != lastActiveLineIndex && activeLineIdx >= 0 {
            lastActiveLineIndex = activeLineIdx
            lastWhipPanTime = currentTimeSec
        }

        var caretPoint = CGPoint(x: gutterWidth + 20.0, y: 100.0)
        updateRollingLines(
            activeLineIdx: activeLineIdx,
            effectivePos: effectivePos,
            dt: dt,
            baseFontSize: baseFontSize,
            lineHeight: lineHeight,
            gutterWidth: gutterWidth,
            caretPoint: &caretPoint
        )

        updateActiveLineHighlights(activeLineIdx: activeLineIdx, lineHeight: lineHeight, gutterWidth: gutterWidth)

        let targetZoom: Double
        let targetCamX: Double
        let targetCamY: Double

        if !inInstrumentalGap && hasLyrics {
            targetZoom = max(1.00, min(1.12, viewportHeight / 980.0))

            let anchorCamX = viewportWidth * 0.18
            let followThresholdX = viewportWidth * 0.55
            let caretScreenX = anchorCamX + (Double(caretPoint.x) * targetZoom)

            if caretScreenX <= followThresholdX {
                targetCamX = anchorCamX
            } else {
                targetCamX = followThresholdX - (Double(caretPoint.x) * targetZoom)
            }

            let activeLineCenterY = (Double(activeLineIdx) * lineHeight) + (lineHeight * 0.5)
            targetCamY = (viewportHeight * 0.52) - (activeLineCenterY * targetZoom)

            findPill.alphaValue = CGFloat(max(0.0, Double(findPill.alphaValue) - (dt * 3.5)))
        } else {
            targetZoom = max(0.62, min(0.72, viewportHeight / 1500.0))
            let totalHeight = max(200.0, Double(renderedRows.count) * lineHeight)
            let focusLine = max(0, activeLineIdx)
            let focusY = (Double(focusLine) * lineHeight) + (lineHeight * 0.5)

            targetCamX = (viewportWidth * 0.50) - (420.0 * targetZoom)
            targetCamY = (viewportHeight * 0.50) - (min(totalHeight * 0.5, focusY) * targetZoom)

            findPill.alphaValue = CGFloat(min(1.0, Double(findPill.alphaValue) + (dt * 2.5)))
        }

        if isSeek {
            camXPos = targetCamX; camXVel = 0.0
            camYPos = targetCamY; camYVel = 0.0
            camZoomPos = targetZoom; camZoomVel = 0.0
        } else {
            cameraXSpring.step(position: &camXPos, velocity: &camXVel, target: targetCamX, dt: dt)
            cameraYSpring.step(position: &camYPos, velocity: &camYVel, target: targetCamY, dt: dt)
            cameraZoomSpring.step(position: &camZoomPos, velocity: &camZoomVel, target: targetZoom, dt: dt)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        var camTransform = CATransform3DIdentity
        camTransform = CATransform3DTranslate(camTransform, CGFloat(camXPos), CGFloat(camYPos), 0)
        camTransform = CATransform3DScale(camTransform, CGFloat(camZoomPos), CGFloat(camZoomPos), 1.0)
        editorLayer.anchorPoint = .zero
        editorLayer.position = .zero
        editorLayer.transform = camTransform

        // Coupled backdrop parallax and slow breathing zoom using center pivot independent of anchorPoint
        let aw = artworkGroup.bounds.width
        let ah = artworkGroup.bounds.height
        if aw > 0 && ah > 0 {
            backdropLayer.bounds = CGRect(x: 0, y: 0, width: aw, height: ah)
            backdropLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            backdropLayer.position = CGPoint(x: aw * 0.5, y: ah * 0.5)
            let slowBreathe = 1.0 + (0.015 * sin(currentTimeSec * 0.30))
            let bgScale = 1.25 * (1.0 + (camZoomPos - 1.0) * 0.30) * slowBreathe
            let px = (-camXPos * 0.14).isFinite ? (-camXPos * 0.14) : 0.0
            let py = (-camYPos * 0.14).isFinite ? (-camYPos * 0.14) : 0.0
            var bgT = CATransform3DIdentity
            bgT = CATransform3DTranslate(bgT, CGFloat(px), CGFloat(py), 0)
            bgT = CATransform3DScale(bgT, CGFloat(bgScale), CGFloat(bgScale), 1.0)
            backdropLayer.transform = bgT
        }

        let whipElapsed = currentTimeSec - lastWhipPanTime
        let panSpeed = abs(camXVel)
        if whipElapsed < 0.14 && panSpeed > 240.0 {
            let blurAlpha = max(0.75, 1.0 - min(0.25, (panSpeed - 240.0) / 1400.0))
            editorLayer.opacity = Float(blurAlpha)
        } else {
            editorLayer.opacity = 1.0
        }

        CATransaction.commit()
    }

    // MARK: - Rows & Token Rendering

    private func rebuildVisualRows() {
        renderedRows.removeAll()
        linesLayer.sublayers?.forEach { $0.removeFromSuperlayer() }

        let baseFontSize = max(30.0, min(56.0, viewportHeight * 0.046))
        let lineHeight = max(56.0, baseFontSize * 1.85)
        let gutterWidth = max(76.0, baseFontSize * 1.70)
        let gutterFontSize = max(14.0, baseFontSize * 0.44)
        let monoFont = resolveMonoFont(size: baseFontSize, weight: .semibold)
        let gutterFont = resolveMonoFont(size: gutterFontSize, weight: .medium)
        let backingScale = NSScreen.main?.backingScaleFactor ?? 2.0

        indentGuideCol0.frame = CGRect(x: gutterWidth, y: 0, width: 1, height: 80000)
        indentGuideCol4.frame = CGRect(x: gutterWidth + measureTextWidth("    ", font: monoFont), y: 0, width: 1, height: 80000)

        let numPara = NSMutableParagraphStyle()
        numPara.alignment = .right
        let numColor = NSColor(srgbRed: 0x56 / 255.0, green: 0x5F / 255.0, blue: 0x89 / 255.0, alpha: 1.0)

        for (i, line) in formattedLines.enumerated() {
            let rowLayer = CALayer()
            rowLayer.isGeometryFlipped = true
            rowLayer.frame = CGRect(x: 0, y: Double(i) * lineHeight, width: 3800, height: lineHeight)
            rowLayer.isHidden = true

            let numLayer = CATextLayer()
            numLayer.contentsScale = backingScale
            numLayer.frame = CGRect(x: 0, y: (lineHeight - (gutterFontSize * 1.35)) * 0.5, width: gutterWidth - 18.0, height: gutterFontSize * 1.35)
            numLayer.string = NSAttributedString(string: "\(line.lineNumber)", attributes: [
                .font: gutterFont,
                .foregroundColor: numColor,
                .paragraphStyle: numPara
            ])
            rowLayer.addSublayer(numLayer)

            let chipsLayer = CALayer()
            chipsLayer.isGeometryFlipped = true
            chipsLayer.masksToBounds = true
            chipsLayer.frame = CGRect(x: gutterWidth, y: 0, width: 3600, height: lineHeight)
            rowLayer.addSublayer(chipsLayer)

            let codeLayer = CATextLayer()
            codeLayer.contentsScale = backingScale
            codeLayer.isWrapped = false
            codeLayer.frame = CGRect(x: gutterWidth, y: (lineHeight - (baseFontSize * 1.38)) * 0.5, width: 3600, height: baseFontSize * 1.38)
            rowLayer.addSublayer(codeLayer)

            let row = CodeLineRowVisual(
                rowLayer: rowLayer,
                numberLayer: numLayer,
                codeLayer: codeLayer,
                chipsLayer: chipsLayer,
                line: line,
                lineIndex: i,
                lastRevealedChars: -1
            )
            renderedRows.append(row)
            linesLayer.addSublayer(rowLayer)

            updateTokenHighlightChips(row: row, monoFont: monoFont, baseFontSize: baseFontSize, lineHeight: lineHeight)
            applyCodeText(row: row, revealChars: Int.max, monoFont: monoFont)
        }
    }

    private func updateTypographyDimensions() {
        guard !renderedRows.isEmpty else { return }

        let baseFontSize = max(30.0, min(56.0, viewportHeight * 0.046))
        let lineHeight = max(56.0, baseFontSize * 1.85)
        let gutterWidth = max(76.0, baseFontSize * 1.70)
        let gutterFontSize = max(14.0, baseFontSize * 0.44)
        let monoFont = resolveMonoFont(size: baseFontSize, weight: .semibold)
        let gutterFont = resolveMonoFont(size: gutterFontSize, weight: .medium)

        indentGuideCol0.frame = CGRect(x: gutterWidth, y: 0, width: 1, height: 80000)
        indentGuideCol4.frame = CGRect(x: gutterWidth + measureTextWidth("    ", font: monoFont), y: 0, width: 1, height: 80000)

        let numPara = NSMutableParagraphStyle()
        numPara.alignment = .right
        let numColor = NSColor(srgbRed: 0x56 / 255.0, green: 0x5F / 255.0, blue: 0x89 / 255.0, alpha: 1.0)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, row) in renderedRows.enumerated() {
            row.rowLayer.frame = CGRect(x: 0, y: Double(i) * lineHeight, width: 3800, height: lineHeight)
            row.numberLayer.frame = CGRect(x: 0, y: (lineHeight - (gutterFontSize * 1.35)) * 0.5, width: gutterWidth - 18.0, height: gutterFontSize * 1.35)
            row.numberLayer.string = NSAttributedString(string: "\(row.line.lineNumber)", attributes: [
                .font: gutterFont,
                .foregroundColor: numColor,
                .paragraphStyle: numPara
            ])
            row.chipsLayer.frame = CGRect(x: gutterWidth, y: 0, width: 3600, height: lineHeight)
            row.codeLayer.frame = CGRect(x: gutterWidth, y: (lineHeight - (baseFontSize * 1.38)) * 0.5, width: 3600, height: baseFontSize * 1.38)
            updateTokenHighlightChips(row: row, monoFont: monoFont, baseFontSize: baseFontSize, lineHeight: lineHeight)
            let prev = row.lastRevealedChars
            row.lastRevealedChars = -2
            applyCodeText(row: row, revealChars: prev >= 0 ? prev : Int.max, monoFont: monoFont)
        }
        CATransaction.commit()
    }

    private func updateTokenHighlightChips(row: CodeLineRowVisual, monoFont: NSFont, baseFontSize: Double, lineHeight: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        row.chipsLayer.sublayers?.forEach { $0.removeFromSuperlayer() }

        var prefix = ""
        for token in row.line.tokens {
            if token.type == .function || token.type == .stringLiteral {
                let offset = measureTextWidth(prefix, font: monoFont)
                let width = measureTextWidth(token.text, font: monoFont)
                let chipColor = (token.type == .function) ? functionColor : stringColor

                let chip = CALayer()
                chip.frame = CGRect(
                    x: offset - 3.0,
                    y: (lineHeight - (baseFontSize * 1.25)) * 0.5,
                    width: max(12.0, width + 6.0),
                    height: baseFontSize * 1.25
                )
                chip.cornerRadius = 4.0
                chip.backgroundColor = chipColor.withAlphaComponent(0.12).cgColor
                chip.borderColor = chipColor.withAlphaComponent(0.25).cgColor
                chip.borderWidth = 1.0
                row.chipsLayer.addSublayer(chip)
            }
            prefix += token.text
        }
        CATransaction.commit()
    }

    private func ensureLinesPopulated() {
        guard !renderedRows.isEmpty else { return }
        let activeIdx = max(0, lastActiveLineIndex)
        let minIdx = max(0, activeIdx - 10)
        let maxIdx = min(renderedRows.count - 1, activeIdx + 8)
        let baseFontSize = max(30.0, min(56.0, viewportHeight * 0.046))
        let monoFont = resolveMonoFont(size: baseFontSize, weight: .semibold)

        for (i, row) in renderedRows.enumerated() {
            if i >= minIdx && i <= maxIdx {
                row.rowLayer.isHidden = false
                row.rowLayer.opacity = i < activeIdx ? 0.42 : (i == activeIdx ? 1.0 : 0.0)
                applyCodeText(row: row, revealChars: Int.max, monoFont: monoFont)
            } else {
                row.rowLayer.isHidden = true
            }
        }
    }

    private func updateRollingLines(
        activeLineIdx: Int,
        effectivePos: TimeInterval,
        dt: Double,
        baseFontSize: Double,
        lineHeight: Double,
        gutterWidth: Double,
        caretPoint: inout CGPoint
    ) {
        guard !renderedRows.isEmpty else { return }
        let monoFont = resolveMonoFont(size: baseFontSize, weight: .semibold)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, row) in renderedRows.enumerated() {
            if activeLineIdx < 0 {
                row.rowLayer.opacity = (i == 0) ? 0.70 : 0.0
                row.rowLayer.isHidden = i > 2
                continue
            }

            let dist = i - activeLineIdx
            if dist < -16 || dist > 8 {
                row.rowLayer.isHidden = true
                continue
            }
            row.rowLayer.isHidden = false

            if i < activeLineIdx {
                row.rowLayer.opacity = 0.42
                row.chipsLayer.frame.size.width = 3600
                applyCodeText(row: row, revealChars: Int.max, monoFont: monoFont)
            } else if i == activeLineIdx {
                row.rowLayer.opacity = 1.0
                let line = row.line
                let elapsedMs = (effectivePos - line.timestamp) * 1000.0
                let totalMs = max(120.0, (line.endTime - line.timestamp) * 1000.0)
                let progress = max(0.0, min(1.0, elapsedMs / totalMs))

                let totalChars = line.tokens.reduce(0) { $0 + $1.text.count }
                let charProgress = Double(totalChars) * progress
                let revealChars = Int(floor(charProgress))
                let fracChar = charProgress - Double(revealChars)

                let revealedStr = applyCodeText(row: row, revealChars: revealChars, monoFont: monoFont)
                let textWidth = measureTextWidth(revealedStr, font: monoFont)
                // Clip token highlight chips cleanly at the revealed text cursor so un-typed tokens never show empty boxes
                row.chipsLayer.frame.size.width = revealedStr.isEmpty ? 0.0 : max(0.0, textWidth + 6.0)
                let approxCharWidth = measureTextWidth("m", font: monoFont)
                let targetCaretX = gutterWidth + textWidth + (fracChar * approxCharWidth * 0.45)

                caretXSpring.step(position: &caretCurrentX, velocity: &caretCurrentXVel, target: targetCaretX, dt: dt)

                let caretHeight = baseFontSize * 1.15
                let caretY = (Double(i) * lineHeight) + ((lineHeight - caretHeight) * 0.5)
                caretPoint = CGPoint(x: caretCurrentX, y: caretY + (caretHeight * 0.5))

                caretContainerLayer.isHidden = false
                caretBlockLayer.frame = CGRect(
                    x: caretCurrentX,
                    y: caretY,
                    width: max(3.5, baseFontSize * 0.08),
                    height: caretHeight
                )

                let pillFontSize = max(11.0, min(16.0, baseFontSize * 0.38))
                let pillFont = resolveMonoFont(size: pillFontSize, weight: .bold)
                let pillW = max(56.0, Double(artistTag.count) * (pillFontSize * 0.68) + 20.0)
                let pillH = pillFontSize + 9.0
                artistPillLayer.frame = CGRect(x: max(0.0, caretCurrentX - 4.0), y: caretY - pillH - 4.0, width: pillW, height: pillH)
                artistTextLayer.frame = CGRect(x: 0, y: 2.0, width: pillW, height: pillH - 2.0)
                let pillPara = NSMutableParagraphStyle()
                pillPara.alignment = .center
                artistTextLayer.string = NSAttributedString(string: artistTag, attributes: [
                    .font: pillFont,
                    .foregroundColor: NSColor.white,
                    .paragraphStyle: pillPara
                ])

                if lastDoodleLineIndex != i {
                    lastDoodleLineIndex = i
                    updateLineDoodle(line: line, gutterWidth: gutterWidth, baseFontSize: baseFontSize, caretY: caretY, monoFont: monoFont)
                }
            } else {
                row.rowLayer.opacity = 0.0
            }
        }
        CATransaction.commit()
    }

    @discardableResult
    private func applyCodeText(row: CodeLineRowVisual, revealChars: Int, monoFont: NSFont) -> String {
        let clampedReveal = revealChars == Int.max ? Int.max : max(0, revealChars)
        if row.lastRevealedChars == clampedReveal && clampedReveal != Int.max {
            return buildRevealedPrefix(row: row, revealChars: clampedReveal)
        }
        row.lastRevealedChars = clampedReveal

        let attr = NSMutableAttributedString()
        var running = 0
        var revealed = ""

        for token in row.line.tokens {
            let count = token.text.count
            let color = colorForToken(token.type)
            let piece: String
            if clampedReveal == Int.max || clampedReveal >= running + count {
                piece = token.text
            } else if clampedReveal > running {
                let sub = clampedReveal - running
                piece = String(token.text.prefix(sub))
            } else {
                piece = ""
            }
            if !piece.isEmpty {
                revealed += piece
                attr.append(NSAttributedString(string: piece, attributes: [
                    .font: monoFont,
                    .foregroundColor: color
                ]))
            }
            running += count
        }

        row.codeLayer.string = attr
        return revealed
    }

    private func buildRevealedPrefix(row: CodeLineRowVisual, revealChars: Int) -> String {
        var running = 0
        var revealed = ""
        for token in row.line.tokens {
            let count = token.text.count
            if revealChars >= running + count {
                revealed += token.text
            } else if revealChars > running {
                revealed += String(token.text.prefix(revealChars - running))
            }
            running += count
        }
        return revealed
    }

    private func updateLineDoodle(line: FormattedCodeLine, gutterWidth: Double, baseFontSize: Double, caretY: Double, monoFont: NSFont) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        doodleLayer.sublayers?.forEach { $0.removeFromSuperlayer() }

        var matched: CodeToken?
        var prefix = ""
        for token in line.tokens {
            if let d = token.keywordDoodle, !d.isEmpty {
                matched = token
                break
            }
            prefix += token.text
        }
        guard let token = matched, let doodle = token.keywordDoodle else {
            CATransaction.commit()
            return
        }

        let doodleX = gutterWidth + measureTextWidth(prefix, font: monoFont) + 4.0
        let doodleY = caretY

        switch doodle {
        case "crown":
            let shape = CAShapeLayer()
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 0, y: 10))
            p.addLine(to: CGPoint(x: 3.5, y: 2))
            p.addLine(to: CGPoint(x: 8, y: 7))
            p.addLine(to: CGPoint(x: 12.5, y: 2))
            p.addLine(to: CGPoint(x: 16, y: 10))
            p.closeSubpath()
            shape.path = p
            shape.fillColor = NSColor(srgbRed: 0xF5 / 255.0, green: 0x9E / 255.0, blue: 0x0B / 255.0, alpha: 1.0).cgColor
            shape.frame = CGRect(x: doodleX, y: doodleY - 14.0, width: 18, height: 12)
            doodleLayer.addSublayer(shape)

        case "mirror":
            let txt = CATextLayer()
            txt.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
            txt.string = token.text.trimmingCharacters(in: .whitespaces)
            txt.font = resolveMonoFont(size: baseFontSize * 0.9, weight: .bold)
            txt.fontSize = baseFontSize * 0.9
            txt.foregroundColor = NSColor(srgbRed: 0x7A / 255.0, green: 0xA2 / 255.0, blue: 0xF7 / 255.0, alpha: 0.27).cgColor
            txt.frame = CGRect(x: doodleX, y: doodleY + baseFontSize + 4.0, width: 320, height: baseFontSize * 1.2)
            txt.transform = CATransform3DMakeScale(1.0, -1.0, 1.0)
            doodleLayer.addSublayer(txt)

        case "strikethrough":
            let tokenW = measureTextWidth(token.text, font: monoFont)
            let bar = CALayer()
            bar.backgroundColor = NSColor(srgbRed: 0xEF / 255.0, green: 0x44 / 255.0, blue: 0x44 / 255.0, alpha: 1.0).cgColor
            bar.frame = CGRect(x: doodleX - 3.0, y: doodleY + (baseFontSize * 0.55), width: max(24.0, tokenW + 6.0), height: 2.5)
            doodleLayer.addSublayer(bar)

        case "wave":
            let shape = CAShapeLayer()
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 0, y: 4))
            p.addQuadCurve(to: CGPoint(x: 12, y: 4), control: CGPoint(x: 6, y: 10))
            p.addQuadCurve(to: CGPoint(x: 24, y: 4), control: CGPoint(x: 18, y: -2))
            p.addQuadCurve(to: CGPoint(x: 36, y: 4), control: CGPoint(x: 30, y: 10))
            shape.path = p
            shape.strokeColor = NSColor(srgbRed: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0, alpha: 1.0).cgColor
            shape.fillColor = nil
            shape.lineWidth = 2.2
            shape.frame = CGRect(x: doodleX, y: doodleY + baseFontSize + 4.0, width: 42, height: 14)
            doodleLayer.addSublayer(shape)

        case "sleep":
            for z in 0..<2 {
                let zLayer = CATextLayer()
                let zSize = (baseFontSize * 0.35) + (Double(z) * 4.0)
                zLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
                zLayer.string = "z"
                zLayer.font = resolveMonoFont(size: zSize, weight: .bold)
                zLayer.fontSize = zSize
                zLayer.foregroundColor = NSColor(srgbRed: 0xA8 / 255.0, green: 0x55 / 255.0, blue: 0xF7 / 255.0, alpha: 0.67).cgColor
                zLayer.frame = CGRect(x: doodleX + (Double(z) * 12.0), y: doodleY - 14.0 - (Double(z) * 10.0), width: 24, height: zSize * 1.4)
                doodleLayer.addSublayer(zLayer)
            }
        default:
            break
        }

        CATransaction.commit()
    }

    private func updateActiveLineHighlights(activeLineIdx: Int, lineHeight: Double, gutterWidth: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if activeLineIdx < 0 || activeLineIdx >= renderedRows.count {
            activeLineBand.isHidden = true
            activeLineGutterBar.isHidden = true
            CATransaction.commit()
            return
        }

        let lineTop = Double(activeLineIdx) * lineHeight
        activeLineBand.frame = CGRect(x: 0, y: lineTop, width: 4200, height: lineHeight)
        activeLineBand.isHidden = false

        activeLineGutterBar.frame = CGRect(
            x: max(8.0, gutterWidth - 10.0),
            y: lineTop + (lineHeight * 0.15),
            width: 3.5,
            height: lineHeight * 0.70
        )
        activeLineGutterBar.isHidden = false
        CATransaction.commit()
    }

    private func findActiveLineIndex(effectivePos: TimeInterval) -> Int {
        guard !formattedLines.isEmpty else { return -1 }

        for (i, line) in formattedLines.enumerated() {
            if line.timestamp <= effectivePos && effectivePos < line.endTime {
                return i
            }
        }
        for i in stride(from: formattedLines.count - 1, through: 0, by: -1) {
            if effectivePos >= formattedLines[i].timestamp {
                return i
            }
        }
        return -1
    }

    // MARK: - Colors & Text Measurement

    private func colorForToken(_ type: CodeTokenType) -> NSColor {
        switch type {
        case .keyword: return keywordColor
        case .function: return functionColor
        case .stringLiteral: return stringColor
        case .operatorToken: return operatorColor
        case .number: return numberColor
        case .comment: return commentColor
        case .punctuation: return punctuationColor
        case .identifier: return identifierColor
        }
    }

    private func resolveMonoFont(size: Double, weight: NSFont.Weight) -> NSFont {
        for name in Self.monoFontNames {
            if let f = NSFont(name: name, size: size) {
                return f
            }
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }

    private func measureTextWidth(_ text: String, font: NSFont) -> Double {
        guard !text.isEmpty else { return 0.0 }
        let attr = NSAttributedString(string: text, attributes: [.font: font])
        return ceil(attr.size().width)
    }

    private func extractArtistTag(_ rawArtist: String?) -> String {
        let trimmed = rawArtist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return "live" }
        let first = trimmed.split(separator: " ").first.map(String.init) ?? trimmed
        return first.lowercased()
    }

    private func ensureVibrantAccent(_ raw: NSColor, seed: String?) -> NSColor {
        let srgb = raw.usingColorSpace(.sRGB) ?? raw
        let r = Double(srgb.redComponent)
        let g = Double(srgb.greenComponent)
        let b = Double(srgb.blueComponent)
        let maxV = max(r, max(g, b))
        let minV = min(r, min(g, b))
        let delta = maxV - minV
        let sat = maxV <= 0 ? 0.0 : delta / maxV

        if sat < 0.35 || maxV < 0.45 {
            let neons: [NSColor] = [
                NSColor(srgbRed: 1.0, green: 0x4D / 255.0, blue: 0x6D / 255.0, alpha: 1.0),
                NSColor(srgbRed: 0xA7 / 255.0, green: 0x8B / 255.0, blue: 0xFA / 255.0, alpha: 1.0),
                NSColor(srgbRed: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0, alpha: 1.0),
                NSColor(srgbRed: 0xF5 / 255.0, green: 0x9E / 255.0, blue: 0x0B / 255.0, alpha: 1.0),
                NSColor(srgbRed: 0x10 / 255.0, green: 0xB9 / 255.0, blue: 0x81 / 255.0, alpha: 1.0)
            ]
            var hash = 5381
            for byte in (seed ?? "Lyrical").utf8 {
                hash = ((hash << 5) &+ hash) &+ Int(byte)
            }
            return neons[abs(hash) % neons.count]
        }

        var hue = 0.0
        if delta > 0 {
            if r >= maxV { hue = (g - b) / delta }
            else if g >= maxV { hue = 2.0 + (b - r) / delta }
            else { hue = 4.0 + (r - g) / delta }
            hue *= 60.0
            if hue < 0 { hue += 360.0 }
        }
        let s = max(0.70, min(1.0, sat * 1.15))
        let v = max(0.85, min(1.0, maxV * 1.10))
        return NSColor(calibratedHue: hue / 360.0, saturation: s, brightness: v, alpha: 1.0)
    }

    private final class CodeLineRowVisual {
        let rowLayer: CALayer
        let numberLayer: CATextLayer
        let codeLayer: CATextLayer
        let chipsLayer: CALayer
        let line: FormattedCodeLine
        let lineIndex: Int
        var lastRevealedChars: Int

        init(rowLayer: CALayer, numberLayer: CATextLayer, codeLayer: CATextLayer, chipsLayer: CALayer, line: FormattedCodeLine, lineIndex: Int, lastRevealedChars: Int) {
            self.rowLayer = rowLayer
            self.numberLayer = numberLayer
            self.codeLayer = codeLayer
            self.chipsLayer = chipsLayer
            self.line = line
            self.lineIndex = lineIndex
            self.lastRevealedChars = lastRevealedChars
        }
    }
}
