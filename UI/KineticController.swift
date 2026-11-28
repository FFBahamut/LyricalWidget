import AppKit
import QuartzCore

enum KineticTemplateType {
    case editorialCalm
    case popRhythmic
    case rapHighEnergy
}

final class KineticWordItem {
    let text: String
    let startTime: TimeInterval
    let endTime: TimeInterval
    let layer: CALayer
    var basePosition: CGPoint
    var centerOffset: CGPoint = .zero

    var attachedIcon: CALayer?
    var baselineShift: Double = 0.0
    var targetOpacity: Double = 1.0

    var triggered: Bool = false
    var triggerTimeSec: Double = 0.0
    var progress: Double = 0.0

    init(text: String, startTime: TimeInterval, endTime: TimeInterval, layer: CALayer, basePosition: CGPoint) {
        self.text = text
        self.startTime = startTime
        self.endTime = endTime
        self.layer = layer
        self.basePosition = basePosition
    }
}

final class PosterTransitionInfo {
    var nextBackdropColor: NSColor = .black
    var isPushDownSwap: Bool = false
    var pushTranslateY: Double = 0.0
    var pushProgress: Double = 0.0
    var portalLocked: Bool = false
    var portalHeroRelX: Double = 0.5
}

final class KineticPhraseVisual {
    let container: CALayer
    var worldAnchor: CGPoint = .zero
    var visualSize: CGSize = .zero
    var templateType: KineticTemplateType = .popRhythmic
    var lineIndex: Int = 0
    var lineStartTime: TimeInterval = 0
    var lineEndTime: TimeInterval = 0
    var words: [KineticWordItem] = []

    var isExiting: Bool = false
    var currentOpacity: Double = 1.0
    var baseZoom: Double = 1.0
    var targetCameraAngle: Double = 0.0

    var isPosterMode: Bool = false
    var backdropColor: NSColor = NSColor(srgbRed: 9 / 255.0, green: 9 / 255.0, blue: 11 / 255.0, alpha: 1.0)
    var triggerZoomPunch: Bool = false

    var hasPortalLetter: Bool = false
    var currentContainerScale: Double = 1.0
    var currentContainerZoom: Double = 1.0
    var posterInfo: PosterTransitionInfo?
    var templateCustomUpdate: ((TimeInterval, Double, Double) -> Void)?

    init(container: CALayer) {
        self.container = container
    }

    func applyContainerTransform() {
        let ax: CGFloat = hasPortalLetter ? CGFloat(max(0.15, min(0.85, posterInfo?.portalHeroRelX ?? 0.5))) : 0.5
        let ay: CGFloat = hasPortalLetter ? 0.6 : 0.5
        let s = CGFloat(currentContainerScale * currentContainerZoom)
        let ty = CGFloat(posterInfo?.pushTranslateY ?? 0.0)
        container.anchorPoint = CGPoint(x: ax, y: ay)
        container.position = CGPoint(x: worldAnchor.x, y: worldAnchor.y + ty)
        var t = CATransform3DMakeScale(s, s, 1.0)
        if abs(targetCameraAngle) > 1.0 && isPosterMode {
            t = CATransform3DRotate(t, CGFloat(targetCameraAngle * .pi / 180.0), 0, 0, 1)
        }
        container.transform = t
    }

    func catchUpToTime(_ effectivePos: TimeInterval) {
        for w in words {
            if w.startTime <= effectivePos {
                w.triggered = true
                w.progress = 1.0
                w.layer.opacity = Float(w.targetOpacity)
                w.layer.position = CGPoint(x: w.basePosition.x, y: w.basePosition.y + w.baselineShift)
                w.layer.transform = CATransform3DIdentity
                if let icon = w.attachedIcon {
                    icon.opacity = 1.0
                    icon.transform = CATransform3DIdentity
                }
            }
        }
    }

    func update(effectivePos: TimeInterval, dt: Double, currentTimeSec: Double, bassEnergy: Double) {
        if currentContainerScale < 0.999 {
            currentContainerScale += (1.0 - currentContainerScale) * min(1.0, 16.0 * dt)
        }
        applyContainerTransform()
        templateCustomUpdate?(effectivePos, dt, bassEnergy)

        let leadIn = 0.045
        for w in words {
            if effectivePos >= (w.startTime - leadIn) {
                if !w.triggered {
                    w.triggered = true
                    w.triggerTimeSec = currentTimeSec
                }
                let elapsed = max(0.0, currentTimeSec - w.triggerTimeSec)
                let enterDur = max(0.22, min(0.32, (w.endTime - w.startTime) * 0.85))
                let rawT = max(0.0, min(1.0, elapsed / enterDur))
                let easeT = 1.0 - pow(1.0 - rawT, 3.0)
                w.progress = max(w.progress, easeT)
                let p = w.progress

                w.layer.opacity = Float(p * w.targetOpacity)
                let dy = (16.0 * (1.0 - p)) + (w.baselineShift * p)
                let sc = 0.92 + (0.08 * p)
                w.layer.position = CGPoint(x: w.basePosition.x, y: w.basePosition.y + dy)
                w.layer.transform = CATransform3DMakeScale(CGFloat(sc), CGFloat(sc), 1.0)

                if let icon = w.attachedIcon {
                    icon.opacity = Float(p)
                    let isc = 0.82 + (0.18 * p)
                    icon.transform = CATransform3DMakeScale(CGFloat(isc), CGFloat(isc), 1.0)
                }
            } else if !w.triggered {
                w.layer.opacity = 0.0
                w.layer.position = CGPoint(x: w.basePosition.x, y: w.basePosition.y + 16.0)
                w.layer.transform = CATransform3DMakeScale(0.92, 0.92, 1.0)
                if let icon = w.attachedIcon {
                    icon.opacity = 0.0
                    icon.transform = CATransform3DMakeScale(0.82, 0.82, 1.0)
                }
            }
        }
    }

    func getActiveWord(at effectivePos: TimeInterval) -> KineticWordItem? {
        guard !words.isEmpty else { return nil }
        for w in words where effectivePos >= w.startTime && effectivePos <= w.endTime {
            return w
        }
        var latest: KineticWordItem?
        for w in words where effectivePos >= w.startTime {
            latest = w
        }
        return latest ?? words[0]
    }

    func getWordWorldCenter(_ word: KineticWordItem) -> CGPoint {
        let dx = word.centerOffset.x - (visualSize.width * 0.5)
        let dy = word.centerOffset.y - (visualSize.height * 0.5)
        if abs(targetCameraAngle) > 0.1 {
            let rad = targetCameraAngle * .pi / 180.0
            let rx = (dx * cos(rad)) - (dy * sin(rad))
            let ry = (dx * sin(rad)) + (dy * cos(rad))
            return CGPoint(x: worldAnchor.x + rx, y: worldAnchor.y + ry)
        }
        return CGPoint(x: worldAnchor.x + dx, y: worldAnchor.y + dy)
    }
}

final class KineticCameraController {
    var camX: Double = 0.0
    var camY: Double = 0.0
    var camZoom: Double = 1.0
    var camAngle: Double = 0.0

    var targetCamX: Double = 0.0
    var targetCamY: Double = 0.0
    var targetCamZoom: Double = 1.0
    var targetCamAngle: Double = 0.0

    var baseZoom: Double = 1.0
    private(set) var beatPulseZoom: Double = 0.0
    private(set) var zoomPunch: Double = 0.0
    var cameraSpeed: Double = 10.5

    func triggerZoomPunch(multiplier: Double = 1.35) {
        zoomPunch = multiplier - 1.0
    }

    func reset(anchor: CGPoint) {
        snapTo(x: anchor.x, y: anchor.y, zoom: 1.0, angle: 0.0)
    }

    func snapTo(x: Double, y: Double, zoom: Double, angle: Double) {
        let sx = x.isFinite ? x : 0.0
        let sy = y.isFinite ? y : 0.0
        let sz = (zoom.isFinite && zoom >= 0.2 && zoom <= 3.0) ? zoom : 1.0
        let sa = angle.isFinite ? max(-90.0, min(90.0, angle)) : 0.0

        camX = sx; targetCamX = sx
        camY = sy; targetCamY = sy
        camZoom = sz; targetCamZoom = sz
        camAngle = sa; targetCamAngle = sa
        baseZoom = sz
        beatPulseZoom = 0.0
        zoomPunch = 0.0
    }

    func focusPhrase(_ phrase: KineticPhraseVisual, lineDurationMs: Double) {
        baseZoom = phrase.baseZoom
        targetCamX = phrase.worldAnchor.x
        targetCamY = phrase.worldAnchor.y
        targetCamZoom = phrase.baseZoom
        targetCamAngle = max(-90.0, min(90.0, phrase.targetCameraAngle))

        if phrase.isPosterMode {
            cameraSpeed = 20.0
        } else if lineDurationMs < 1100.0 {
            cameraSpeed = 16.0
        } else if lineDurationMs < 2800.0 {
            cameraSpeed = 10.5
        } else {
            cameraSpeed = 6.5
        }
    }

    func nudgeTowardWord(_ wordWorldCenter: CGPoint, factor: Double = 0.05) {
        guard wordWorldCenter.x.isFinite && wordWorldCenter.y.isFinite else { return }
        targetCamX += (Double(wordWorldCenter.x) - targetCamX) * factor
        targetCamY += (Double(wordWorldCenter.y) - targetCamY) * factor
    }

    func setZoomCreep(_ progressRatio: Double) {
        let creep = 1.0 + (max(0.0, min(1.0, progressRatio)) * 0.04)
        targetCamZoom = baseZoom * creep
    }

    func update(dt rawDt: Double, beatImpulse: Double, vibeSetting: String) {
        guard rawDt > 0.0 else { return }
        let dt = max(0.001, min(0.033, rawDt))

        var speed = cameraSpeed
        if vibeSetting == "Calm" { speed *= 0.75 }
        else if vibeSetting == "Rap" { speed *= 1.25 }

        if beatImpulse > 0.50 {
            beatPulseZoom = min(0.015, max(0.0, (beatImpulse - 0.50) * 0.025))
        }
        beatPulseZoom *= exp(-dt / 0.12)
        if beatPulseZoom < 0.001 { beatPulseZoom = 0.0 }

        zoomPunch *= exp(-dt / 0.08)
        if zoomPunch < 0.001 { zoomPunch = 0.0 }

        let posFactor = 1.0 - exp(-speed * dt)
        camX += (targetCamX - camX) * posFactor
        camY += (targetCamY - camY) * posFactor

        let zoomFactor = 1.0 - exp(-(speed * 1.05) * dt)
        camZoom += (targetCamZoom - camZoom) * zoomFactor

        let angleFactor = 1.0 - exp(-(speed * 0.90) * dt)
        camAngle += (targetCamAngle - camAngle) * angleFactor

        if !camX.isFinite || !targetCamX.isFinite { camX = 0; targetCamX = 0 }
        if !camY.isFinite || !targetCamY.isFinite { camY = 0; targetCamY = 0 }
        if !camZoom.isFinite || camZoom < 0.3 || camZoom > 3.0 {
            camZoom = max(0.55, min(1.45, camZoom))
            targetCamZoom = camZoom
        }
        camAngle = max(-90.0, min(90.0, camAngle.isFinite ? camAngle : 0.0))
        targetCamAngle = max(-90.0, min(90.0, targetCamAngle.isFinite ? targetCamAngle : 0.0))
    }

    func applyMatrix(vpW rawW: Double, vpH rawH: Double, to worldLayer: CALayer, timeElapsedSec: Double) {
        let vpW = (rawW.isFinite && rawW > 100) ? rawW : 1920.0
        let vpH = (rawH.isFinite && rawH > 100) ? rawH : 1080.0

        let ambientZoom = 1.0 + (sin(timeElapsedSec * 0.35) * 0.008)
        let ambientPanX = cos(timeElapsedSec * 0.25) * 3.5
        let ambientPanY = sin(timeElapsedSec * 0.30) * 2.5

        let finalCamX = camX + ambientPanX
        let finalCamY = camY + ambientPanY
        let finalZoom = camZoom * (1.0 + beatPulseZoom + zoomPunch) * ambientZoom

        let safeCenterX = vpW * 0.52
        let safeCenterY = vpH * 0.46

        var m = CGAffineTransform.identity
        m = m.translatedBy(x: safeCenterX, y: safeCenterY)
        m = m.scaledBy(x: finalZoom, y: finalZoom)
        m = m.rotated(by: -camAngle * .pi / 180.0)
        m = m.translatedBy(x: -finalCamX, y: -finalCamY)

        worldLayer.setAffineTransform(m)
    }
}

final class KineticLayoutDirector {
    private static let connectorWords: Set<String> = [
        "a", "an", "the", "in", "on", "at", "to", "for", "of", "and", "or", "but", "so",
        "is", "it", "my", "your", "i", "you", "we", "he", "she", "me", "us", "be", "was",
        "i'm", "it's", "you're", "we're", "they're", "all", "with", "from", "by", "as", "if",
        "not", "no", "that", "this", "do", "did", "up", "down", "out", "off", "too"
    ]

    private static let spatialLowKeywords: Set<String> = ["low", "down", "floor", "under", "bottom", "deep", "sink", "fall"]
    private static let spatialHighKeywords: Set<String> = ["high", "up", "sky", "top", "above", "rise", "fly", "crown"]
    private static let ribbonKeywords: Set<String> = ["line", "lines", "bar", "bars", "cut", "stripe", "edge", "rule"]
    private static let whipTurnKeywords: Set<String> = ["turn", "spin", "flip", "twist", "switch", "roll", "round", "back"]
    private static let slamKeywords: Set<String> = ["drop", "stop", "wait", "hit", "boom", "break", "crash", "freeze"]
    private static let splitWedgeKeywords: Set<String> = ["split", "half", "side", "between", "slice", "sharp", "through"]

    private static let wordToIconKey: [String: String] = [
        "heart": "heart", "hearts": "heart", "love": "heart", "loves": "heart", "loved": "heart", "loving": "heart",
        "fire": "fire", "burn": "fire", "burning": "fire", "burns": "fire", "flame": "fire", "flames": "fire", "blaze": "fire",
        "time": "time", "clock": "time", "wait": "time", "waiting": "time", "hours": "time", "minutes": "time", "forever": "time",
        "night": "moon", "nights": "moon", "moon": "moon", "dark": "moon", "darkness": "moon", "midnight": "moon",
        "star": "star", "stars": "star", "shine": "star", "shining": "star", "sky": "star", "skies": "star", "light": "star", "glow": "star",
        "rain": "rain", "raining": "rain", "tears": "rain", "tear": "rain", "cry": "rain", "crying": "rain", "drown": "rain",
        "crown": "crown", "king": "crown", "queen": "crown", "royalty": "crown", "reign": "crown",
        "eyes": "eye", "eye": "eye", "see": "eye", "seeing": "eye", "look": "eye", "looking": "eye", "blind": "eye",
        "angel": "angel", "angels": "angel", "wings": "angel", "wing": "angel", "heaven": "angel", "fly": "angel",
        "bolt": "bolt", "spark": "bolt", "sparks": "bolt", "flash": "bolt", "thunder": "bolt", "lightning": "bolt", "electric": "bolt",
        "music": "music", "song": "music", "songs": "music", "beat": "music", "beats": "music", "melody": "music", "rhythm": "music",
        "diamond": "diamond", "diamonds": "diamond", "ice": "diamond", "gold": "diamond", "golden": "diamond", "cold": "diamond"
    ]

    var isPosterDimMode: Bool = true
    private var currentAnchor: CGPoint = .zero
    private var phraseCounter: Int = 0
    private var lastIconLineIndex: Int = -99
    private var posterPhraseCounter: Int = 0
    private var lastPosterLayout: Int = -1
    private var lastSemanticTrigger: String?
    private var lastWhipAngle: Double = 0.0
    private var lastRotatingLayout: Int = -1

    func reset() {
        currentAnchor = .zero
        phraseCounter = 0
        lastIconLineIndex = -99
        posterPhraseCounter = 0
        lastPosterLayout = -1
        lastSemanticTrigger = nil
        lastWhipAngle = 0.0
        lastRotatingLayout = -1
    }

    func createPhrase(
        line: LyricLine,
        lineIndex: Int,
        allLines: [LyricLine],
        palette: VibePalette,
        vibeSetting: String,
        kineticPreset: String,
        viewportSize: CGSize
    ) -> KineticPhraseVisual {
        if kineticPreset.caseInsensitiveCompare("Poster") == .orderedSame {
            return buildPosterPhrase(line: line, lineIndex: lineIndex, allLines: allLines, palette: palette, viewportSize: viewportSize)
        }
        return buildEditorialPhrase(line: line, lineIndex: lineIndex, allLines: allLines, palette: palette, vibeSetting: vibeSetting, viewportSize: viewportSize)
    }

    private func computeLineDuration(line: LyricLine, lineIndex: Int, allLines: [LyricLine]) -> TimeInterval {
        if lineIndex + 1 < allLines.count {
            let diff = allLines[lineIndex + 1].timestamp - line.timestamp
            if diff > 0.4 && diff < 10.0 { return diff }
        } else if line.duration > 0 {
            return line.duration
        }
        return 3.5
    }

    private func extractWordTimings(line: LyricLine, lineDuration: TimeInterval) -> [(text: String, start: TimeInterval, end: TimeInterval)] {
        if line.hasWordSync, let words = line.words, !words.isEmpty {
            return words.map { ($0.text, $0.timestamp, $0.timestamp + $0.duration) }
        }
        let split = line.text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard !split.isEmpty else { return [(line.text, line.timestamp, line.timestamp + lineDuration)] }

        let totalChars = max(1, split.reduce(0) { $0 + max(1, $1.count) })
        let vocalSpan = min(lineDuration, max(1.2, Double(split.count) * 0.45))
        var acc = 0.0
        var out: [(String, TimeInterval, TimeInterval)] = []
        for s in split {
            let wSpan = (Double(max(1, s.count)) / Double(totalChars)) * vocalSpan
            let start = line.timestamp + acc
            let end = start + wSpan
            acc += wSpan
            out.append((s, start, end))
        }
        return out
    }

    private func computeNextAnchor(counter: Int, vpW: Double, vpH: Double) -> CGPoint {
        let stepX = vpW * 0.12
        let stepY = vpH * 0.10
        switch counter % 4 {
        case 0: return CGPoint(x: stepX * 0.5, y: stepY * 0.5)
        case 1: return CGPoint(x: -stepX * 0.4, y: stepY * 0.8)
        case 2: return CGPoint(x: stepX * 0.6, y: -stepY * 0.5)
        default: return CGPoint(x: -stepX * 0.5, y: -stepY * 0.6)
        }
    }

    private func cleanWord(_ raw: String) -> String {
        raw.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?\"':;()[]{}“”`~-—"))
    }

    private func identifyHeroWords(_ words: [(text: String, start: TimeInterval, end: TimeInterval)]) -> Set<Int> {
        var heroes = Set<Int>()
        guard !words.isEmpty else { return heroes }

        for (i, w) in words.enumerated() {
            if Self.wordToIconKey[cleanWord(w.text).lowercased()] != nil {
                heroes.insert(i)
                break
            }
        }

        var bestIdx = -1
        var maxLen = 0
        for (i, w) in words.enumerated() where !heroes.contains(i) {
            let clean = cleanWord(w.text)
            if !Self.connectorWords.contains(clean.lowercased()) && clean.count > maxLen {
                maxLen = clean.count
                bestIdx = i
            }
        }
        if bestIdx >= 0 { heroes.insert(bestIdx) }

        if words.count >= 6 && heroes.count < 2 {
            let lastIdx = words.count - 1
            let lastClean = cleanWord(words[lastIdx].text)
            if !Self.connectorWords.contains(lastClean.lowercased()) {
                heroes.insert(lastIdx)
            }
        }
        if heroes.isEmpty { heroes.insert(words.count - 1) }
        if words.count <= 3 && heroes.count > 1, let first = heroes.min() {
            heroes = [first]
        }
        return heroes
    }

    // MARK: - Font Helpers

    private func serifFont(size: CGFloat, italic: Bool, weight: NSFont.Weight) -> NSFont {
        var font = NSFont(name: "Georgia", size: size) ?? NSFont.systemFont(ofSize: size, weight: weight)
        if italic {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        if weight.rawValue >= NSFont.Weight.semibold.rawValue {
            font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        }
        return font
    }

    private func sansFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: weight)
    }

    private func heavyPosterFont(size: CGFloat) -> NSFont {
        NSFont(name: "Arial Black", size: size)
            ?? NSFont(name: "Impact", size: size)
            ?? NSFont.systemFont(ofSize: size, weight: .black)
    }

    private func condensedFont(size: CGFloat) -> NSFont {
        NSFont(name: "DIN Condensed", size: size)
            ?? NSFont(name: "Impact", size: size)
            ?? NSFont.systemFont(ofSize: size, weight: .black)
    }

    private func makeWordLayer(text: String, font: NSFont, color: NSColor, margin: NSEdgeInsets, backgroundColor: NSColor? = nil) -> (layer: CALayer, size: CGSize) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let sizeMeasured = (text as NSString).size(withAttributes: [.font: font])
        let w = ceil(sizeMeasured.width) + 10.0
        let h = ceil(sizeMeasured.height) + 6.0
        let boxW = w + margin.left + margin.right
        let boxH = h + margin.top + margin.bottom

        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: boxW, height: boxH)
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.opacity = 0.0
        if let bg = backgroundColor {
            layer.backgroundColor = bg.cgColor
            layer.cornerRadius = 4.0
        }

        let scale: CGFloat = NSScreen.main?.backingScaleFactor ?? 2.0
        let pxW = max(4, Int(ceil(boxW * scale)))
        let pxH = max(4, Int(ceil(boxH * scale)))
        if let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: pxW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) {
            ctx.scaleBy(x: scale, y: scale)
            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsCtx
            (text as NSString).draw(at: NSPoint(x: margin.left + 4.0, y: margin.bottom + 2.0), withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
            layer.contents = ctx.makeImage()
            layer.contentsScale = scale
        }

        return (layer, CGSize(width: boxW, height: boxH))
    }

    private func makeIconLayer(key: String, color: NSColor, size: CGFloat) -> CALayer {
        let path = CGMutablePath()
        switch key {
        case "heart":
            path.move(to: CGPoint(x: 12, y: 21.35))
            path.addCurve(to: CGPoint(x: 2, y: 6.5), control1: CGPoint(x: 11.5, y: 20.9), control2: CGPoint(x: 2, y: 12.3))
            path.addCurve(to: CGPoint(x: 7.5, y: 1), control1: CGPoint(x: 2, y: 3.5), control2: CGPoint(x: 4.5, y: 1))
            path.addCurve(to: CGPoint(x: 12, y: 3.1), control1: CGPoint(x: 9.2, y: 1), control2: CGPoint(x: 10.9, y: 1.8))
            path.addCurve(to: CGPoint(x: 16.5, y: 1), control1: CGPoint(x: 13.1, y: 1.8), control2: CGPoint(x: 14.8, y: 1))
            path.addCurve(to: CGPoint(x: 22, y: 6.5), control1: CGPoint(x: 19.5, y: 1), control2: CGPoint(x: 22, y: 3.5))
            path.addCurve(to: CGPoint(x: 12, y: 21.35), control1: CGPoint(x: 22, y: 12.3), control2: CGPoint(x: 12.5, y: 20.9))
            path.closeSubpath()
        case "star":
            path.move(to: CGPoint(x: 12, y: 2))
            path.addQuadCurve(to: CGPoint(x: 22, y: 12), control: CGPoint(x: 12, y: 12))
            path.addQuadCurve(to: CGPoint(x: 12, y: 22), control: CGPoint(x: 12, y: 12))
            path.addQuadCurve(to: CGPoint(x: 2, y: 12), control: CGPoint(x: 12, y: 12))
            path.addQuadCurve(to: CGPoint(x: 12, y: 2), control: CGPoint(x: 12, y: 12))
            path.closeSubpath()
        case "bolt":
            path.move(to: CGPoint(x: 13, y: 2))
            path.addLine(to: CGPoint(x: 5, y: 13))
            path.addLine(to: CGPoint(x: 11, y: 13))
            path.addLine(to: CGPoint(x: 9, y: 22))
            path.addLine(to: CGPoint(x: 19, y: 10))
            path.addLine(to: CGPoint(x: 13, y: 10))
            path.closeSubpath()
        case "crown":
            path.move(to: CGPoint(x: 4, y: 17))
            path.addLine(to: CGPoint(x: 20, y: 17))
            path.addLine(to: CGPoint(x: 22, y: 7))
            path.addLine(to: CGPoint(x: 16, y: 11))
            path.addLine(to: CGPoint(x: 12, y: 4))
            path.addLine(to: CGPoint(x: 8, y: 11))
            path.addLine(to: CGPoint(x: 2, y: 7))
            path.closeSubpath()
        case "diamond":
            path.move(to: CGPoint(x: 6, y: 3))
            path.addLine(to: CGPoint(x: 18, y: 3))
            path.addLine(to: CGPoint(x: 22, y: 9))
            path.addLine(to: CGPoint(x: 12, y: 21))
            path.addLine(to: CGPoint(x: 2, y: 9))
            path.closeSubpath()
        case "moon":
            path.addArc(center: CGPoint(x: 12, y: 12), radius: 9, startAngle: 0.4, endAngle: 4.5, clockwise: false)
        case "fire":
            path.move(to: CGPoint(x: 12, y: 2))
            path.addCurve(to: CGPoint(x: 7, y: 13), control1: CGPoint(x: 10, y: 6), control2: CGPoint(x: 7, y: 8))
            path.addCurve(to: CGPoint(x: 12, y: 21), control1: CGPoint(x: 7, y: 16.5), control2: CGPoint(x: 9.5, y: 19.5))
            path.addCurve(to: CGPoint(x: 17, y: 13), control1: CGPoint(x: 14.5, y: 19.5), control2: CGPoint(x: 17, y: 16.5))
            path.addCurve(to: CGPoint(x: 12, y: 2), control1: CGPoint(x: 17, y: 9), control2: CGPoint(x: 14, y: 5))
        default:
            path.addEllipse(in: CGRect(x: 4, y: 4, width: 16, height: 16))
        }

        let host = CALayer()
        host.bounds = CGRect(x: 0, y: 0, width: size + 12, height: size)
        host.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        host.opacity = 0.0

        let shape = CAShapeLayer()
        var scale = CGAffineTransform(scaleX: size / 24.0, y: size / 24.0)
        shape.path = path.copy(using: &scale)
        shape.strokeColor = color.cgColor
        shape.fillColor = NSColor.clear.cgColor
        shape.lineWidth = 2.0
        shape.lineJoin = .round
        shape.lineCap = .round
        shape.frame = CGRect(x: 4, y: 0, width: size, height: size)
        host.addSublayer(shape)
        return host
    }

    // MARK: - Editorial Preset

    private func buildEditorialPhrase(
        line: LyricLine,
        lineIndex: Int,
        allLines: [LyricLine],
        palette: VibePalette,
        vibeSetting: String,
        viewportSize: CGSize
    ) -> KineticPhraseVisual {
        phraseCounter += 1
        let vpW = viewportSize.width > 200 ? Double(viewportSize.width) : 1920.0
        let vpH = viewportSize.height > 200 ? Double(viewportSize.height) : 1080.0
        let lineDuration = computeLineDuration(line: line, lineIndex: lineIndex, allLines: allLines)
        let rawWords = extractWordTimings(line: line, lineDuration: lineDuration)
        let wps = Double(rawWords.count) / max(0.4, lineDuration)

        let template: KineticTemplateType
        if vibeSetting == "Calm" { template = .editorialCalm }
        else if vibeSetting == "Rap" { template = .rapHighEnergy }
        else if vibeSetting == "Pop" { template = .popRhythmic }
        else {
            template = wps < 2.2 ? .editorialCalm : (wps < 3.4 ? .popRhythmic : .rapHighEnergy)
        }

        currentAnchor = computeNextAnchor(counter: phraseCounter, vpW: vpW, vpH: vpH)

        let accentColor = palette.isMonochrome ? NSColor.white : palette.accent
        let primaryColor = palette.isMonochrome
            ? NSColor(srgbRed: 220 / 255.0, green: 224 / 255.0, blue: 230 / 255.0, alpha: 1.0)
            : NSColor(srgbRed: 245 / 255.0, green: 247 / 255.0, blue: 252 / 255.0, alpha: 1.0)

        let heroes = identifyHeroWords(rawWords)
        var iconWordIdx = -1
        var matchedIconKey: String?
        if template != .rapHighEnergy && wps < 3.2 && lineIndex != lastIconLineIndex + 1 {
            for (i, w) in rawWords.enumerated() {
                if let key = Self.wordToIconKey[cleanWord(w.text).lowercased()] {
                    iconWordIdx = i
                    matchedIconKey = key
                    lastIconLineIndex = lineIndex
                    break
                }
            }
        }

        let container = CALayer()
        let visual = KineticPhraseVisual(container: container)
        visual.templateType = template
        visual.lineIndex = lineIndex
        visual.lineStartTime = line.timestamp
        visual.lineEndTime = line.timestamp + lineDuration
        visual.worldAnchor = currentAnchor
        visual.isPosterMode = false

        let baseFontSize = 52.0
        let numRows: Int
        if template == .popRhythmic {
            numRows = rawWords.count <= 4 ? 1 : (rawWords.count <= 7 ? 2 : 3)
        } else {
            numRows = rawWords.count <= 4 ? 1 : (rawWords.count <= 8 ? 2 : 3)
        }
        let perRow = Int(ceil(Double(rawWords.count) / Double(numRows)))
        var curY: CGFloat = 0

        let hasQuotes = (template == .editorialCalm) && (rawWords.count >= 4 || lineIndex % 3 != 1)
        if hasQuotes {
            let qFont = serifFont(size: CGFloat(baseFontSize * 2.0), italic: false, weight: .bold)
            let (qLayer, qSz) = makeWordLayer(text: "“", font: qFont, color: accentColor.withAlphaComponent(0.16), margin: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0))
            qLayer.anchorPoint = .zero
            qLayer.position = CGPoint(x: 4, y: 0)
            qLayer.opacity = 1.0
            container.addSublayer(qLayer)

            let rule = CALayer()
            rule.frame = CGRect(x: 8, y: qSz.height * 0.68, width: 56, height: 1.5)
            rule.backgroundColor = accentColor.withAlphaComponent(0.35).cgColor
            container.addSublayer(rule)
            curY = qSz.height * 0.78
        }

        var maxBlockW: CGFloat = 0
        var rowViews: [(views: [(layer: CALayer, size: CGSize, wordItem: KineticWordItem?, iconLayer: CALayer?)], width: CGFloat, height: CGFloat)] = []

        for r in 0..<numRows {
            let start = r * perRow
            let end = min(rawWords.count, start + perRow)
            if start >= end { continue }

            var itemsInRow: [(layer: CALayer, size: CGSize, wordItem: KineticWordItem?, iconLayer: CALayer?)] = []
            var rW: CGFloat = 0
            var rH: CGFloat = 0

            for i in start..<end {
                let w = rawWords[i]
                let clean = cleanWord(w.text)
                let isHero = heroes.contains(i)
                let isConnector = Self.connectorWords.contains(clean.lowercased())

                let font: NSFont
                let color: NSColor
                let targetOpacity: Double
                let baselineShift: Double
                let display: String
                let margin: NSEdgeInsets

                switch template {
                case .editorialCalm:
                    let sz = isHero ? baseFontSize * 1.25 : (isConnector ? baseFontSize * 0.90 : baseFontSize)
                    font = isConnector ? sansFont(size: CGFloat(sz), weight: .light) : serifFont(size: CGFloat(sz), italic: isHero, weight: isHero ? .semibold : .regular)
                    color = isHero ? accentColor : primaryColor
                    targetOpacity = isConnector ? 0.85 : 1.0
                    baselineShift = 0.0
                    display = (isConnector ? w.text.lowercased() : w.text) + " "
                    margin = rawWords.count <= 3 ? NSEdgeInsets(top: 2, left: 10, bottom: 2, right: 10) : NSEdgeInsets(top: 2, left: 5, bottom: 2, right: 5)
                case .popRhythmic:
                    let sz = isHero ? baseFontSize * 1.28 : (isConnector ? baseFontSize * 0.82 : baseFontSize)
                    font = isConnector ? sansFont(size: CGFloat(sz), weight: .light) : sansFont(size: CGFloat(sz), weight: isHero ? .heavy : .semibold)
                    color = isHero ? accentColor : primaryColor
                    targetOpacity = isConnector ? 0.72 : 1.0
                    baselineShift = isHero ? -5.0 : (isConnector ? 3.0 : 0.0)
                    display = (isHero ? w.text.uppercased() : (isConnector ? w.text.lowercased() : w.text)) + " "
                    margin = NSEdgeInsets(top: 2, left: 4, bottom: 2, right: 4)
                case .rapHighEnergy:
                    let sz = isHero ? baseFontSize * 1.45 : (isConnector ? baseFontSize * 0.90 : baseFontSize)
                    font = condensedFont(size: CGFloat(sz))
                    color = isHero ? accentColor : primaryColor
                    targetOpacity = isConnector ? 0.80 : 1.0
                    baselineShift = 0.0
                    display = w.text.uppercased() + " "
                    margin = NSEdgeInsets(top: 2, left: 3, bottom: 2, right: 3)
                }

                let (wLayer, wSize) = makeWordLayer(text: display, font: font, color: color, margin: margin)
                let wi = KineticWordItem(text: w.text, startTime: w.start, endTime: w.end, layer: wLayer, basePosition: .zero)
                wi.baselineShift = baselineShift
                wi.targetOpacity = targetOpacity

                var iconLayer: CALayer?
                if i == iconWordIdx, let key = matchedIconKey {
                    let il = makeIconLayer(key: key, color: accentColor, size: CGFloat(baseFontSize * 0.85))
                    iconLayer = il
                    wi.attachedIcon = il
                }

                rW += wSize.width + (iconLayer?.bounds.width ?? 0)
                rH = max(rH, wSize.height)
                itemsInRow.append((wLayer, wSize, wi, iconLayer))
            }

            maxBlockW = max(maxBlockW, rW)
            rowViews.append((itemsInRow, rW, rH))
        }

        let blockW = max(240.0, maxBlockW + 48.0)
        for row in rowViews {
            let alignMode = (template == .popRhythmic) ? (phraseCounter % 3) : 0
            var curX: CGFloat = alignMode == 1 ? 24 : (alignMode == 2 ? max(0, blockW - row.width - 24) : max(0, (blockW - row.width) * 0.5))

            for entry in row.views {
                let y = curY + (row.height - entry.size.height) * 0.5
                let center = CGPoint(x: curX + entry.size.width * 0.5, y: y + entry.size.height * 0.5)
                entry.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                entry.layer.position = center
                container.addSublayer(entry.layer)

                if let wi = entry.wordItem {
                    wi.basePosition = center
                    wi.centerOffset = center
                    visual.words.append(wi)
                }
                curX += entry.size.width

                if let iconL = entry.iconLayer {
                    let iy = curY + (row.height - iconL.bounds.height) * 0.5
                    iconL.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                    iconL.position = CGPoint(x: curX + iconL.bounds.width * 0.5, y: iy + iconL.bounds.height * 0.5)
                    container.addSublayer(iconL)
                    curX += iconL.bounds.width
                }
            }
            curY += row.height + 10
        }

        if hasQuotes {
            let qFont = serifFont(size: CGFloat(baseFontSize * 2.0), italic: false, weight: .bold)
            let (qClose, qSz) = makeWordLayer(text: "”", font: qFont, color: accentColor.withAlphaComponent(0.16), margin: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0))
            qClose.anchorPoint = .zero
            qClose.position = CGPoint(x: blockW - qSz.width - 8, y: curY - qSz.height * 0.35)
            qClose.opacity = 1.0
            container.addSublayer(qClose)
            curY += qSz.height * 0.25
        }

        let desired = CGSize(width: blockW, height: max(60.0, curY))
        container.bounds = CGRect(origin: .zero, size: desired)
        visual.visualSize = desired

        switch template {
        case .editorialCalm: visual.targetCameraAngle = (phraseCounter % 2 == 0) ? 1.5 : -1.5
        case .popRhythmic: visual.targetCameraAngle = (phraseCounter % 2 == 0) ? -2.2 : 2.2
        case .rapHighEnergy: visual.targetCameraAngle = (phraseCounter % 2 == 0) ? -2.8 : 2.8
        }

        let zoomX = (vpW * 0.82) / max(1.0, Double(desired.width))
        let zoomY = (vpH * 0.68) / max(1.0, Double(desired.height))
        visual.baseZoom = max(0.55, min(1.45, min(zoomX, zoomY)))

        return visual
    }

    // MARK: - Poster Preset (Brutalist 3-Color Graphic Typography)

    private func buildPosterPhrase(
        line: LyricLine,
        lineIndex: Int,
        allLines: [LyricLine],
        palette: VibePalette,
        viewportSize: CGSize
    ) -> KineticPhraseVisual {
        posterPhraseCounter += 1
        phraseCounter += 1

        if posterPhraseCounter <= 1 {
            lastSemanticTrigger = nil
            lastWhipAngle = 0.0
            lastRotatingLayout = -1
        }

        let vpW = viewportSize.width > 200 ? Double(viewportSize.width) : 1920.0
        let vpH = viewportSize.height > 200 ? Double(viewportSize.height) : 1080.0
        let lineDuration = computeLineDuration(line: line, lineIndex: lineIndex, allLines: allLines)
        let rawWords = extractWordTimings(line: line, lineDuration: lineDuration)
        let wps = Double(rawWords.count) / max(0.4, lineDuration)

        let (deep, mid, accent, inkLight, heroCol) = getPosterPaletteColors(palette)
        let (backdrop, primaryCol, heroColActive, ribbonBg, ribbonFg) = getPosterTheme(deep, mid, accent, inkLight, heroCol, counter: posterPhraseCounter)
        let nextCounter = ((posterPhraseCounter / 3) == ((posterPhraseCounter + 1) / 3)) ? (posterPhraseCounter + 3) : (posterPhraseCounter + 1)
        let (nextBackdrop, _, _, _, _) = getPosterTheme(deep, mid, accent, inkLight, heroCol, counter: nextCounter)

        var semanticTrigger: String?
        var matchedWordIdx = -1
        if line.text.contains("?") || line.text.contains("!") {
            semanticTrigger = "Punctuation"
        } else {
            for (i, w) in rawWords.enumerated() {
                let c = cleanWord(w.text).lowercased()
                if Self.spatialLowKeywords.contains(c) { semanticTrigger = "SpatialLow"; matchedWordIdx = i; break }
                if Self.spatialHighKeywords.contains(c) { semanticTrigger = "SpatialHigh"; matchedWordIdx = i; break }
                if Self.ribbonKeywords.contains(c) { semanticTrigger = "Ribbon"; matchedWordIdx = i; break }
                if Self.whipTurnKeywords.contains(c) { semanticTrigger = "WhipTurn"; matchedWordIdx = i; break }
                if Self.slamKeywords.contains(c) { semanticTrigger = "Slam"; matchedWordIdx = i; break }
                if Self.splitWedgeKeywords.contains(c) { semanticTrigger = "SplitWedge"; matchedWordIdx = i; break }
            }
        }
        if semanticTrigger != nil && semanticTrigger == lastSemanticTrigger {
            semanticTrigger = nil
        }
        lastSemanticTrigger = semanticTrigger

        let targetAngle: Double
        if semanticTrigger == "WhipTurn" {
            targetAngle = lastWhipAngle > 0 ? -90.0 : 90.0
            lastWhipAngle = targetAngle
        } else {
            switch (posterPhraseCounter / 2) % 4 {
            case 1: targetAngle = 90.0
            case 2: targetAngle = -90.0
            default: targetAngle = 0.0
            }
        }

        currentAnchor = computeNextAnchor(counter: phraseCounter, vpW: vpW, vpH: vpH)

        let info = PosterTransitionInfo()
        info.nextBackdropColor = nextBackdrop
        var isPushDownSwap = false
        let visual: KineticPhraseVisual

        if semanticTrigger == "Punctuation" {
            visual = buildPosterPunctuationOrGrid(line: line, words: rawWords, primary: primaryCol, hero: heroColActive, punct: line.text.contains("?") ? "?" : "!")
            lastPosterLayout = 9
        } else if semanticTrigger == "SpatialLow" {
            visual = buildPosterSpatial(words: rawWords, primary: primaryCol, hero: heroColActive, matchedIdx: max(0, matchedWordIdx), isHigh: false)
            lastPosterLayout = 5
        } else if semanticTrigger == "SpatialHigh" {
            visual = buildPosterSpatial(words: rawWords, primary: primaryCol, hero: heroColActive, matchedIdx: max(0, matchedWordIdx), isHigh: true)
            lastPosterLayout = 6
        } else if semanticTrigger == "Ribbon" {
            visual = buildPosterRotatingRibbon(words: rawWords, primary: primaryCol, ribbonBg: ribbonBg, ribbonFg: ribbonFg)
            lastPosterLayout = 7
        } else if semanticTrigger == "Slam" {
            visual = buildPosterBeatSlam(words: rawWords, primary: primaryCol, hero: heroColActive)
            isPushDownSwap = true
            lastPosterLayout = 3
        } else if semanticTrigger == "SplitWedge" {
            if posterPhraseCounter % 2 == 0 {
                visual = buildPosterHorizonSplit(words: rawWords, primary: primaryCol, ribbonBg: ribbonBg, ribbonFg: ribbonFg)
                lastPosterLayout = 8
            } else {
                visual = buildPosterDiagonalWedgeWipe(words: rawWords, primary: primaryCol, wedgeColor: nextBackdrop)
                lastPosterLayout = 11
            }
        } else {
            let triggerPortal = (posterPhraseCounter % 5 == 0) || (rawWords.count >= 1 && rawWords.count <= 3 && lastPosterLayout != 4)
            if triggerPortal {
                visual = buildPosterPortal(words: rawWords, primary: primaryCol, hero: heroColActive, backdrop: backdrop, nextBackdrop: nextBackdrop, info: info)
                lastPosterLayout = 4
            } else if wps >= 3.6 {
                visual = buildPosterBeatSlam(words: rawWords, primary: primaryCol, hero: heroColActive)
                lastPosterLayout = 3
            } else {
                lastRotatingLayout = (lastRotatingLayout + 1) % 7
                switch lastRotatingLayout {
                case 0: visual = buildPosterInterlocking(line: line, words: rawWords, primary: primaryCol, hero: heroColActive)
                case 1: visual = buildPosterInvertedRibbonBar(words: rawWords, primary: primaryCol, ribbonBg: ribbonBg, ribbonFg: ribbonFg)
                case 2, 3: visual = buildPosterHorizonSplit(words: rawWords, primary: primaryCol, ribbonBg: ribbonBg, ribbonFg: ribbonFg)
                case 4: visual = buildPosterVerticalAnchor(words: rawWords, primary: primaryCol, hero: heroColActive)
                case 5: visual = buildPosterRotatingRibbon(words: rawWords, primary: primaryCol, ribbonBg: ribbonBg, ribbonFg: ribbonFg)
                default: visual = buildPosterDiagonalWedgeWipe(words: rawWords, primary: primaryCol, wedgeColor: nextBackdrop)
                }
                lastPosterLayout = lastRotatingLayout
            }

            if rawWords.count <= 3 && posterPhraseCounter % 2 == 0 {
                isPushDownSwap = true
            }
        }

        info.isPushDownSwap = isPushDownSwap
        visual.templateType = .popRhythmic
        visual.lineIndex = lineIndex
        visual.lineStartTime = line.timestamp
        visual.lineEndTime = line.timestamp + lineDuration
        visual.worldAnchor = currentAnchor
        visual.targetCameraAngle = targetAngle
        visual.isPosterMode = true
        visual.backdropColor = backdrop
        visual.triggerZoomPunch = (posterPhraseCounter % 3 == 0)
        visual.posterInfo = info

        let effW = abs(targetAngle) > 45.0 ? visual.visualSize.height : visual.visualSize.width
        let effH = abs(targetAngle) > 45.0 ? visual.visualSize.width : visual.visualSize.height
        let zoomX = (vpW * 0.82) / max(1.0, Double(effW))
        let zoomY = (vpH * 0.68) / max(1.0, Double(effH))
        visual.baseZoom = max(0.55, min(1.45, min(zoomX, zoomY)))

        return visual
    }

    private func getPosterPaletteColors(_ albumPalette: VibePalette) -> (NSColor, NSColor, NSColor, NSColor, NSColor) {
        let dimCap = isPosterDimMode ? 0.70 : 1.0
        let inkLight = NSColor(srgbRed: 240 / 255.0, green: 240 / 255.0, blue: 242 / 255.0, alpha: 1.0)
        if albumPalette.isMonochrome {
            return (
                NSColor(srgbRed: 14 / 255.0, green: 15 / 255.0, blue: 17 / 255.0, alpha: 1.0),
                NSColor(srgbRed: 26 / 255.0, green: 28 / 255.0, blue: 32 / 255.0, alpha: 1.0),
                NSColor(srgbRed: 44 / 255.0, green: 48 / 255.0, blue: 55 / 255.0, alpha: 1.0),
                inkLight,
                inkLight
            )
        }
        let (h, s, _) = ColorExtractor.rgbToHsl(color: albumPalette.accent)
        let deep = ColorExtractor.hslToRgb(h: h, s: max(0.12, min(0.35, s * 0.40)), l: max(0.08, min(0.11, 0.095 * (isPosterDimMode ? 0.88 : 1.0))))
        let mid = ColorExtractor.hslToRgb(h: h, s: max(0.18, min(0.48, s * 0.55)), l: max(0.14, min(0.21, 0.185 * dimCap)))
        let accent = ColorExtractor.hslToRgb(h: h, s: max(0.22, min(0.60, s * 0.70)), l: max(0.18, min(0.34, (isPosterDimMode ? 0.25 : 0.31) * dimCap)))
        let hero = ColorExtractor.hslToRgb(h: h, s: max(s, 0.80), l: 0.65)
        return (deep, mid, accent, inkLight, hero)
    }

    private func getPosterTheme(_ deep: NSColor, _ mid: NSColor, _ accent: NSColor, _ inkLight: NSColor, _ heroCol: NSColor, counter: Int) -> (NSColor, NSColor, NSColor, NSColor, NSColor) {
        switch (counter / 3) % 3 {
        case 1: return (mid, inkLight, heroCol, accent, inkLight)
        case 2: return (accent, inkLight, .white, deep, inkLight)
        default: return (deep, inkLight, heroCol, accent, inkLight)
        }
    }

    private func layoutHorizontalRows(
        words: [(text: String, start: TimeInterval, end: TimeInterval)],
        rowsCount: Int,
        fontForWord: (Int, (text: String, start: TimeInterval, end: TimeInterval)) -> (font: NSFont, color: NSColor, boxColor: NSColor?)
    ) -> KineticPhraseVisual {
        let container = CALayer()
        let visual = KineticPhraseVisual(container: container)

        let perRow = max(1, Int(ceil(Double(words.count) / Double(max(1, rowsCount)))))
        var rowData: [(items: [(layer: CALayer, size: CGSize, wi: KineticWordItem)], w: CGFloat, h: CGFloat)] = []
        var maxW: CGFloat = 0

        for r in 0..<rowsCount {
            let s = r * perRow
            let e = min(words.count, s + perRow)
            if s >= e { continue }
            var rowItems: [(CALayer, CGSize, KineticWordItem)] = []
            var rw: CGFloat = 0, rh: CGFloat = 0
            for i in s..<e {
                let w = words[i]
                let spec = fontForWord(i, w)
                let (wl, wsz) = makeWordLayer(text: w.text.uppercased() + " ", font: spec.font, color: spec.color, margin: NSEdgeInsets(top: 3, left: 4, bottom: 3, right: 4), backgroundColor: spec.boxColor)
                let wi = KineticWordItem(text: w.text, startTime: w.start, endTime: w.end, layer: wl, basePosition: .zero)
                rw += wsz.width + 8
                rh = max(rh, wsz.height)
                rowItems.append((wl, wsz, wi))
            }
            maxW = max(maxW, rw)
            rowData.append((rowItems, rw, rh))
        }

        let totalW = max(240.0, maxW)
        var curY: CGFloat = 0
        for row in rowData {
            var curX = max(0, (totalW - row.w) * 0.5)
            for item in row.items {
                let y = curY + (row.h - item.size.height) * 0.5
                let center = CGPoint(x: curX + item.size.width * 0.5, y: y + item.size.height * 0.5)
                item.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                item.layer.position = center
                item.wi.basePosition = center
                item.wi.centerOffset = center
                container.addSublayer(item.layer)
                visual.words.append(item.wi)
                curX += item.size.width + 8
            }
            curY += row.h + 10
        }

        let sz = CGSize(width: totalW, height: max(60, curY))
        container.bounds = CGRect(origin: .zero, size: sz)
        visual.visualSize = sz
        return visual
    }

    private func buildPosterPortal(words: [(text: String, start: TimeInterval, end: TimeInterval)], primary: NSColor, hero: NSColor, backdrop: NSColor, nextBackdrop: NSColor, info: PosterTransitionInfo) -> KineticPhraseVisual {
        var heroIdx = 0
        var maxLen = 0
        for (i, w) in words.enumerated() where w.text.count > maxLen {
            maxLen = w.text.count; heroIdx = i
        }
        let heroWord = words[heroIdx]
        var upperHero = cleanWord(heroWord.text).uppercased()
        if upperHero.isEmpty { upperHero = heroWord.text.uppercased().trimmingCharacters(in: .whitespaces) }

        let openLetters: [Character] = ["O", "A", "D", "P", "R", "H", "M", "N", "B", "Q"]
        if let idx = upperHero.enumerated().first(where: { openLetters.contains($0.element) })?.offset {
            info.portalHeroRelX = (Double(idx) + 0.5) / max(1.0, Double(upperHero.count))
        } else {
            info.portalHeroRelX = 0.5
        }

        let container = CALayer()
        let visual = KineticPhraseVisual(container: container)
        visual.hasPortalLetter = true

        var setupItems: [(CALayer, CGSize, KineticWordItem)] = []
        var setupW: CGFloat = 0, setupH: CGFloat = 0
        let setupFont = heavyPosterFont(size: 32)
        for (i, w) in words.enumerated() where i != heroIdx {
            let (wl, wsz) = makeWordLayer(text: w.text.uppercased() + " ", font: setupFont, color: primary, margin: NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2))
            let wi = KineticWordItem(text: w.text, startTime: w.start, endTime: w.end, layer: wl, basePosition: .zero)
            setupW += wsz.width
            setupH = max(setupH, wsz.height)
            setupItems.append((wl, wsz, wi))
        }

        let heroSize = max(58.0, min(115.0, 110.0 - Double(upperHero.count) * 3.5))
        let heroFont = heavyPosterFont(size: CGFloat(heroSize))
        let bSrgb = backdrop.usingColorSpace(.sRGB) ?? backdrop
        let nSrgb = nextBackdrop.usingColorSpace(.sRGB) ?? nextBackdrop
        let bLum = 0.2126 * bSrgb.redComponent + 0.7152 * bSrgb.greenComponent + 0.0722 * bSrgb.blueComponent
        let nLum = 0.2126 * nSrgb.redComponent + 0.7152 * nSrgb.greenComponent + 0.0722 * nSrgb.blueComponent
        let portalColor: NSColor = abs(nLum - bLum) < 0.18 ? hero : nextBackdrop
        let (hl, hsz) = makeWordLayer(text: upperHero, font: heroFont, color: portalColor, margin: NSEdgeInsets(top: 2, left: 4, bottom: 2, right: 4))
        let hwi = KineticWordItem(text: heroWord.text, startTime: heroWord.start, endTime: heroWord.end, layer: hl, basePosition: .zero)

        let totalW = max(setupW, hsz.width) + 20
        var curY: CGFloat = 0
        if !setupItems.isEmpty {
            var cx = (totalW - setupW) * 0.5
            for item in setupItems {
                let c = CGPoint(x: cx + item.1.width * 0.5, y: curY + item.1.height * 0.5)
                item.0.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                item.0.position = c
                item.2.basePosition = c; item.2.centerOffset = c
                container.addSublayer(item.0)
                visual.words.append(item.2)
                cx += item.1.width
            }
            curY += setupH + 10
        }

        let hc = CGPoint(x: (totalW - hsz.width) * 0.5 + hsz.width * 0.5, y: curY + hsz.height * 0.5)
        hl.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        hl.position = hc
        hwi.basePosition = hc; hwi.centerOffset = hc
        container.addSublayer(hl)
        visual.words.append(hwi)

        let sz = CGSize(width: totalW, height: curY + hsz.height)
        container.bounds = CGRect(origin: .zero, size: sz)
        visual.visualSize = sz
        return visual
    }

    private func buildPosterBeatSlam(words: [(text: String, start: TimeInterval, end: TimeInterval)], primary: NSColor, hero: NSColor) -> KineticPhraseVisual {
        let heroes = identifyHeroWords(words)
        let baseSz: CGFloat = words.count <= 2 ? 72 : 54
        return layoutHorizontalRows(words: words, rowsCount: words.count <= 2 ? 1 : 2) { idx, _ in
            (heavyPosterFont(size: baseSz), heroes.contains(idx) ? hero : primary, nil)
        }
    }

    private func buildPosterInvertedRibbonBar(words: [(text: String, start: TimeInterval, end: TimeInterval)], primary: NSColor, ribbonBg: NSColor, ribbonFg: NSColor) -> KineticPhraseVisual {
        let heroes = identifyHeroWords(words)
        return layoutHorizontalRows(words: words, rowsCount: words.count > 5 ? 2 : 1) { idx, _ in
            let isH = heroes.contains(idx)
            return (heavyPosterFont(size: isH ? 62 : 52), isH ? ribbonFg : primary, isH ? ribbonBg : nil)
        }
    }

    private func buildPosterHorizonSplit(words: [(text: String, start: TimeInterval, end: TimeInterval)], primary: NSColor, ribbonBg: NSColor, ribbonFg: NSColor) -> KineticPhraseVisual {
        let mid = max(1, (words.count + 1) / 2)
        return layoutHorizontalRows(words: words, rowsCount: 2) { idx, _ in
            let isBottom = idx >= mid
            return (heavyPosterFont(size: 56), isBottom ? ribbonFg : primary, isBottom ? ribbonBg : nil)
        }
    }

    private func buildPosterSpatial(words: [(text: String, start: TimeInterval, end: TimeInterval)], primary: NSColor, hero: NSColor, matchedIdx: Int, isHigh: Bool) -> KineticPhraseVisual {
        let setupFont = heavyPosterFont(size: 40)
        let heroFont = heavyPosterFont(size: 76)
        let ordered: [(text: String, start: TimeInterval, end: TimeInterval, isMatched: Bool)] = isHigh
            ? [(words[matchedIdx].text, words[matchedIdx].start, words[matchedIdx].end, true)]
              + words.enumerated().filter { $0.offset != matchedIdx }.map { ($0.element.text, $0.element.start, $0.element.end, false) }
            : words.enumerated().filter { $0.offset != matchedIdx }.map { ($0.element.text, $0.element.start, $0.element.end, false) }
              + [(words[matchedIdx].text, words[matchedIdx].start, words[matchedIdx].end, true)]

        let rawOrdered = ordered.map { ($0.text, $0.start, $0.end) }
        return layoutHorizontalRows(words: rawOrdered, rowsCount: 2) { idx, _ in
            let m = ordered[idx].isMatched
            return (m ? heroFont : setupFont, m ? hero : primary, nil)
        }
    }

    private func buildPosterPunctuationOrGrid(line: LyricLine, words: [(text: String, start: TimeInterval, end: TimeInterval)], primary: NSColor, hero: NSColor, punct: String) -> KineticPhraseVisual {
        let base = layoutHorizontalRows(words: words, rowsCount: words.count <= 3 ? 1 : 2) { _, _ in
            (heavyPosterFont(size: 52), primary, nil)
        }
        let pFont = condensedFont(size: 140)
        let (pLayer, pSz) = makeWordLayer(text: punct, font: pFont, color: hero, margin: NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 2))
        pLayer.anchorPoint = .zero
        pLayer.position = CGPoint(x: base.visualSize.width + 6, y: (base.visualSize.height - pSz.height) * 0.5)
        pLayer.opacity = 1.0
        base.container.addSublayer(pLayer)
        let newSz = CGSize(width: base.visualSize.width + pSz.width + 12, height: max(base.visualSize.height, pSz.height))
        base.container.bounds = CGRect(origin: .zero, size: newSz)
        base.visualSize = newSz
        return base
    }

    private func buildPosterInterlocking(line: LyricLine, words: [(text: String, start: TimeInterval, end: TimeInterval)], primary: NSColor, hero: NSColor) -> KineticPhraseVisual {
        let heroes = identifyHeroWords(words)
        return layoutHorizontalRows(words: words, rowsCount: words.count > 4 ? 2 : 1) { idx, _ in
            let isH = heroes.contains(idx)
            return (heavyPosterFont(size: isH ? 82 : 34), isH ? hero : primary, nil)
        }
    }

    private func buildPosterVerticalAnchor(words: [(text: String, start: TimeInterval, end: TimeInterval)], primary: NSColor, hero: NSColor) -> KineticPhraseVisual {
        let v = layoutHorizontalRows(words: words, rowsCount: 2) { idx, _ in
            let isLast = idx == words.count - 1
            return (heavyPosterFont(size: 50), isLast ? hero : primary, nil)
        }
        return v
    }

    private func buildPosterRotatingRibbon(words: [(text: String, start: TimeInterval, end: TimeInterval)], primary: NSColor, ribbonBg: NSColor, ribbonFg: NSColor) -> KineticPhraseVisual {
        let leadCount = max(1, min(3, words.count / 2))
        let visual = layoutHorizontalRows(words: words, rowsCount: 1) { idx, _ in
            let isLead = idx < leadCount
            return (heavyPosterFont(size: 54), isLead ? ribbonFg : primary, isLead ? ribbonBg : nil)
        }
        return visual
    }

    private func buildPosterDiagonalWedgeWipe(words: [(text: String, start: TimeInterval, end: TimeInterval)], primary: NSColor, wedgeColor: NSColor) -> KineticPhraseVisual {
        let visual = layoutHorizontalRows(words: words, rowsCount: 1) { _, _ in
            (heavyPosterFont(size: 52), primary, nil)
        }
        visual.container.masksToBounds = true
        let wedge = CAShapeLayer()
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: 200, y: 0))
        path.addLine(to: CGPoint(x: 100, y: 240))
        path.addLine(to: CGPoint(x: -100, y: 240))
        path.closeSubpath()
        wedge.path = path
        wedge.fillColor = wedgeColor.cgColor
        wedge.opacity = 0.95
        wedge.frame = CGRect(x: -300, y: -40, width: 200, height: 240)
        visual.container.addSublayer(wedge)

        visual.templateCustomUpdate = { pos, _, _ in
            let elapsedMs = (pos - visual.lineStartTime) * 1000.0
            if elapsedMs >= 0 && elapsedMs < 220 {
                let t = max(0.0, min(1.0, elapsedMs / 200.0))
                let eased = t * (2.0 - t)
                let totalW = Double(visual.visualSize.width > 0 ? visual.visualSize.width + 400 : 1200)
                wedge.isHidden = false
                wedge.position = CGPoint(x: -200.0 + totalW * eased, y: 80.0)
                wedge.opacity = Float(0.95 * (1.0 - t * 0.5))
            } else {
                wedge.isHidden = true
            }
        }
        return visual
    }
}
