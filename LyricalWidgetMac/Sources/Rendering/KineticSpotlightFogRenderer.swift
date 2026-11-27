import AppKit
import CoreGraphics
import CoreImage
import QuartzCore

/// Renders the SpotlightFog fullscreen kinetic typography preset:
/// continuous vertical conveyor belt lyrics with velocity stretch and smear over a dual-mode
/// (swirling album fluid or razor-sharp 1200x1200 artwork) frosted fog backdrop.
final class KineticSpotlightFogRenderer {
    private static let poolSize = 5
    private static let sharedCiContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let sharedFogMaskImage: CGImage? = createRadialFogMaskImage()
    private static let sharedVignetteImage: CGImage? = createCenterVignetteImage()

    private struct TimedWord {
        let text: String
        let start: TimeInterval
        let end: TimeInterval
        let lineIndex: Int
    }

    private final class SlotVisual {
        let container = CALayer()
        let textLayer = CATextLayer()
        var currentText = ""
        var currentColor = NSColor.clear
        var currentFontSize: Double = 0

        init() {
            container.isGeometryFlipped = true
            container.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            container.opacity = 0.0

            textLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
            textLayer.alignmentMode = .center
            textLayer.isWrapped = false
            textLayer.shadowColor = NSColor.black.withAlphaComponent(0.85).cgColor
            textLayer.shadowRadius = 18.0
            textLayer.shadowOffset = CGSize(width: 0, height: -2)
            textLayer.shadowOpacity = 0.85
            container.addSublayer(textLayer)
        }
    }

    private let conveyorSpring = SpringDamper(frequencyHz: 3.0, dampingRatio: 0.76)
    private let opacitySpring = SpringDamper(frequencyHz: 2.2, dampingRatio: 0.85)

    let rootView = FlippedView()
    private let artworkGroup = FlippedView()
    private let blurredArtLayer = CALayer()
    private let sharpArtLayer = CALayer()
    private let fogMaskLayer = CALayer()
    private let scrimView = FlippedView()
    private let lyricsHost = FlippedView()

    private var slots: [SlotVisual] = []
    private var allWords: [TimedWord] = []

    private var cachedSharpArt: NSImage?
    private var cachedBlurredArt: NSImage?

    private var boostedAccentColor = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)
    private var mutedAccentColor = NSColor(srgbRed: 0x9F / 255.0, green: 0x9F / 255.0, blue: 0xA2 / 255.0, alpha: 170.0 / 255.0)

    private var backdropMode = "HdArtwork"
    private var artworkGroupOpacity = 1.0

    private var scrollPos = 0.0
    private var scrollVel = 0.0
    private var masterOpacityPos = 0.0
    private var masterOpacityVel = 0.0
    private var lastPositionMs = 0.0
    private var lastActiveIndex = -1

    private var viewportWidth = 1920.0
    private var viewportHeight = 1080.0

    init(hostView: FlippedView) {
        hostView.wantsLayer = true
        rootView.wantsLayer = true
        rootView.isHidden = true
        rootView.frame = hostView.bounds
        rootView.autoresizingMask = [.width, .height]
        hostView.addSubview(rootView)

        artworkGroup.wantsLayer = true
        artworkGroup.layer?.masksToBounds = true
        artworkGroup.frame = rootView.bounds
        artworkGroup.autoresizingMask = [.width, .height]
        rootView.addSubview(artworkGroup)

        sharpArtLayer.contentsGravity = .resizeAspectFill
        sharpArtLayer.masksToBounds = true
        sharpArtLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        artworkGroup.layer?.addSublayer(sharpArtLayer)

        blurredArtLayer.contentsGravity = .resizeAspectFill
        blurredArtLayer.masksToBounds = true
        blurredArtLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        fogMaskLayer.contents = Self.sharedFogMaskImage
        fogMaskLayer.contentsGravity = .resize
        blurredArtLayer.mask = fogMaskLayer
        artworkGroup.layer?.addSublayer(blurredArtLayer)

        scrimView.wantsLayer = true
        scrimView.layer?.backgroundColor = NSColor.clear.cgColor
        scrimView.layer?.contents = Self.sharedVignetteImage
        scrimView.layer?.contentsGravity = .resize
        scrimView.frame = artworkGroup.bounds
        scrimView.autoresizingMask = [.width, .height]
        artworkGroup.addSubview(scrimView)

        lyricsHost.wantsLayer = true
        lyricsHost.frame = rootView.bounds
        lyricsHost.autoresizingMask = [.width, .height]
        rootView.addSubview(lyricsHost)

        for _ in 0..<Self.poolSize {
            let slot = SlotVisual()
            slots.append(slot)
            lyricsHost.layer?.addSublayer(slot.container)
        }
    }

    func setVisible(_ visible: Bool) {
        rootView.isHidden = !visible
    }

    func setBackdropMode(_ mode: String) {
        backdropMode = mode
    }

    func onResize(width: Double, height: Double) {
        guard width > 0 && height > 0 else { return }
        viewportWidth = width
        viewportHeight = height

        let containerW = width * 0.85
        let containerH = height * 0.30

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for slot in slots {
            slot.container.bounds = CGRect(x: 0, y: 0, width: containerW, height: containerH)
            slot.container.position = CGPoint(x: width * 0.5, y: height * 0.5)
        }
        CATransaction.commit()
        blurredArtLayer.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        blurredArtLayer.position = CGPoint(x: width * 0.5, y: height * 0.5)
        sharpArtLayer.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        sharpArtLayer.position = CGPoint(x: width * 0.5, y: height * 0.5)
        fogMaskLayer.frame = sharpArtLayer.bounds
    }

    func updateLyrics(_ lyrics: LrcDocument?) {
        allWords.removeAll()
        lastActiveIndex = -1
        scrollPos = 0.0
        scrollVel = 0.0

        guard let lyrics = lyrics, !lyrics.lines.isEmpty else { return }

        for (lineIdx, line) in lyrics.lines.enumerated() {
            let lineDur = line.duration > 0 ? line.duration : 4.0

            if line.hasWordSync, let words = line.words, !words.isEmpty {
                for w in words {
                    let trimmed = w.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty { continue }
                    let wDur = w.duration > 0 ? w.duration : 0.30
                    allWords.append(TimedWord(
                        text: trimmed,
                        start: w.timestamp,
                        end: w.timestamp + wDur,
                        lineIndex: lineIdx
                    ))
                }
            } else if !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let splits = line.text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
                guard !splits.isEmpty else { continue }
                let totalChars = splits.reduce(0) { $0 + max(1, $1.count) }
                let totalSec = max(0.4, lineDur)
                var curSec = line.timestamp

                for split in splits {
                    let wDur = (Double(max(1, split.count)) / Double(totalChars)) * totalSec
                    allWords.append(TimedWord(
                        text: split,
                        start: curSec,
                        end: curSec + wDur,
                        lineIndex: lineIdx
                    ))
                    curSec += wDur
                }
            }
        }
    }

    func updateAlbumArt(_ sharpArt: NSImage?, palette: VibePalette) {
        if let sharpArt = sharpArt {
            cachedSharpArt = sharpArt
            cachedBlurredArt = createPreblurredImage(sharpArt) ?? sharpArt
            sharpArtLayer.contents = cachedSharpArt?.cgImage(forProposedRect: nil, context: nil, hints: nil) ?? cachedSharpArt
            blurredArtLayer.contents = cachedBlurredArt?.cgImage(forProposedRect: nil, context: nil, hints: nil) ?? cachedBlurredArt
        }
        updatePalette(palette)
    }

    func updateHdAlbumArt(_ hdArt: NSImage) {
        cachedSharpArt = hdArt
        cachedBlurredArt = createPreblurredImage(hdArt) ?? hdArt
        sharpArtLayer.contents = cachedSharpArt?.cgImage(forProposedRect: nil, context: nil, hints: nil) ?? cachedSharpArt
        blurredArtLayer.contents = cachedBlurredArt?.cgImage(forProposedRect: nil, context: nil, hints: nil) ?? cachedBlurredArt
    }

    func updatePalette(_ palette: VibePalette) {
        var candidate = palette.accent
        let srgb = candidate.usingColorSpace(.sRGB) ?? candidate
        if srgb.alphaComponent <= 0 || (srgb.redComponent == 0 && srgb.greenComponent == 0 && srgb.blueComponent == 0) {
            candidate = palette.highlight.alphaComponent > 0 ? palette.highlight : palette.primary
        }

        boostedAccentColor = boostLuminanceFloor(candidate, minLuminance: 0.68)
        let b = boostedAccentColor.usingColorSpace(.sRGB) ?? boostedAccentColor
        mutedAccentColor = NSColor(
            srgbRed: b.redComponent * 0.75,
            green: b.greenComponent * 0.75,
            blue: b.blueComponent * 0.75,
            alpha: 170.0 / 255.0
        )
    }

    func activate(width: Double, height: Double) {
        if width > 0 && height > 0 {
            viewportWidth = width
            viewportHeight = height
        }
        onResize(width: viewportWidth, height: viewportHeight)
        reset()
    }

    func deactivate() {
        reset()
    }

    func reset() {
        lastActiveIndex = -1
        lastPositionMs = 0.0
        scrollPos = 0.0
        scrollVel = 0.0
        masterOpacityPos = 0.0
        masterOpacityVel = 0.0

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for slot in slots {
            slot.container.opacity = 0.0
            slot.textLayer.string = nil
            slot.currentText = ""
        }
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

        let aw = artworkGroup.bounds.width
        let ah = artworkGroup.bounds.height
        let breathe = 1.02 + (0.02 * sin(currentTimeSec * 0.35))
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for layer in [sharpArtLayer, blurredArtLayer] {
            layer.bounds = CGRect(x: 0, y: 0, width: aw, height: ah)
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer.position = CGPoint(x: aw * 0.5, y: ah * 0.5)
            layer.transform = CATransform3DMakeScale(CGFloat(breathe), CGFloat(breathe), 1.0)
        }

        let fogTime = currentTimeSec * 0.22
        let cx = 0.50 + (0.08 * sin(fogTime))
        let cy = 0.50 + (0.06 * cos(fogTime * 0.82))
        let rx = 0.48 + (0.05 * sin(fogTime * 0.50)) + (bassEnergy * 0.03)
        let ry = 0.46 + (0.05 * cos(fogTime * 0.60)) + (bassEnergy * 0.03)

        let mw = Double(aw) * (rx / 0.48)
        let mh = Double(ah) * (ry / 0.46)
        fogMaskLayer.frame = CGRect(
            x: (Double(aw) * cx) - (mw * 0.5),
            y: (Double(ah) * cy) - (mh * 0.5),
            width: max(1.0, mw),
            height: max(1.0, mh)
        )

        let showArtwork = backdropMode.caseInsensitiveCompare("HdArtwork") == .orderedSame && cachedSharpArt != nil
        let targetArtOpacity = showArtwork ? 1.0 : 0.0
        let artLerp = min(1.0, max(0.0, dt / 0.35))
        artworkGroupOpacity += (targetArtOpacity - artworkGroupOpacity) * artLerp
        artworkGroup.alphaValue = CGFloat(artworkGroupOpacity)

        let curPosMs = effectivePos * 1000.0
        let isSeek = lastPositionMs > 0 && abs(curPosMs - lastPositionMs) > 300.0
        lastPositionMs = curPosMs

        let activeWordIdx = findActiveWordIndex(effectivePos: effectivePos)

        if isSeek && activeWordIdx >= 0 {
            scrollPos = Double(activeWordIdx)
            scrollVel = 0.0
            lastActiveIndex = activeWordIdx
        } else if activeWordIdx >= 0 {
            lastActiveIndex = activeWordIdx
            conveyorSpring.step(position: &scrollPos, velocity: &scrollVel, target: Double(activeWordIdx), dt: dt)
        } else if lastActiveIndex >= 0 {
            conveyorSpring.step(position: &scrollPos, velocity: &scrollVel, target: Double(lastActiveIndex), dt: dt)
        }

        let hasActiveContent = isPlaying && !isInstrumental && activeWordIdx >= 0 && !allWords.isEmpty
        let targetMasterOpacity = hasActiveContent ? 1.0 : 0.0
        opacitySpring.step(position: &masterOpacityPos, velocity: &masterOpacityVel, target: targetMasterOpacity, dt: dt)

        if masterOpacityPos < 0.005 && targetMasterOpacity == 0.0 {
            for slot in slots { slot.container.opacity = 0.0 }
            CATransaction.commit()
            return
        }

        let scrollSpeed = abs(scrollVel)
        let stretchY = 1.0 + min(0.12, max(0.0, scrollSpeed * 0.035))

        let centerIdx = Int(scrollPos.rounded())
        let baseHeroFontSize = max(68.0, min(150.0, viewportHeight * 0.12))
        let maxAllowedWidth = viewportWidth * 0.78

        let activeHeroText = (centerIdx >= 0 && centerIdx < allWords.count) ? allWords[centerIdx].text : ""
        let measuredWidth = measureWordWidth(activeHeroText, fontSize: baseHeroFontSize)
        var heroFontSize = baseHeroFontSize
        if measuredWidth > maxAllowedWidth && measuredWidth > 1.0 {
            heroFontSize = max(38.0, baseHeroFontSize * (maxAllowedWidth / measuredWidth))
        }

        let heroFont = NSFont.systemFont(ofSize: heroFontSize, weight: .black)
        let stepY = viewportHeight * 0.17

        for i in 0..<Self.poolSize {
            let relative = i - 2
            let wordIdx = centerIdx + relative
            let slot = slots[i]

            if wordIdx >= 0 && wordIdx < allWords.count {
                let word = allWords[wordIdx]
                let delta = Double(wordIdx) - scrollPos
                let absDelta = abs(delta)

                let posY = delta * stepY
                let lineDir = (word.lineIndex % 2 == 0) ? 1.0 : -1.0
                let leanSign = delta >= 0.0 ? lineDir : -lineDir
                let posX = leanSign * (viewportWidth * 0.09) * min(1.0, absDelta)

                let scale: Double
                if absDelta <= 1.0 {
                    let c = cos(absDelta * .pi * 0.5)
                    scale = 0.42 + (0.58 * c * c)
                } else {
                    let t = min(1.0, max(0.0, absDelta - 1.0))
                    scale = max(0.20, 0.42 - (0.17 * t))
                }

                let opacity: Double
                if delta >= 0.0 {
                    if delta <= 1.0 {
                        opacity = 1.0 - (0.12 * delta)
                    } else {
                        opacity = 0.88 * min(1.0, max(0.0, (1.85 - delta) / 0.85))
                    }
                } else {
                    let neg = -delta
                    if neg <= 1.0 {
                        opacity = 1.0 - (0.48 * neg)
                    } else {
                        opacity = 0.52 * min(1.0, max(0.0, (1.85 - neg) / 0.85))
                    }
                }

                slot.container.opacity = Float(masterOpacityPos * opacity)

                let slotColor: NSColor
                if delta >= 0.0 {
                    slotColor = lerpColor(from: boostedAccentColor, to: .white, t: min(1.0, max(0.0, delta)))
                } else {
                    slotColor = lerpColor(from: boostedAccentColor, to: mutedAccentColor, t: min(1.0, max(0.0, -delta)))
                }

                let containerW = max(200.0, Double(slot.container.bounds.width))
                let containerH = max(80.0, Double(slot.container.bounds.height))
                let lineH = ceil(heroFontSize * 1.38)
                let textY = (containerH - lineH) * 0.5
                slot.textLayer.frame = CGRect(x: 0, y: textY, width: containerW, height: lineH)
                if slot.currentText != word.text || slot.currentColor != slotColor || abs(slot.currentFontSize - heroFontSize) > 0.5 {
                    slot.currentText = word.text
                    slot.currentColor = slotColor
                    slot.currentFontSize = heroFontSize
                    let para = NSMutableParagraphStyle()
                    para.alignment = .center
                    slot.textLayer.string = NSAttributedString(string: word.text, attributes: [
                        .font: heroFont,
                        .foregroundColor: slotColor,
                        .paragraphStyle: para
                    ])
                }

                slot.container.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                slot.container.position = CGPoint(x: (viewportWidth * 0.5) + posX, y: (viewportHeight * 0.5) + posY)
                slot.container.transform = CATransform3DMakeScale(CGFloat(scale), CGFloat(scale * stretchY), 1.0)
            } else {
                slot.container.opacity = 0.0
            }
        }

        CATransaction.commit()
    }

    // MARK: - Search & Color Helpers

    private func findActiveWordIndex(effectivePos: TimeInterval) -> Int {
        guard !allWords.isEmpty else { return -1 }
        if effectivePos < allWords[0].start { return -1 }

        if lastActiveIndex >= 0 && lastActiveIndex < allWords.count {
            let cur = allWords[lastActiveIndex]
            if cur.start <= effectivePos && effectivePos < cur.end {
                return lastActiveIndex
            }
            if lastActiveIndex + 1 < allWords.count {
                let next = allWords[lastActiveIndex + 1]
                if next.start <= effectivePos && effectivePos < next.end {
                    return lastActiveIndex + 1
                }
            }
        }

        var low = 0
        var high = allWords.count - 1
        var candidate = -1

        while low <= high {
            let mid = (low + high) / 2
            let w = allWords[mid]
            if w.start <= effectivePos && effectivePos < w.end {
                return mid
            }
            if w.start <= effectivePos {
                candidate = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        if candidate >= 0 && candidate < allWords.count {
            let gap = effectivePos - allWords[candidate].end
            if gap >= 0 && gap < 0.85 {
                return candidate
            }
        }
        return -1
    }

    private func measureWordWidth(_ text: String, fontSize: Double) -> Double {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return 0.0 }
        let font = NSFont.systemFont(ofSize: fontSize, weight: .black)
        let attr = NSAttributedString(string: text, attributes: [.font: font])
        return ceil(attr.size().width)
    }

    private func lerpColor(from: NSColor, to: NSColor, t rawT: Double) -> NSColor {
        let t = max(0.0, min(1.0, rawT))
        let f = from.usingColorSpace(.sRGB) ?? from
        let b = to.usingColorSpace(.sRGB) ?? to
        return NSColor(
            srgbRed: f.redComponent + ((b.redComponent - f.redComponent) * t),
            green: f.greenComponent + ((b.greenComponent - f.greenComponent) * t),
            blue: f.blueComponent + ((b.blueComponent - f.blueComponent) * t),
            alpha: f.alphaComponent + ((b.alphaComponent - f.alphaComponent) * t)
        )
    }

    private func boostLuminanceFloor(_ color: NSColor, minLuminance: Double) -> NSColor {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let rf = Double(srgb.redComponent)
        let gf = Double(srgb.greenComponent)
        let bf = Double(srgb.blueComponent)
        let lum = (0.2126 * rf) + (0.7152 * gf) + (0.0722 * bf)
        if lum >= minLuminance { return srgb }

        let maxV = max(rf, max(gf, bf))
        let minV = min(rf, min(gf, bf))
        let delta = maxV - minV

        var h = 0.0
        if delta > 0.0001 {
            if abs(maxV - rf) < 0.0001 { h = 60.0 * (((gf - bf) / delta).truncatingRemainder(dividingBy: 6.0)) }
            else if abs(maxV - gf) < 0.0001 { h = 60.0 * (((bf - rf) / delta) + 2.0) }
            else { h = 60.0 * (((rf - gf) / delta) + 4.0) }
            if h < 0.0 { h += 360.0 }
        }

        let satRaw = maxV > 0.0001 ? delta / maxV : 0.0
        let sat = max(0.45, min(0.85, satRaw))
        let boosted = NSColor(calibratedHue: h / 360.0, saturation: sat, brightness: 0.96, alpha: 1.0).usingColorSpace(.sRGB) ?? srgb
        var rOut = Double(boosted.redComponent)
        var gOut = Double(boosted.greenComponent)
        var bOut = Double(boosted.blueComponent)

        let newLum = (0.2126 * rOut) + (0.7152 * gOut) + (0.0722 * bOut)
        if newLum < minLuminance {
            let blend = (minLuminance - newLum) / max(0.01, 1.0 - newLum)
            rOut += (1.0 - rOut) * blend
            gOut += (1.0 - gOut) * blend
            bOut += (1.0 - bOut) * blend
        }

        return NSColor(srgbRed: min(1.0, max(0.0, rOut)), green: min(1.0, max(0.0, gOut)), blue: min(1.0, max(0.0, bOut)), alpha: 1.0)
    }

    private func createPreblurredImage(_ image: NSImage, targetSize: Int = 256) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = CGFloat(targetSize)
        let ciInput = CIImage(cgImage: cg)
        let sx = w / max(1.0, ciInput.extent.width)
        let sy = w / max(1.0, ciInput.extent.height)
        let scaled = ciInput.transformed(by: CGAffineTransform(scaleX: sx, y: sy)).clampedToExtent()
        guard let blur = CIFilter(name: "CIGaussianBlur", parameters: [
            kCIInputImageKey: scaled,
            kCIInputRadiusKey: 22.0
        ])?.outputImage?.cropped(to: CGRect(x: 0, y: 0, width: w, height: w)),
              let outCg = Self.sharedCiContext.createCGImage(blur, from: CGRect(x: 0, y: 0, width: w, height: w)) else {
            return nil
        }
        return NSImage(cgImage: outCg, size: NSSize(width: w, height: w))
    }

    private static func createRadialFogMaskImage() -> CGImage? {
        let size = 256
        guard let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let colors = [
            NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1.0).cgColor,
            NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.80).cgColor,
            NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.33).cgColor,
            NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.0).cgColor
        ] as CFArray
        let locations: [CGFloat] = [0.0, 0.30, 0.65, 1.0]
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) else {
            return nil
        }
        let center = CGPoint(x: Double(size) * 0.5, y: Double(size) * 0.5)
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: Double(size) * 0.5, options: [.drawsAfterEndLocation])
        return ctx.makeImage()
    }

    private static func createCenterVignetteImage() -> CGImage? {
        let size = 512
        let bitsPerComponent = 8
        let bytesPerRow = size * 4
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: bitsPerComponent,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let colors = [
            NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.48).cgColor,
            NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.41).cgColor,
            NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.16).cgColor,
            NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.0).cgColor
        ] as CFArray
        let locations: [CGFloat] = [0.0, 0.30, 0.65, 1.0]
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) else {
            return nil
        }
        let center = CGPoint(x: Double(size) * 0.5, y: Double(size) * 0.5)
        ctx.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: Double(size) * 0.5,
            options: [.drawsAfterEndLocation]
        )
        return ctx.makeImage()
    }
}
