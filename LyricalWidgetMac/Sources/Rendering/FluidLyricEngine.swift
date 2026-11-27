import AppKit
import QuartzCore

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class AspectFillImageView: NSView {
    private let artLayer = CALayer()
    var image: NSImage? {
        didSet { syncContents() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        artLayer.contentsGravity = .resizeAspectFill
        artLayer.masksToBounds = true
        layer?.addSublayer(artLayer)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.masksToBounds = true
        artLayer.contentsGravity = .resizeAspectFill
        artLayer.masksToBounds = true
        layer?.addSublayer(artLayer)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        artLayer.frame = bounds
        if let cg = artLayer.contents {
            _ = cg
        }
        CATransaction.commit()
    }

    private func syncContents() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        artLayer.frame = bounds
        if let img = image, let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            artLayer.contents = cg
        } else if let img = image {
            artLayer.contents = img
        } else {
            artLayer.contents = nil
        }
        CATransaction.commit()
    }
}

final class LyricWordVisualItem {
    let layer: CALayer
    let gradientLayer: CAGradientLayer
    let maskTextLayer: CATextLayer
    let glowTextLayer: CATextLayer
    let model: LyricWord?
    let wordIndex: Int
    let baseCenter: CGPoint

    var currentTranslateY: Double = 0.0
    var velocityY: Double = 0.0
    var currentScale: Double = 1.0
    var velocityScale: Double = 0.0
    var currentGlowOpacity: Double = 0.0
    var velocityGlow: Double = 0.0
    var isSettled: Bool = true
    var lastProgress: Double = -1.0

    init(
        layer: CALayer,
        gradientLayer: CAGradientLayer,
        maskTextLayer: CATextLayer,
        glowTextLayer: CATextLayer,
        model: LyricWord?,
        wordIndex: Int,
        baseCenter: CGPoint
    ) {
        self.layer = layer
        self.gradientLayer = gradientLayer
        self.maskTextLayer = maskTextLayer
        self.glowTextLayer = glowTextLayer
        self.model = model
        self.wordIndex = wordIndex
        self.baseCenter = baseCenter
    }
}

final class LyricLineVisualItem {
    let container: FlippedView
    let contentLayer: CALayer
    let model: LyricLine
    let words: [LyricWordVisualItem]
    let subTextField: NSTextField?
    let isLeftOrigin: Bool
    var onLineClicked: ((LyricLine) -> Void)?

    var measuredHeight: Double = 28.0
    var staticTop: Double = 0.0
    var staticCenter: Double = 0.0

    var hasPrecedingInterlude: Bool = false
    var interludeStart: TimeInterval = 0.0
    var interludeEnd: TimeInterval = 0.0
    var lineEndMs: Double = 0.0

    var targetY: Double = 0.0
    var currentY: Double = 0.0
    var velocityY: Double = 0.0
    var startTimeOffset: Double = 0.0
    var currentOpacity: Double = 0.35
    var currentScale: Double = 0.95
    var isSettled: Bool = false

    init(
        container: FlippedView,
        contentLayer: CALayer,
        model: LyricLine,
        words: [LyricWordVisualItem],
        subTextField: NSTextField?,
        isLeftOrigin: Bool
    ) {
        self.container = container
        self.contentLayer = contentLayer
        self.model = model
        self.words = words
        self.subTextField = subTextField
        self.isLeftOrigin = isLeftOrigin
    }
}

final class ClickableLineView: FlippedView {
    var onClick: (() -> Void)?

    override func mouseUp(with event: NSEvent) {
        if event.clickCount >= 1, let onClick = onClick {
            onClick()
        } else {
            super.mouseUp(with: event)
        }
    }

    override func resetCursorRects() {
        if onClick != nil {
            addCursorRect(bounds, cursor: .pointingHand)
        } else {
            super.resetCursorRects()
        }
    }
}

final class InterludeSlotItem {
    let container: FlippedView
    let dotsGroupLayer: CALayer
    let dots: [CALayer]
    let dotBasePositions: [CGPoint]
    let baseX: Double

    var staticTop: Double = 0.0
    var currentY: Double = 0.0
    var velocityY: Double = 0.0
    var currentScale: Double = 1.0
    var currentOpacity: Double = 0.0
    var isActive: Bool = false

    init(container: FlippedView, dotsGroupLayer: CALayer, dots: [CALayer], dotBasePositions: [CGPoint], baseX: Double) {
        self.container = container
        self.dotsGroupLayer = dotsGroupLayer
        self.dots = dots
        self.dotBasePositions = dotBasePositions
        self.baseX = baseX
    }
}

final class FluidLyricViewportView: NSView {
    override var isFlipped: Bool { true }

    let canvasView = FlippedView()
    private let maskLayer = CAGradientLayer()
    var fadeMargin: Double = 0.12 {
        didSet { updateMaskLocations() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        layer?.masksToBounds = true

        canvasView.wantsLayer = true
        canvasView.frame = bounds
        canvasView.autoresizingMask = [.width, .height]
        addSubview(canvasView)

        maskLayer.colors = [
            NSColor.clear.cgColor,
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.clear.cgColor
        ]
        maskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        maskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        updateMaskLocations()
        layer?.mask = maskLayer
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.frame = bounds
        CATransaction.commit()
        canvasView.frame = bounds
    }

    private func updateMaskLocations() {
        let m = max(0.04, min(0.25, fadeMargin))
        maskLayer.locations = [0.0, NSNumber(value: m), NSNumber(value: 1.0 - m), 1.0]
    }
}

enum FluidLyricWaveHelper {
    static let delayPerLine = 0.065

    static func preferredLyricFont(size: CGFloat, weight: NSFont.Weight = .bold) -> NSFont {
        if let f = NSFont(name: "SFProDisplay-Bold", size: size), weight == .bold { return f }
        return NSFont.systemFont(ofSize: size, weight: weight)
    }

    static func generateFallbackWords(for line: LyricLine) -> [LyricWord] {
        let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var tokens = line.text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        if tokens.isEmpty { return [] }

        if tokens.count == 1 && line.text.count > 1 && !line.text.contains(" ") {
            tokens = line.text.map { String($0) }
        }

        let lineStart = line.timestamp
        let lineDur = line.duration > 0 ? line.duration : 3.5

        var totalChars = 0
        for t in tokens { totalChars += max(1, t.count) }
        if totalChars == 0 { totalChars = 1 }

        var words: [LyricWord] = []
        var curStart = lineStart
        for token in tokens {
            let charCount = max(1, token.count)
            let wDur = lineDur * (Double(charCount) / Double(totalChars))
            words.append(LyricWord(timestamp: curStart, duration: wDur, text: token))
            curStart += wDur
        }
        return words
    }

    static func buildLineVisual(
        line: LyricLine,
        centered: Bool,
        viewportWidth: Double,
        fontSize: Double,
        showSubLines: Bool,
        colors: ThemedLyricColors,
        isGamingMode: Bool,
        backingScale: CGFloat,
        clickHandler: ((LyricLine) -> Void)? = nil
    ) -> LyricLineVisualItem {
        let container = ClickableLineView(frame: CGRect(x: 0, y: 0, width: viewportWidth, height: 40))
        container.wantsLayer = true
        container.alphaValue = 0.35
        if let clickHandler = clickHandler {
            container.onClick = { clickHandler(line) }
        }

        let contentLayer = CALayer()
        contentLayer.masksToBounds = false
        container.layer?.addSublayer(contentLayer)

        let font = preferredLyricFont(size: CGFloat(fontSize), weight: .bold)
        let sourceWords = (line.hasWordSync && !(line.words?.isEmpty ?? true)) ? line.words! : generateFallbackWords(for: line)

        var wordItems: [LyricWordVisualItem] = []
        var wordSizes: [(text: String, size: CGSize, model: LyricWord)] = []
        let attrs: [NSAttributedString.Key: Any] = [.font: font]

        for w in sourceWords {
            let wText = w.text + (w.text.hasSuffix(" ") ? "" : " ")
            let measured = (wText as NSString).size(withAttributes: attrs)
            let sz = CGSize(width: ceil(measured.width) + 5, height: ceil(measured.height) + 6)
            wordSizes.append((wText, sz, w))
        }

        // Greedy wrap layout into rows
        let maxW = max(120.0, viewportWidth)
        var rows: [[(idx: Int, text: String, size: CGSize, model: LyricWord)]] = []
        var currentRow: [(idx: Int, text: String, size: CGSize, model: LyricWord)] = []
        var rowW: CGFloat = 0

        for (idx, item) in wordSizes.enumerated() {
            if !currentRow.isEmpty && rowW + item.size.width > maxW {
                rows.append(currentRow)
                currentRow = []
                rowW = 0
            }
            currentRow.append((idx, item.text, item.size, item.model))
            rowW += item.size.width
        }
        if !currentRow.isEmpty { rows.append(currentRow) }

        var curY: CGFloat = 4
        let padX: CGFloat = 4
        let padY: CGFloat = 4
        for row in rows {
            let totalRowW = row.reduce(CGFloat(0)) { $0 + $1.size.width }
            let rowH = row.map(\.size.height).max() ?? CGFloat(fontSize * 1.25)
            var curX: CGFloat = centered ? max(0, (maxW - totalRowW) * 0.5) : 0

            for entry in row {
                let wFrame = CGRect(x: curX, y: curY, width: entry.size.width, height: entry.size.height)
                let paddedBounds = CGRect(x: -padX, y: -padY, width: entry.size.width + padX * 2, height: entry.size.height + padY * 2)
                let innerTextRect = CGRect(x: padX, y: padY, width: entry.size.width, height: entry.size.height)

                // Pure CALayer per word avoids AppKit anchorPoint resets and heavyweight NSView overhead.
                let wordLayer = CALayer()
                wordLayer.masksToBounds = false
                wordLayer.bounds = CGRect(origin: .zero, size: entry.size)
                let center = CGPoint(x: wFrame.midX, y: wFrame.midY)
                wordLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                wordLayer.position = center

                let glowAttr = NSAttributedString(string: entry.text, attributes: [
                    .font: font,
                    .foregroundColor: colors.accentGlowColor
                ])
                let glowLayer = CATextLayer()
                glowLayer.frame = CGRect(origin: .zero, size: entry.size)
                glowLayer.string = glowAttr
                glowLayer.shadowColor = colors.accentGlowColor.cgColor
                glowLayer.shadowRadius = 8.0
                glowLayer.shadowOffset = .zero
                glowLayer.shadowOpacity = 0.0
                glowLayer.opacity = 0.0
                glowLayer.isHidden = true
                glowLayer.contentsScale = backingScale
                glowLayer.allowsFontSubpixelQuantization = true
                wordLayer.addSublayer(glowLayer)

                let grad = CAGradientLayer()
                grad.frame = paddedBounds
                grad.colors = [
                    colors.activeColor.cgColor,
                    colors.activeColor.cgColor,
                    colors.inactiveColor.cgColor,
                    colors.inactiveColor.cgColor
                ]
                grad.locations = [0.0, 0.0, 0.0, 1.0]
                grad.startPoint = CGPoint(x: 0.0, y: 0.5)
                grad.endPoint = CGPoint(x: 1.0, y: 0.5)

                let maskAttr = NSAttributedString(string: entry.text, attributes: [
                    .font: font,
                    .foregroundColor: NSColor.white
                ])
                let maskTxt = CATextLayer()
                maskTxt.frame = innerTextRect
                maskTxt.string = maskAttr
                maskTxt.contentsScale = backingScale
                maskTxt.allowsFontSubpixelQuantization = true
                grad.mask = maskTxt

                wordLayer.addSublayer(grad)
                contentLayer.addSublayer(wordLayer)

                let wItem = LyricWordVisualItem(
                    layer: wordLayer,
                    gradientLayer: grad,
                    maskTextLayer: maskTxt,
                    glowTextLayer: glowLayer,
                    model: entry.model,
                    wordIndex: entry.idx,
                    baseCenter: center
                )
                wordItems.append(wItem)
                curX += entry.size.width
            }
            curY += rowH + 2
        }

        var subField: NSTextField?
        if line.hasSubText, showSubLines, let subText = line.subText {
            let subSize = max(10.0, fontSize * 0.58)
            let subFont = NSFont.systemFont(ofSize: CGFloat(subSize), weight: .medium)
            let tf = NSTextField(wrappingLabelWithString: subText)
            tf.font = subFont
            tf.textColor = NSColor(srgbRed: 0xCB / 255.0, green: 0xD5 / 255.0, blue: 0xE1 / 255.0, alpha: 0.65)
            tf.alignment = centered ? .center : .left
            tf.isEditable = false
            tf.isSelectable = false
            tf.isBezeled = false
            tf.drawsBackground = false
            tf.maximumNumberOfLines = 3
            tf.preferredMaxLayoutWidth = CGFloat(maxW)
            let subMeasured = (subText as NSString).boundingRect(
                with: NSSize(width: maxW, height: 300),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: subFont]
            )
            let subH = ceil(subMeasured.height) + 4
            tf.frame = CGRect(x: 0, y: curY + 3, width: maxW, height: subH)
            container.addSubview(tf)
            subField = tf
            curY += subH + 5
        }

        let totalHeight = max(28.0, Double(curY + 2))
        container.frame = CGRect(x: 0, y: 0, width: viewportWidth, height: totalHeight)
        contentLayer.bounds = CGRect(x: 0, y: 0, width: viewportWidth, height: totalHeight)
        contentLayer.anchorPoint = CGPoint(x: centered ? 0.5 : 0.0, y: 0.5)
        contentLayer.position = CGPoint(x: centered ? viewportWidth * 0.5 : 0.0, y: totalHeight * 0.5)

        let lineItem = LyricLineVisualItem(
            container: container,
            contentLayer: contentLayer,
            model: line,
            words: wordItems,
            subTextField: subField,
            isLeftOrigin: !centered
        )
        lineItem.measuredHeight = totalHeight
        _ = isGamingMode
        return lineItem
    }

    static func applyLineTransform(
        line: LyricLineVisualItem,
        viewportWidth: Double,
        currentY: Double,
        currentScale: Double,
        opacity: Double
    ) {
        line.container.isHidden = opacity <= 0.005
        line.container.alphaValue = CGFloat(opacity)
        line.container.frame = CGRect(x: 0, y: CGFloat(currentY), width: CGFloat(viewportWidth), height: CGFloat(line.measuredHeight))
        line.contentLayer.transform = CATransform3DMakeScale(CGFloat(currentScale), CGFloat(currentScale), 1.0)
    }

    static func applyInterludeTransform(
        slot: InterludeSlotItem,
        currentY: Double,
        currentScale: Double,
        opacity: Double
    ) {
        slot.container.isHidden = opacity <= 0.01
        slot.container.alphaValue = CGFloat(opacity)
        slot.container.frame.origin = CGPoint(x: CGFloat(slot.baseX), y: CGFloat(currentY))
        slot.dotsGroupLayer.transform = CATransform3DMakeScale(CGFloat(currentScale), CGFloat(currentScale), 1.0)
    }

    static func buildInterludeSlot(
        centered: Bool,
        viewportWidth: Double,
        orbSize: Double = 10.0,
        spacing: Double = 14.0,
        accentColor: NSColor,
        isGamingMode: Bool
    ) -> InterludeSlotItem {
        let totalW = orbSize * 3 + spacing * 2 + 24
        let height = orbSize + 24
        let startX = centered ? max(0, (viewportWidth - totalW) * 0.5) : 0.0

        let container = FlippedView(frame: CGRect(x: startX, y: 0, width: totalW, height: height))
        container.wantsLayer = true
        container.isHidden = true
        container.alphaValue = 0.0

        let dotsGroup = CALayer()
        dotsGroup.bounds = CGRect(x: 0, y: 0, width: totalW, height: height)
        dotsGroup.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        dotsGroup.position = CGPoint(x: totalW * 0.5, y: height * 0.5)
        container.layer?.addSublayer(dotsGroup)

        var dots: [CALayer] = []
        var basePositions: [CGPoint] = []
        for i in 0..<3 {
            let dot = CALayer()
            let x = 12.0 + Double(i) * (orbSize + spacing)
            let y = (height - orbSize) * 0.5
            dot.bounds = CGRect(x: 0, y: 0, width: orbSize, height: orbSize)
            dot.cornerRadius = CGFloat(orbSize * 0.5)
            dot.backgroundColor = NSColor.white.cgColor
            dot.opacity = 0.35
            dot.shadowColor = accentColor.cgColor
            dot.shadowRadius = CGFloat(orbSize * 0.7)
            dot.shadowOffset = .zero
            dot.shadowOpacity = isGamingMode ? 0.0 : 0.8
            let center = CGPoint(x: x + orbSize * 0.5, y: y + orbSize * 0.5)
            dot.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            dot.position = center
            dotsGroup.addSublayer(dot)
            dots.append(dot)
            basePositions.append(center)
        }

        return InterludeSlotItem(container: container, dotsGroupLayer: dotsGroup, dots: dots, dotBasePositions: basePositions, baseX: startX)
    }

    static func computeStaticLayout(
        visuals: [LyricLineVisualItem],
        interludeSlot: InterludeSlotItem?,
        lineGap: Double = 26.0,
        interludeHeight: Double = 36.0,
        interludeGap: Double = 28.0,
        minHeight: Double = 28.0
    ) {
        var accumulatedY = 0.0
        for (i, item) in visuals.enumerated() {
            item.measuredHeight = max(minHeight, item.measuredHeight)
            if item.hasPrecedingInterlude, let slot = interludeSlot {
                slot.staticTop = (i == 0 || accumulatedY == 0) ? 0.0 : accumulatedY
                accumulatedY += interludeHeight + interludeGap
            }
            item.staticTop = accumulatedY
            item.staticCenter = accumulatedY + (item.measuredHeight * 0.5)
            accumulatedY += item.measuredHeight + lineGap
        }
    }

    static func triggerStaggeredWaveOffsets(visuals: [LyricLineVisualItem], activeIndex: Int, currentTimeSec: Double) {
        for (i, item) in visuals.enumerated() {
            let dist = abs(i - activeIndex)
            let delay = Double(min(dist, 4)) * delayPerLine
            item.startTimeOffset = currentTimeSec + delay
            item.isSettled = false
        }
    }

    static func updateInactiveWords(line: LyricLineVisualItem, isPast: Bool, dt: Double) {
        let targetOffset: Double = isPast ? 1.0 : 0.0
        let targetNum = NSNumber(value: targetOffset)

        for w in line.words {
            if abs(w.lastProgress - targetOffset) > 0.001 {
                w.lastProgress = targetOffset
                w.gradientLayer.locations = [0.0, targetNum, targetNum, 1.0]
            }
            if w.isSettled && abs(w.currentTranslateY) < 0.01 && abs(w.currentScale - 1.0) < 0.01 && w.currentGlowOpacity < 0.01 {
                continue
            }

            let k = min(1.0, 18.0 * dt)
            w.currentTranslateY += (0.0 - w.currentTranslateY) * k
            w.currentScale += (1.0 - w.currentScale) * k
            w.currentGlowOpacity += (0.0 - w.currentGlowOpacity) * k

            w.layer.position = CGPoint(x: w.baseCenter.x, y: w.baseCenter.y + w.currentTranslateY)
            w.layer.transform = CATransform3DMakeScale(CGFloat(w.currentScale), CGFloat(w.currentScale), 1.0)
            if w.currentGlowOpacity > 0.015 {
                w.glowTextLayer.isHidden = false
                w.glowTextLayer.shadowOpacity = Float(w.currentGlowOpacity)
                w.glowTextLayer.opacity = Float(w.currentGlowOpacity * 0.45)
            } else {
                w.glowTextLayer.isHidden = true
                w.glowTextLayer.shadowOpacity = 0.0
            }

            w.isSettled = abs(w.currentTranslateY) < 0.05 && abs(w.currentScale - 1.0) < 0.01 && w.currentGlowOpacity < 0.015
        }
    }

    static func updateWordWave(line: LyricLineVisualItem, effectivePos: TimeInterval, dt: Double, isGamingMode: Bool) -> Bool {
        guard !line.words.isEmpty else { return true }

        var allSettled = true
        let nowMs = effectivePos * 1000.0
        let lineStartMs = line.model.timestamp * 1000.0
        let lineEndMs = line.lineEndMs > lineStartMs
            ? line.lineEndMs
            : (line.model.endTime * 1000.0 > lineStartMs ? line.model.endTime * 1000.0 : lineStartMs + 3500.0)
        let hasWordSync = line.model.hasWordSync

        let n = line.words.count
        let spread = min(3.0, max(1.0, Double(n) * 0.85))
        let lineDur = max(350.0, lineEndMs - lineStartMs)
        let t = max(0.0, min(1.0, (nowMs - lineStartMs) / (lineDur * 0.94)))
        let wavePos = t * (Double(n - 1) + spread)

        for i in 0..<n {
            let w = line.words[i]
            let p: Double
            if !hasWordSync {
                p = max(0.0, min(1.0, (wavePos - Double(i)) / spread))
            } else {
                let wordStartMs = (w.model?.timestamp ?? line.model.timestamp) * 1000.0
                let wordEndMs = (w.model?.endTime ?? line.model.endTime) * 1000.0
                let targetEndMs: Double
                if i + 2 < n, let m2 = line.words[i + 2].model {
                    targetEndMs = m2.endTime * 1000.0
                } else {
                    targetEndMs = max(wordEndMs + 350.0, lineEndMs)
                }
                let sweepMs = max(450.0, min(2400.0, targetEndMs - wordStartMs))
                p = max(0.0, min(1.0, (nowMs - wordStartMs) / sweepMs))
            }

            if abs(p - w.lastProgress) > 0.002 || (p <= 0.001 && w.lastProgress != 0.0) || (p >= 0.999 && w.lastProgress != 1.0) {
                w.lastProgress = p
                if p <= 0.001 {
                    w.gradientLayer.locations = [0.0, 0.0, 0.0, 1.0]
                } else if p >= 0.999 {
                    w.gradientLayer.locations = [0.0, 1.0, 1.0, 1.0]
                } else {
                    let s1 = NSNumber(value: max(0.0, p - 0.07))
                    let s2 = NSNumber(value: min(1.0, p + 0.07))
                    w.gradientLayer.locations = [0.0, s1, s2, 1.0]
                }
            }

            let waveSin = (p > 0.0 && p < 1.0) ? sin(p * Double.pi) : 0.0
            let targetY = -waveSin * 3.5
            let targetScale = 1.0 + (0.045 * waveSin)
            let targetGlow = isGamingMode ? 0.0 : 0.75 * waveSin

            let kMotion = min(1.0, 20.0 * dt)
            w.currentTranslateY += (targetY - w.currentTranslateY) * kMotion
            w.currentScale += (targetScale - w.currentScale) * kMotion

            if isGamingMode {
                w.currentGlowOpacity = 0.0
            } else {
                w.currentGlowOpacity += (targetGlow - w.currentGlowOpacity) * min(1.0, 16.0 * dt)
            }

            w.layer.position = CGPoint(x: w.baseCenter.x, y: w.baseCenter.y + w.currentTranslateY)
            w.layer.transform = CATransform3DMakeScale(CGFloat(w.currentScale), CGFloat(w.currentScale), 1.0)
            if !isGamingMode && w.currentGlowOpacity > 0.015 {
                w.glowTextLayer.isHidden = false
                w.glowTextLayer.shadowOpacity = Float(w.currentGlowOpacity)
                w.glowTextLayer.opacity = Float(w.currentGlowOpacity * 0.45)
            } else {
                w.glowTextLayer.isHidden = true
                w.glowTextLayer.shadowOpacity = 0.0
            }

            w.isSettled = (p <= 0.001 || p >= 0.999) && abs(w.currentTranslateY) < 0.05 && abs(w.currentScale - 1.0) < 0.01
            if !w.isSettled { allSettled = false }
        }

        return allSettled
    }

    static func resetVisualsOnSeek(visuals: [LyricLineVisualItem], effectivePos: TimeInterval) {
        let nowMs = effectivePos * 1000.0
        for line in visuals {
            line.velocityY = 0.0
            guard !line.words.isEmpty else { continue }

            let lineStartMs = line.model.timestamp * 1000.0
            let lineEndMs = line.lineEndMs > lineStartMs
                ? line.lineEndMs
                : (line.model.endTime * 1000.0 > lineStartMs ? line.model.endTime * 1000.0 : lineStartMs + 3500.0)
            let hasWordSync = line.model.hasWordSync

            let n = line.words.count
            let spread = min(3.0, max(1.0, Double(n) * 0.85))
            let lineDur = max(350.0, lineEndMs - lineStartMs)
            let t = max(0.0, min(1.0, (nowMs - lineStartMs) / (lineDur * 0.94)))
            let wavePos = t * (Double(n - 1) + spread)

            for i in 0..<n {
                let w = line.words[i]
                w.velocityY = 0
                w.velocityScale = 0
                w.velocityGlow = 0
                w.currentTranslateY = 0
                w.currentScale = 1.0
                w.currentGlowOpacity = 0.0

                w.layer.position = w.baseCenter
                w.layer.transform = CATransform3DIdentity
                w.glowTextLayer.isHidden = true
                w.glowTextLayer.shadowOpacity = 0.0
                w.glowTextLayer.opacity = 0.0

                let p: Double
                if !hasWordSync {
                    p = max(0.0, min(1.0, (wavePos - Double(i)) / spread))
                } else {
                    let wordStartMs = (w.model?.timestamp ?? line.model.timestamp) * 1000.0
                    let wordEndMs = (w.model?.endTime ?? line.model.endTime) * 1000.0
                    let targetEndMs: Double
                    if i + 2 < n, let m2 = line.words[i + 2].model {
                        targetEndMs = m2.endTime * 1000.0
                    } else {
                        targetEndMs = max(wordEndMs + 350.0, lineEndMs)
                    }
                    let sweepMs = max(450.0, min(2400.0, targetEndMs - wordStartMs))
                    p = max(0.0, min(1.0, (nowMs - wordStartMs) / sweepMs))
                }

                w.lastProgress = p
                if p <= 0.001 {
                    w.gradientLayer.locations = [0.0, 0.0, 0.0, 1.0]
                } else if p >= 0.999 {
                    w.gradientLayer.locations = [0.0, 1.0, 1.0, 1.0]
                } else {
                    w.gradientLayer.locations = [0.0, NSNumber(value: max(0.0, p - 0.07)), NSNumber(value: min(1.0, p + 0.07)), 1.0]
                }
                w.isSettled = true
            }
        }
    }

    static func applyLyricColors(visuals: [LyricLineVisualItem], colors: ThemedLyricColors, isGamingMode: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let gradColors = [
            colors.activeColor.cgColor,
            colors.activeColor.cgColor,
            colors.inactiveColor.cgColor,
            colors.inactiveColor.cgColor
        ]
        for line in visuals {
            for w in line.words {
                w.gradientLayer.colors = gradColors
                w.glowTextLayer.shadowColor = colors.accentGlowColor.cgColor
                if isGamingMode {
                    w.glowTextLayer.shadowOpacity = 0.0
                }
            }
        }
        CATransaction.commit()
    }

    static func updateAccentColor(visuals: [LyricLineVisualItem], slot: InterludeSlotItem?, accent: NSColor, isGamingMode: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for line in visuals {
            for w in line.words {
                w.glowTextLayer.shadowColor = accent.cgColor
                if isGamingMode { w.glowTextLayer.shadowOpacity = 0.0 }
            }
        }
        if let slot = slot {
            for dot in slot.dots {
                dot.shadowColor = accent.cgColor
                dot.shadowOpacity = isGamingMode ? 0.0 : 0.8
            }
        }
        CATransaction.commit()
    }

    static func findCurrentLyricLineIndex(lines: [LyricLine], current: TimeInterval) -> Int {
        guard !lines.isEmpty else { return -1 }
        if current < lines[0].timestamp { return -1 }

        var low = 0
        var high = lines.count - 1
        var result = 0
        while low <= high {
            let mid = low + (high - low) / 2
            if lines[mid].timestamp <= current {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }
}
