import AppKit
import CoreGraphics
import CoreText
import QuartzCore

/// "Moonlight Bloom" lyric style: chunky glowing white words that appear one by one on a black stage.
/// Each word's inner glow and soft bloom are baked into a cached bitmap so frames only move, scale, and fade layers.
final class MoonlightBloomRenderer {
    static let defaultWordLeadMs = 60.0
    /// MacMediaService polls at 550ms and resyncs on drift > 140ms; backward shifts within 150ms while playing
    /// are poll jitter rather than intentional seeks, whereas > 150ms (or > 20ms while paused) is a real seek.
    static let jitterToleranceMs = 150.0
    /// Forward jumps beyond one poll interval + RTT margin (550ms + 50ms = 600ms) snap via catchUp.
    static let forwardSeekThresholdMs = 600.0
    static let isDebugSyncEnabled: Bool = CommandLine.arguments.contains("--debug-sync")

    private static let wordEnterSec = 0.34
    private static let exitSec = 0.24
    private static let reflowStiffness = 210.0
    private static let reflowLeadMs = 240.0
    private static let sparkleCount = 4
    private static let liquidSec = 1.1
    private static let slideInSec = 0.50
    private static let climaxSec = 0.34
    private static let climaxLeadMs = 520.0
    private static let climaxShare = 0.30
    private static let maxDroplets = 16
    private static let highTempoBpm = 120.0
    private static let lensBlockScale = 0.86
    private static let lensMaxZoom = 1.30

    private static let dropletGlossImage: CGImage? = createDropletGlossImage()
    private static let sparkleStarImage: CGImage? = createSparkleStarImage()

    private let stage: FlippedView
    private let blockHost = FlippedView()
    private let motionLayer = CALayer()
    private let phraseLayer = CALayer()
    private let sparkleLayer = CALayer()
    private let showInterludeNote: Bool
    private var debugOverlayLabel: NSTextField?

    private var exiting: [Phrase] = []
    private var sparkles: [Sparkle] = []
    private let vibration = BeatVibration()
    private var climaxLines: Set<Int> = []
    private var swayTime = 0.0
    private var slideDirection = 1

    private var lyrics: LrcDocument = .empty()
    private var current: Phrase?
    private var currentIndex: Int = Int.min
    private var cachedLookupIndex: Int = -1
    private var lastPosMs: Double = .nan
    private var explicitSeekPending = false
    private var stageW = 0.0
    private var stageH = 0.0
    private var builtMaxFontSize: Double = .infinity
    private var holdX = 0.0
    private var holdY = 0.0
    private var fit = 1.0
    private var currentBackingScale: Double = Double(NSScreen.main?.backingScaleFactor ?? 2.0)
    private(set) var visualRevision: UInt64 = 1

    var wordLeadMs: Double = MoonlightBloomRenderer.defaultWordLeadMs
    var syncDebugOffsetMs: Int = 0
    var syncDebugDriftMs: Double = 0.0
    var maxFontSize: Double = .infinity
    var holdLayout = false
    var liteEffects = false
    private var tint: MoonlightTint?
    var currentTint: MoonlightTint? { tint }

    var debugActiveLineIndex: Int { currentIndex }
    var debugActiveWordText: String { current?.activeWordText ?? "" }
    var debugIsWordSyncedActive: Bool {
        guard currentIndex >= 0, currentIndex < lyrics.lines.count else { return false }
        return !(lyrics.lines[currentIndex].words?.isEmpty ?? true)
    }
    var debugRevealedWordCount: Int { current?.revealedCount ?? 0 }
    var debugLastPosMs: Double { lastPosMs }
    var debugPhraseGeneration: Int = 0
    /// Root CALayer hosting `motionLayer`, `phraseLayer`, and `sparkleLayer` for offscreen/lens capture.
    var contentLayer: CALayer? { blockHost.layer }

    var lensMode = false {
        didSet {
            if lensMode != oldValue {
                reset()
            }
        }
    }
    /// Live GPU layer-filter mode (Fullscreen) benefits from 1/(1-strength) glyph supersampling,
    /// whereas pixel-surface Fisheye renders into a `backingScale` CGContext directly.
    var useSupersampledGlyphs: Bool = true

    init(stage: FlippedView, showInterludeNote: Bool) {
        self.stage = stage
        self.showInterludeNote = showInterludeNote

        stage.wantsLayer = true
        blockHost.wantsLayer = true
        blockHost.frame = stage.bounds
        blockHost.autoresizingMask = [.width, .height]
        stage.addSubview(blockHost)

        blockHost.layer?.addSublayer(motionLayer)
        motionLayer.allowsGroupOpacity = false
        phraseLayer.allowsGroupOpacity = false
        motionLayer.addSublayer(phraseLayer)
        motionLayer.addSublayer(sparkleLayer)
        applyRetinaScaleToBaseLayers()

        for _ in 0..<Self.sparkleCount {
            let s = Sparkle(image: Self.sparkleStarImage)
            sparkles.append(s)
            sparkleLayer.addSublayer(s.layer)
        }

        if Self.isDebugSyncEnabled {
            let hud = NSTextField(labelWithString: "SYNC DEBUG")
            hud.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
            hud.textColor = NSColor(srgbRed: 0.72, green: 0.96, blue: 0.78, alpha: 0.95)
            hud.drawsBackground = true
            hud.backgroundColor = NSColor.black.withAlphaComponent(0.72)
            hud.isBezeled = false
            hud.isEditable = false
            hud.isSelectable = false
            hud.maximumNumberOfLines = 2
            hud.frame = CGRect(x: 10, y: 10, width: 420, height: 34)
            stage.addSubview(hud)
            debugOverlayLabel = hud
        }
    }

    func notifySeek() {
        explicitSeekPending = true
    }

    func syncBackingScale(_ scale: CGFloat) {
        let clamped = Double(max(1.0, scale))
        let changed = abs(clamped - currentBackingScale) > 0.01
        currentBackingScale = clamped
        applyRetinaScaleToBaseLayers()
        if changed {
            reset()
        }
    }

    private func applyRetinaScaleToBaseLayers() {
        let s = CGFloat(max(1.0, Double(stage.window?.backingScaleFactor ?? CGFloat(currentBackingScale))))
        currentBackingScale = Double(s)
        for l in [stage.layer, blockHost.layer, motionLayer, phraseLayer, sparkleLayer].compactMap({ $0 }) {
            FisheyeLens.applyRetinaLayerSettings(l, scale: s, recursive: false)
        }
        for sp in sparkles {
            FisheyeLens.applyRetinaLayerSettings(sp.layer, scale: s, recursive: false)
        }
    }

    /// Tints words, glows, and sparkles from album palette (nil restores silver-white look) without interrupting active phrase timing.
    func setTint(_ newTint: MoonlightTint?) {
        if newTint == tint { return }
        tint = newTint
        visualRevision &+= 1
        let sparkleColor = newTint?.outerGlowColor ?? .white
        let starCG = newTint == nil ? Self.sparkleStarImage : Self.createSparkleStarImage(color: sparkleColor)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        current?.applyTint(newTint)
        for phrase in exiting { phrase.applyTint(newTint) }
        for s in sparkles { s.setImage(starCG) }
        CATransaction.commit()
    }

    private static func linesMatchForInPlaceUpgrade(_ oldLines: [LyricLine], _ newLines: [LyricLine], at index: Int) -> Bool {
        guard index >= 0, index < oldLines.count, index < newLines.count else { return false }
        let a = oldLines[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = newLines[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.caseInsensitiveCompare(b) == .orderedSame { return true }
        return abs(oldLines[index].timestamp - newLines[index].timestamp) <= 1.2
    }

    func updateLyrics(_ newLyrics: LrcDocument, preserveActivePhrase: Bool = false) {
        let canSwapInPlace = preserveActivePhrase
            && current != nil
            && currentIndex >= 0
            && currentIndex < newLyrics.lines.count
            && Self.linesMatchForInPlaceUpgrade(lyrics.lines, newLyrics.lines, at: currentIndex)

        if canSwapInPlace, let curPhrase = current {
            lyrics = newLyrics
            chooseClimaxLines()
            cachedLookupIndex = currentIndex

            let posMs = lastPosMs.isNaN ? 0.0 : lastPosMs
            let newTokens = buildTokens(index: currentIndex)
            var climaxAtMs = Double.infinity
            if climaxLines.contains(currentIndex), let last = newTokens.last {
                climaxAtMs = max(lineEndMs(index: currentIndex) - Self.climaxLeadMs, last.startMs + 160.0)
            }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }

            if !newTokens.isEmpty,
               curPhrase.swapTokenTimingsInPlace(newTokens: newTokens, posMs: posMs, wordLeadMs: wordLeadMs, climaxAtMs: climaxAtMs) {
                return
            }

            // Fallback when late provider tokenized hyphenations/CJK differently: replace active phrase cleanly in-place without replay or slide-in
            curPhrase.root.removeFromSuperlayer()
            self.current = nil
            switchTo(index: currentIndex, posMs: posMs, catchUp: true, isInPlaceSwap: true)
            return
        }

        lyrics = newLyrics
        chooseClimaxLines()
        reset()
    }

    func reset() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        phraseLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        exiting.removeAll()
        current = nil
        currentIndex = Int.min
        cachedLookupIndex = -1
        lastPosMs = .nan
        explicitSeekPending = false
        for s in sparkles { s.hide() }
        visualRevision &+= 1
        CATransaction.commit()
    }

    func updateFrame(dt rawDt: Double, positionSec: TimeInterval, isPlaying: Bool, beatImpulse: Double = 0.0, snareImpulse: Double = 0.0) -> Bool {
        let w = Double(stage.bounds.width)
        let h = Double(stage.bounds.height)
        guard w >= 40, h >= 30, lyrics.hasSyncedLyrics else { return true }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let dt = max(0.0, min(0.1, rawDt))
        var posMs = max(0.0, positionSec * 1000.0)

        let resized = abs(w - stageW) > 0.5 || abs(h - stageH) > 0.5
        let hold = holdLayout && resized && current != nil
        fit = hold ? min(w / max(1.0, stageW), h / max(1.0, stageH)) : 1.0
        holdX = hold ? (w - stageW) / 2.0 : 0.0
        holdY = hold ? (h - stageH) / 2.0 : 0.0

        if !hold && (resized || builtMaxFontSize != maxFontSize) {
            stageW = w
            stageH = h
            builtMaxFontSize = maxFontSize
            phraseLayer.frame = CGRect(x: 0, y: 0, width: w, height: h)
            sparkleLayer.frame = CGRect(x: 0, y: 0, width: w, height: h)
            reset()
        }

        let backwardTolerance = isPlaying ? Self.jitterToleranceMs : 20.0
        let isBackwardSeek = !lastPosMs.isNaN && posMs < (lastPosMs - backwardTolerance)
        let isForwardSeek = !lastPosMs.isNaN && (posMs - lastPosMs) > Self.forwardSeekThresholdMs
        let catchUp = explicitSeekPending || lastPosMs.isNaN || isBackwardSeek || isForwardSeek

        // Smooth only small micro-jitter while playing; never clamp real backward seeks.
        if !catchUp && isPlaying && posMs < lastPosMs {
            posMs = lastPosMs
        }
        explicitSeekPending = false
        lastPosMs = posMs

        var anyChange = resized || builtMaxFontSize != maxFontSize || catchUp
        let index = findActiveIndex(posMs: posMs, isBackwardSeek: isBackwardSeek || catchUp)
        if catchUp || index != currentIndex {
            anyChange = true
            switchTo(index: index, posMs: posMs, catchUp: catchUp)
        }

        var settled = true
        var visualDirty = anyChange
        if let current {
            if !current.update(dt: dt, posMs: posMs, wordLeadMs: wordLeadMs, stageW: stageW, stageH: stageH, isPlaying: isPlaying) {
                settled = false
                visualDirty = true
            }
        }

        var i = exiting.count - 1
        while i >= 0 {
            settled = false
            visualDirty = true
            if exiting[i].updateExit(dt: dt, stageW: stageW) {
                exiting[i].root.removeFromSuperlayer()
                exiting.remove(at: i)
            }
            i -= 1
        }

        if !updateSparkles(dt: dt, isPlaying: isPlaying && !lensMode) {
            settled = false
            if !lensMode { visualDirty = true }
        }
        if !updateBlockMotion(dt: dt, isPlaying: isPlaying, beatImpulse: beatImpulse, snareImpulse: snareImpulse) {
            settled = false
            if !lensMode { visualDirty = true }
        }
        if visualDirty {
            visualRevision &+= 1
        }
        updateDebugSyncHud(posMs: posMs)
        return settled
    }

    private func updateDebugSyncHud(posMs: Double) {
        guard let hud = debugOverlayLabel else { return }
        let lineDisplay = currentIndex >= 0 ? "\(currentIndex + 1)/\(lyrics.lines.count)" : "interlude/\(lyrics.lines.count)"
        let timingSource = debugIsWordSyncedActive ? "word-synced" : "estimated"
        let activeWord = debugActiveWordText.isEmpty ? "-" : debugActiveWordText
        hud.stringValue = String(
            format: "POS: %.3fs | LINE: %@ | WORD: \"%@\" (%@)\nDRIFT: %+.1fms | OFF: %+dms | LEAD: %.0fms",
            posMs / 1000.0, lineDisplay, activeWord, timingSource, syncDebugDriftMs, syncDebugOffsetMs, wordLeadMs
        )
        let width = min(max(320.0, Double(stage.bounds.width) - 20.0), 540.0)
        hud.frame = CGRect(x: 10, y: 10, width: width, height: 34)
    }

    private func updateBlockMotion(dt: Double, isPlaying: Bool, beatImpulse: Double, snareImpulse: Double) -> Bool {
        if isPlaying && !lensMode { swayTime += dt }

        let reach = min(24.0, max(3.0, stageW * 0.013)) * (lensMode ? 0.5 : 1.0)
        let size = fit * (lensMode ? Self.lensBlockScale : 1.0)
        let sway = lensMode ? 0.0 : ((sin(swayTime * 0.95) * 0.75) + (sin((swayTime * 0.41) + 1.3) * 0.35))
        let speed = lensMode ? 0.0 : ((cos(swayTime * 0.95) * 0.75) + (cos((swayTime * 0.41) + 1.3) * 0.15))

        let still = lensMode ? true : vibration.update(dt: dt, beat: isPlaying ? beatImpulse : 0.0, snare: isPlaying ? snareImpulse : 0.0)

        let tx = holdX + (sway * reach) + (lensMode ? 0.0 : vibration.x)
        let ty = holdY + (lensMode ? 0.0 : (sin((swayTime * 0.63) + 0.4) * reach * 0.18) + vibration.y)
        let sx = size * (1.0 + (abs(speed) * 0.004) + (lensMode ? 0.0 : vibration.pulse))
        let sy = size * (1.0 + (lensMode ? 0.0 : vibration.pulse))
        let skewAngle = -speed * 0.55 * .pi / 180.0

        motionLayer.bounds = CGRect(x: 0, y: 0, width: stageW, height: stageH)
        motionLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        motionLayer.position = CGPoint(x: stageW * 0.5, y: stageH * 0.5)
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, CGFloat(tx), CGFloat(ty), 0)
        t = CATransform3DScale(t, CGFloat(sx), CGFloat(sy), 1.0)
        var skew = CATransform3DIdentity
        skew.m21 = CGFloat(tan(skewAngle))
        motionLayer.transform = CATransform3DConcat(skew, t)
        return still
    }

    // MARK: - Climax & Indexing

    private func chooseClimaxLines() {
        climaxLines.removeAll()
        let lines = lyrics.lines
        var ranked: [(index: Int, key: Double)] = []
        var sung = 0

        for i in 0..<lines.count {
            let text = lines[i].text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            sung += 1

            let tokens = buildTokens(index: i)
            guard let lastTok = tokens.last, lineEndMs(index: i) - lastTok.startMs >= 380.0 else { continue }

            var weight = tokens.count <= 4 ? 3.0 : (tokens.count <= 7 ? 1.6 : 0.8)
            if text.hasSuffix("!") || text.hasSuffix("?") { weight *= 2.0 }

            let roll = Double((stableHash(text, salt: i) % 10007) + 1) / 10008.0
            ranked.append((i, pow(roll, 1.0 / weight)))
        }

        let target = Int(round(Double(sung) * Self.climaxShare))
        for item in ranked.sorted(by: { $0.key > $1.key }) {
            if climaxLines.count >= target { break }
            if climaxLines.contains(item.index - 1) || climaxLines.contains(item.index + 1) { continue }
            climaxLines.insert(item.index)
        }
    }

    private func stableHash(_ text: String, salt: Int) -> UInt32 {
        var h: UInt32 = 2166136261 ^ (UInt32(bitPattern: Int32(truncatingIfNeeded: salt)) &* 16777619)
        for u in text.utf16 {
            h = (h ^ UInt32(u)) &* 16777619
        }
        h ^= h >> 15
        h &*= 2246822519
        return h ^ (h >> 13)
    }

    private func lineEndMs(index: Int) -> Double {
        let lines = lyrics.lines
        let start = lines[index].timestamp * 1000.0
        let spoken = max(lines[index].endTime * 1000.0, start + 4000.0)
        let next = index + 1 < lines.count ? lines[index + 1].timestamp * 1000.0 : Double.infinity
        return next - spoken > 6000.0 ? spoken + 2500.0 : next
    }

    private func findActiveIndex(posMs: Double, isBackwardSeek: Bool) -> Int {
        let lines = lyrics.lines
        guard !lines.isEmpty else { return -1 }

        var found = -1
        if !isBackwardSeek && cachedLookupIndex >= 0 && cachedLookupIndex < lines.count {
            let curStart = lines[cachedLookupIndex].timestamp * 1000.0 - wordLeadMs
            if curStart <= posMs {
                while cachedLookupIndex + 1 < lines.count,
                      lines[cachedLookupIndex + 1].timestamp * 1000.0 - wordLeadMs <= posMs {
                    cachedLookupIndex += 1
                }
                found = cachedLookupIndex
            }
        }

        if found < 0 {
            var low = 0
            var high = lines.count - 1
            while low <= high {
                let mid = (low + high) / 2
                if lines[mid].timestamp * 1000.0 - wordLeadMs <= posMs {
                    found = mid
                    low = mid + 1
                } else {
                    high = mid - 1
                }
            }
            cachedLookupIndex = found
        }

        if found < 0 || lines[found].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return -1
        }
        let start = lines[found].timestamp * 1000.0
        let next = found + 1 < lines.count ? lines[found + 1].timestamp * 1000.0 : Double.infinity
        let spoken = max(lines[found].endTime * 1000.0, start + 4000.0)
        let longGap = next - spoken > 6000.0
        return longGap && posMs > spoken + 2500.0 ? -1 : found
    }

    private func switchTo(index: Int, posMs: Double, catchUp: Bool, isInPlaceSwap: Bool = false) {
        if let current {
            for s in sparkles { s.release() }
            if catchUp {
                current.root.removeFromSuperlayer()
            } else {
                exiting.append(current)
                while exiting.count > 2 {
                    let old = exiting.removeFirst()
                    old.root.removeFromSuperlayer()
                }
            }
            self.current = nil
        }

        currentIndex = index
        let tokens = index >= 0 ? buildTokens(index: index) : (showInterludeNote ? [Token(text: "♪", startMs: posMs, gapAfter: false, canBreakAfter: true)] : [])
        guard !tokens.isEmpty else { return }

        let scale = Double(stage.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
        var climaxAtMs = Double.infinity
        if climaxLines.contains(index), let last = tokens.last {
            climaxAtMs = max(lineEndMs(index: index) - Self.climaxLeadMs, last.startMs + 160.0)
        }

        if !isInPlaceSwap {
            slideDirection = -slideDirection
        }
        debugPhraseGeneration += 1
        let phrase = Phrase(
            tokens: tokens,
            anchorMs: min(posMs, tokens.first?.startMs ?? posMs),
            stageW: stageW,
            stageH: stageH,
            maxFontSize: maxFontSize,
            backingScale: scale,
            climaxAtMs: climaxAtMs,
            slideDirection: isInPlaceSwap ? 0 : slideDirection,
            lite: liteEffects,
            lens: lensMode,
            supersampleLens: useSupersampledGlyphs,
            tint: tint
        )
        current = phrase
        phraseLayer.addSublayer(phrase.root)
        if catchUp {
            phrase.catchUp(posMs: posMs, wordLeadMs: wordLeadMs, stageW: stageW, stageH: stageH)
        }
    }

    // MARK: - Tokenization

    private struct Token {
        let text: String
        var startMs: Double
        let gapAfter: Bool
        let canBreakAfter: Bool
    }

    private func buildTokens(index: Int) -> [Token] {
        let lines = lyrics.lines
        let line = lines[index]
        let startMs = line.timestamp * 1000.0

        if let words = line.words, !words.isEmpty {
            return tokensFromWordSync(line: line, words: words)
        }

        var tokens = splitText(line.text.trimmingCharacters(in: .whitespacesAndNewlines))
        let nextMs = (index + 1 < lines.count ? lines[index + 1].timestamp : line.endTime) * 1000.0
        var span = max(250.0, (nextMs - startMs) * 0.85)
        let weightTotal = max(1.0, tokens.reduce(0.0) { $0 + Double($1.text.count) + 2.0 })
        span = min(span, weightTotal * 85.0)

        var passed = 0.0
        for i in 0..<tokens.count {
            tokens[i].startMs = startMs + (span * passed / weightTotal)
            passed += Double(tokens[i].text.count) + 2.0
        }
        return tokens
    }

    private func tokensFromWordSync(line: LyricLine, words: [LyricWord]) -> [Token] {
        var tokens: [Token] = []
        let full = line.text
        var cursor = full.startIndex
        let wordsAreSpaced = words.contains { w in
            guard let first = w.text.first, let last = w.text.last else { return false }
            return first.isWhitespace || last.isWhitespace
        }

        for word in words {
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }

            var gapAfter = word.text.last?.isWhitespace ?? false
            if let r = full.range(of: text, range: cursor..<full.endIndex) {
                cursor = r.upperBound
                if cursor < full.endIndex && full[cursor].isWhitespace {
                    gapAfter = true
                }
            } else if !wordsAreSpaced, let lastChar = text.last, !Self.isCjk(lastChar) {
                gapAfter = true
            }
            let canBreak = gapAfter || (text.last.map(Self.isCjk) ?? false)
            tokens.append(Token(text: text, startMs: word.timestamp * 1000.0, gapAfter: gapAfter, canBreakAfter: canBreak))
        }
        return tokens
    }

    private func splitText(_ text: String) -> [Token] {
        var tokens: [Token] = []
        for rawWord in text.split(whereSeparator: { $0.isWhitespace }) {
            let word = String(rawWord)
            if !word.contains(where: Self.isCjk) {
                tokens.append(Token(text: word, startMs: 0, gapAfter: true, canBreakAfter: true))
                continue
            }

            var parts: [String] = []
            for ch in word {
                let s = String(ch)
                if let prev = parts.last, let prevLast = prev.last, !Self.isCjk(ch), !Self.isCjk(prevLast) {
                    parts[parts.count - 1] = prev + s
                } else {
                    parts.append(s)
                }
            }
            for (i, p) in parts.enumerated() {
                tokens.append(Token(text: p, startMs: 0, gapAfter: i == parts.count - 1, canBreakAfter: true))
            }
        }
        return tokens
    }

    private static func isCjk(_ c: Character) -> Bool {
        for sc in c.unicodeScalars {
            let v = sc.value
            if (v >= 0x3040 && v <= 0x30FF) || (v >= 0x3400 && v <= 0x9FFF) || (v >= 0xF900 && v <= 0xFAFF) || (v >= 0x0E00 && v <= 0x0E7F) {
                return true
            }
        }
        return false
    }

    // MARK: - Sparkles & Droplets

    private func updateSparkles(dt: Double, isPlaying: Bool) -> Bool {
        var idle = true
        for s in sparkles {
            if s.isActive {
                s.update(dt: dt)
                idle = false
            } else if isPlaying, let current {
                s.delay -= dt
                if s.delay > 0 { continue }
                let (rect, anchor) = current.getActiveWordBounds()
                guard let anchor else { continue }
                s.delay = 0.15 + Double.random(in: 0..<0.9)
                let size = min(26.0, max(6.0, current.fontSize * Double.random(in: 0.16...0.30)))
                let life = Double.random(in: 0.8...1.5)
                s.start(anchor: anchor, at: pickEdgePoint(rect), size: size, life: life)
                idle = false
            }
        }
        return idle
    }

    private func pickEdgePoint(_ r: CGRect) -> CGPoint {
        let along = CGFloat.random(in: 0...1)
        switch Int.random(in: 0..<4) {
        case 0: return CGPoint(x: r.minX, y: r.minY + r.height * along)
        case 1: return CGPoint(x: r.maxX, y: r.minY + r.height * along)
        case 2: return CGPoint(x: r.minX + r.width * along, y: r.maxY)
        default: return CGPoint(x: r.minX + r.width * along, y: r.minY)
        }
    }

    private static func createSparkleStarImage(color: NSColor = .white) -> CGImage? {
        let dim = 64
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: dim,
            height: dim,
            bitsPerComponent: 8,
            bytesPerRow: dim * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let center = CGPoint(x: Double(dim) * 0.5, y: Double(dim) * 0.5)
        let glowColors = [
            color.withAlphaComponent(0.55).cgColor,
            color.withAlphaComponent(0.16).cgColor,
            color.withAlphaComponent(0.0).cgColor
        ] as CFArray
        if let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 0.35, 1.0]) {
            ctx.drawRadialGradient(glowGrad, startCenter: center, startRadius: 0, endCenter: center, endRadius: 24.0, options: [])
        }

        let arm = 30.0
        let waist = 2.6
        let star = CGMutablePath()
        star.move(to: CGPoint(x: center.x, y: center.y - arm))
        star.addQuadCurve(to: CGPoint(x: center.x + arm, y: center.y), control: CGPoint(x: center.x + waist, y: center.y - waist))
        star.addQuadCurve(to: CGPoint(x: center.x, y: center.y + arm), control: CGPoint(x: center.x + waist, y: center.y + waist))
        star.addQuadCurve(to: CGPoint(x: center.x - arm, y: center.y), control: CGPoint(x: center.x - waist, y: center.y + waist))
        star.addQuadCurve(to: CGPoint(x: center.x, y: center.y - arm), control: CGPoint(x: center.x - waist, y: center.y - waist))
        star.closeSubpath()

        ctx.addPath(star)
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
        return ctx.makeImage()
    }

    private static func createDropletGlossImage() -> CGImage? {
        let dim = 48
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: dim,
            height: dim,
            bitsPerComponent: 8,
            bytesPerRow: dim * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let colors = [
            NSColor(white: 1.0, alpha: 0.96).cgColor,
            NSColor(white: 1.0, alpha: 0.85).cgColor,
            NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 0.30).cgColor,
            NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 0.36).cgColor,
            NSColor(srgbRed: 0x52 / 255.0, green: 0x52 / 255.0, blue: 0x5B / 255.0, alpha: 0.45).cgColor,
            NSColor(srgbRed: 0x52 / 255.0, green: 0x52 / 255.0, blue: 0x5B / 255.0, alpha: 0.0).cgColor
        ] as CFArray
        let locations: [CGFloat] = [0.0, 0.16, 0.34, 0.72, 0.92, 1.0]
        if let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) {
            ctx.drawRadialGradient(
                grad,
                startCenter: CGPoint(x: Double(dim) * 0.35, y: Double(dim) * 0.72),
                startRadius: 0,
                endCenter: CGPoint(x: Double(dim) * 0.5, y: Double(dim) * 0.5),
                endRadius: Double(dim) * 0.5,
                options: []
            )
        }
        return ctx.makeImage()
    }

    // MARK: - BeatVibration

    private final class BeatVibration {
        private static let omega = 2.0 * Double.pi * 11.0
        private static let damping = 0.30
        private var intervals: [Double] = []
        private var clock = 0.0
        private var lastBeatAt = -Double.infinity
        private var lastJoltAt = -Double.infinity
        private var previousBeat = 0.0
        private var previousSnare = 0.0
        private var vx = 0.0
        private var vy = 0.0

        private(set) var x = 0.0
        private(set) var y = 0.0
        private(set) var pulse = 0.0
        private(set) var bpm = 0.0

        func update(dt: Double, beat: Double, snare: Double) -> Bool {
            clock += dt
            let beatHit = beat > 0.22 && beat > previousBeat + 0.10
            let snareHit = snare > 0.30 && snare > previousSnare + 0.12
            if beatHit { trackTempo() }

            let strength = max(beatHit ? beat : 0.0, snareHit ? snare * 0.85 : 0.0)
            let fast = bpm >= MoonlightBloomRenderer.highTempoBpm
            if strength > (fast ? 0.22 : 0.42) && clock - lastJoltAt > 0.09 {
                lastJoltAt = clock
                var amount = 1.5 + (2.5 * min(1.0, max(0.0, (strength - 0.22) / 0.60)))
                if !fast { amount = max(1.5, amount * 0.75) }

                let angle = Double.random(in: 0..<(2.0 * Double.pi))
                x = cos(angle) * amount
                y = sin(angle) * amount
                vx = 0.0
                vy = 0.0
                pulse = 0.010 * min(1.0, max(0.0, strength))
                previousBeat = beat
                previousSnare = snare
                return false
            }
            previousBeat = beat
            previousSnare = snare

            let steps = max(1, Int(ceil(dt / 0.004)))
            let h = dt / Double(steps)
            for _ in 0..<steps {
                vx += ((-Self.omega * Self.omega * x) - (2.0 * Self.damping * Self.omega * vx)) * h
                vy += ((-Self.omega * Self.omega * y) - (2.0 * Self.damping * Self.omega * vy)) * h
                x = min(4.0, max(-4.0, x + vx * h))
                y = min(4.0, max(-4.0, y + vy * h))
            }
            pulse *= exp(-9.0 * dt)

            if abs(x) + abs(y) < 0.04 && abs(vx) + abs(vy) < 1.0 && pulse < 0.0003 {
                x = 0; y = 0; vx = 0; vy = 0; pulse = 0
                return true
            }
            return false
        }

        private func trackTempo() {
            let gap = clock - lastBeatAt
            if gap < 0.22 { return }
            lastBeatAt = clock
            if gap > 1.5 {
                intervals.removeAll()
                bpm = 0.0
                return
            }
            intervals.append(gap)
            if intervals.count > 8 { intervals.removeFirst() }
            if intervals.count < 4 { return }
            let sorted = intervals.sorted()
            bpm = 60.0 / sorted[sorted.count / 2]
        }
    }

    // MARK: - Sparkle

    private final class Sparkle {
        let layer = CALayer()
        private var age = 0.0
        private var life = 1.0
        private var size = 10.0
        private weak var anchor: Word?
        private var offset = CGPoint.zero
        private(set) var isActive = false
        var delay = 0.0

        init(image: CGImage?) {
            layer.contents = image
            layer.contentsScale = 2.0
            layer.contentsGravity = .resizeAspect
            layer.opacity = 0.0
            layer.bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
        }

        func setImage(_ image: CGImage?) {
            layer.contents = image
        }

        func start(anchor: Word, at: CGPoint, size: Double, life: Double) {
            self.age = 0
            self.life = life
            self.size = size
            self.anchor = anchor
            self.offset = CGPoint(x: at.x - anchor.tx, y: at.y - anchor.ty)
            layer.position = at
            isActive = true
        }

        func update(dt: Double) {
            age += dt
            let t = age / life
            if t >= 1.0 {
                hide()
                return
            }
            if let anchor {
                layer.position = CGPoint(x: anchor.tx + offset.x, y: anchor.ty + offset.y)
            }
            let pulse = sin(Double.pi * t)
            let targetDiameter = size * (0.35 + 0.65 * pulse)
            let scale = targetDiameter / 64.0
            var tr = CATransform3DMakeRotation(CGFloat(18.0 * t * .pi / 180.0), 0, 0, 1)
            tr = CATransform3DScale(tr, CGFloat(scale), CGFloat(scale), 1.0)
            layer.transform = tr
            layer.opacity = Float(0.95 * pulse)
        }

        func release() {
            if !isActive { return }
            anchor = nil
            age = max(age, life * 0.75)
        }

        func hide() {
            isActive = false
            layer.opacity = 0.0
        }
    }

    // MARK: - Droplet & Word & Phrase

    private final class Droplet {
        let layer = CALayer()
        private let delay: Double
        private let restX: Double
        private let restY: Double
        private let radius: Double

        init(at: CGPoint, radius: Double, delay: Double) {
            self.radius = radius
            self.delay = delay
            self.restX = Double(at.x)
            self.restY = Double(at.y)

            layer.contents = MoonlightBloomRenderer.dropletGlossImage
            layer.bounds = CGRect(x: 0, y: 0, width: radius * 2.0, height: radius * 2.1)
            layer.position = CGPoint(x: restX, y: restY)
            layer.transform = CATransform3DMakeScale(0.001, 0.001, 1.0)
            layer.opacity = 0.0
        }

        func form(wordAge: Double) {
            let t = min(1.0, max(0.0, (wordAge - delay) / 0.45))
            let eased = 1.0 - pow(1.0 - t, 3.0)
            layer.opacity = Float(eased)
            layer.transform = CATransform3DMakeScale(CGFloat(max(0.001, eased)), CGFloat(max(0.001, eased)), 1.0)
            layer.position = CGPoint(x: restX, y: restY + (radius * 0.9 * eased))
        }

        func fall(t: Double, fontSize: Double) {
            layer.position = CGPoint(x: restX, y: restY + (radius * 0.9) + (fontSize * 0.5 * t * t))
            layer.transform = CATransform3DMakeScale(CGFloat(max(0.1, 1.0 - 0.25 * t)), CGFloat(1.0 + 0.7 * t), 1.0)
        }
    }

    private final class Word {
        let layer = CALayer()
        let glyphLayer: CALayer
        let text: String
        var startMs: Double
        let x: Double
        let width: Double
        let row: Int
        let rowHeight: Double
        let pad: Double
        let boxW: Double
        let boxH: Double
        let textTopOffset: Double
        let renderScale: Double
        let backingScale: Double
        let isClimaxWord: Bool
        let sheenLayer: CAGradientLayer?
        let surgeLayer: CALayer?
        var droplets: [Droplet] = []
        var age: Double = -1.0
        var tx: Double = 0.0
        var ty: Double = 0.0

        init(
            text: String,
            startMs: Double,
            x: Double,
            width: Double,
            row: Int,
            rowHeight: Double,
            pad: Double,
            boxW: Double,
            boxH: Double,
            textTopOffset: Double,
            renderScale: Double,
            backingScale: Double,
            isClimaxWord: Bool,
            glyphLayer: CALayer,
            sheenLayer: CAGradientLayer?,
            surgeLayer: CALayer?
        ) {
            self.text = text
            self.startMs = startMs
            self.x = x
            self.width = width
            self.row = row
            self.rowHeight = rowHeight
            self.pad = pad
            self.boxW = boxW
            self.boxH = boxH
            self.textTopOffset = textTopOffset
            self.renderScale = renderScale
            self.backingScale = backingScale
            self.isClimaxWord = isClimaxWord
            self.glyphLayer = glyphLayer
            self.sheenLayer = sheenLayer
            self.surgeLayer = surgeLayer
        }
    }

    private final class Phrase {
        let root = CALayer()
        let fontSize: Double

        private var words: [Word] = []
        private var rowX: [Double]
        private var rowVelocity: [Double]
        private let rowHeight: Double
        private var top = 0.0
        private var topVelocity = 0.0
        private var climaxAtMs: Double
        private let anchorMs: Double
        private let lens: Bool
        private let stageWidth: Double
        private let stageMidX: Double
        private let stageMidY: Double
        private let slideFrom: Double
        private var climaxAge = -1.0
        private var enterAge = 0.0
        private var enterCompleted = false
        private var exitAge = 0.0
        private var placed = false
        private var revealed = 0

        var activeWordText: String {
            guard revealed > 0, revealed <= words.count else { return "" }
            return words[revealed - 1].text
        }
        var revealedCount: Int { revealed }

        init(
            tokens: [Token],
            anchorMs: Double,
            stageW: Double,
            stageH: Double,
            maxFontSize: Double,
            backingScale: Double,
            climaxAtMs: Double,
            slideDirection: Int,
            lite: Bool,
            lens: Bool,
            supersampleLens: Bool = true,
            tint: MoonlightTint? = nil
        ) {
            self.lens = lens
            self.stageWidth = stageW
            self.anchorMs = anchorMs
            self.climaxAtMs = climaxAtMs
            self.stageMidX = stageW * 0.5
            self.stageMidY = stageH * 0.5
            self.slideFrom = Double(slideDirection) * stageW * 0.055

            root.frame = CGRect(x: 0, y: 0, width: stageW, height: stageH)
            root.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            root.position = CGPoint(x: stageW * 0.5, y: stageH * 0.5)
            root.allowsGroupOpacity = false

            let maxWidth = stageW * (lens ? 0.96 : 0.84)
            let maxHeight = stageH * (lens ? 0.90 : 0.78)
            var size = max(12.0, min(maxFontSize, min(stageW * 0.085, stageH * 0.26)))

            var layout: [(row: Int, x: Double, width: Double)] = []
            var rows = 1
            while true {
                let res = Self.layout(tokens: tokens, size: size, maxWidth: maxWidth)
                layout = res.items
                rows = res.rows
                let fits = res.widest <= maxWidth && Double(rows) * size * 1.28 <= maxHeight && rows <= 4
                if fits || size <= 12.0 { break }
                size = max(12.0, size * 0.93)
            }

            if rows > 1 {
                var narrower = maxWidth * 0.95
                while narrower > maxWidth * 0.5 {
                    let balanced = Self.layout(tokens: tokens, size: size, maxWidth: narrower)
                    if balanced.rows > rows || balanced.widest > narrower { break }
                    layout = balanced.items
                    narrower -= maxWidth * 0.05
                }
            }

            self.fontSize = size
            self.rowHeight = size * 1.28
            self.rowX = [Double](repeating: 0.0, count: rows)
            self.rowVelocity = [Double](repeating: 0.0, count: rows)
            self.top = (stageH - (Double(rows) * rowHeight)) * 0.5

            for r in 0..<rows {
                var rowEnd = 0.0
                for idx in 0..<tokens.count where layout[idx].row == r {
                    rowEnd = max(rowEnd, layout[idx].x + layout[idx].width)
                }
                self.rowX[r] = (stageW - rowEnd) * 0.5
            }

            for i in 0..<tokens.count {
                let item = layout[i]
                let isClimaxWord = (i == tokens.count - 1) && climaxAtMs.isFinite
                var droplets = lite ? 0 : min(tokens[i].text.count >= 5 ? 3 : 2, max(1, MoonlightBloomRenderer.maxDroplets / max(1, tokens.count)))
                if i * droplets >= MoonlightBloomRenderer.maxDroplets { droplets = 0 }
                let word = createWord(
                    token: tokens[i],
                    row: item.row,
                    x: item.x,
                    width: item.width,
                    backingScale: backingScale,
                    isClimaxWord: isClimaxWord,
                    lite: lite,
                    dropletCount: droplets,
                    supersampleLens: supersampleLens,
                    tint: tint
                )
                let initX = rowX[item.row] + item.x
                let initY = top + (Double(item.row) * rowHeight)
                word.tx = initX
                word.ty = initY
                word.layer.position = CGPoint(x: initX + item.width * 0.5, y: initY + rowHeight * 0.5)
                words.append(word)
                root.addSublayer(word.layer)
            }
        }

        private static func font(size: Double) -> NSFont {
            if let f = NSFont(name: "ArialRoundedMTBold", size: CGFloat(size)) {
                return f
            }
            return NSFont.systemFont(ofSize: CGFloat(size), weight: .black)
        }

        private static func measureWidth(_ text: String, size: Double) -> Double {
            let f = font(size: size)
            let sz = (text as NSString).size(withAttributes: [.font: f])
            return Double(sz.width)
        }

        private static func layout(tokens: [Token], size: Double, maxWidth: Double) -> (items: [(row: Int, x: Double, width: Double)], rows: Int, widest: Double) {
            var result: [(Int, Double, Double)] = []
            result.reserveCapacity(tokens.count)
            let space = size * 0.30
            var x = 0.0
            var row = 0
            var widest = 0.0

            var i = 0
            while i < tokens.count {
                var end = i
                var run = 0.0
                var widths: [Double] = []
                while true {
                    let w = measureWidth(tokens[end].text, size: size)
                    widths.append(w)
                    run += w
                    if tokens[end].canBreakAfter || end == tokens.count - 1 { break }
                    end += 1
                }

                if x > 0.0 && x + run > maxWidth {
                    row += 1
                    x = 0.0
                }
                for w in widths {
                    result.append((row, x, w))
                    x += w
                }
                widest = max(widest, x)
                if tokens[end].gapAfter { x += space }
                i = end + 1
            }

            return (result, row + 1, widest)
        }

        private func createWord(
            token: Token,
            row: Int,
            x: Double,
            width: Double,
            backingScale: Double,
            isClimaxWord: Bool,
            lite: Bool,
            dropletCount: Int,
            supersampleLens: Bool,
            tint: MoonlightTint?
        ) -> Word {
            let f = Self.font(size: fontSize)
            let pad = max(28.0, fontSize * 0.45)
            let boxW = max(8.0, width + pad * 2.0)
            let boxH = max(16.0, rowHeight + pad * 2.0)

            let wordLayer = CALayer()
            wordLayer.bounds = CGRect(x: 0, y: 0, width: boxW, height: boxH)
            wordLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            wordLayer.opacity = 0.0
            wordLayer.allowsGroupOpacity = false
            if isClimaxWord { wordLayer.zPosition = 1.0 }

            let lensZoom = (lens && supersampleLens) ? (1.0 / (1.0 - FisheyeLens.strength)) : 1.0
            let renderScale = max(1.0, backingScale) * (isClimaxWord ? 1.5 : 1.0) * lensZoom
            let textSize = (token.text as NSString).size(withAttributes: [.font: f])
            let textTopOffset = (rowHeight - Double(textSize.height)) * 0.5

            var surgeLayer: CALayer? = nil
            if isClimaxWord, let surgeCG = bakeWordBitmap(
                text: token.text,
                font: f,
                boxW: boxW,
                boxH: boxH,
                padX: pad,
                padY: pad + textTopOffset,
                scale: max(1.0, backingScale * 0.6),
                blurRadius: min(60.0, max(12.0, fontSize * 0.42)),
                isSurge: true,
                tint: tint
            ) {
                let sl = CALayer()
                sl.frame = wordLayer.bounds
                sl.contents = surgeCG
                FisheyeLens.applyRetinaLayerSettings(sl, scale: CGFloat(max(1.0, backingScale * 0.6)), recursive: false)
                sl.opacity = 0.0
                wordLayer.addSublayer(sl)
                surgeLayer = sl
            }

            let glyphLayer = CALayer()
            glyphLayer.frame = wordLayer.bounds
            if let cg = bakeWordBitmap(
                text: token.text,
                font: f,
                boxW: boxW,
                boxH: boxH,
                padX: pad,
                padY: pad + textTopOffset,
                scale: renderScale,
                blurRadius: 24.0,
                isSurge: false,
                tint: tint
            ) {
                glyphLayer.contents = cg
                FisheyeLens.applyRetinaLayerSettings(glyphLayer, scale: CGFloat(renderScale), recursive: false)
            }
            wordLayer.addSublayer(glyphLayer)

            var sheenLayer: CAGradientLayer? = nil
            if !lite, let maskCG = bakePlainTextMask(
                text: token.text,
                font: f,
                boxW: boxW,
                boxH: boxH,
                padX: pad,
                padY: pad + textTopOffset,
                scale: max(1.0, backingScale)
            ) {
                let grad = CAGradientLayer()
                grad.frame = wordLayer.bounds
                grad.startPoint = CGPoint(x: 0.0, y: 0.15)
                grad.endPoint = CGPoint(x: 1.0, y: 0.85)
                grad.colors = [
                    NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 0.0).cgColor,
                    NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 0.60).cgColor,
                    NSColor(white: 1.0, alpha: 1.0).cgColor,
                    NSColor(srgbRed: 0x71 / 255.0, green: 0x71 / 255.0, blue: 0x7A / 255.0, alpha: 0.53).cgColor,
                    NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 0.0).cgColor
                ]
                grad.locations = [0.0, 0.25, 0.50, 0.75, 1.0]
                grad.isHidden = true

                let mask = CALayer()
                mask.frame = grad.bounds
                mask.contents = maskCG
                mask.contentsScale = CGFloat(max(1.0, backingScale))
                grad.mask = mask
                wordLayer.addSublayer(grad)
                sheenLayer = grad
            }

            let word = Word(
                text: token.text,
                startMs: token.startMs,
                x: x,
                width: width,
                row: row,
                rowHeight: rowHeight,
                pad: pad,
                boxW: boxW,
                boxH: boxH,
                textTopOffset: textTopOffset,
                renderScale: renderScale,
                backingScale: backingScale,
                isClimaxWord: isClimaxWord,
                glyphLayer: glyphLayer,
                sheenLayer: sheenLayer,
                surgeLayer: surgeLayer
            )
            word.layer.frame = wordLayer.frame
            wordLayer.removeFromSuperlayer()

            let container = word.layer
            container.bounds = CGRect(x: 0, y: 0, width: boxW, height: boxH)
            container.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            container.opacity = 0.0
            if isClimaxWord { container.zPosition = 1.0 }
            if let s = surgeLayer { s.removeFromSuperlayer(); container.addSublayer(s) }
            glyphLayer.removeFromSuperlayer()
            container.addSublayer(glyphLayer)
            if let sh = sheenLayer { sh.removeFromSuperlayer(); container.addSublayer(sh) }

            if dropletCount > 0 {
                let outline = buildOutlinePath(text: token.text, font: f)
                let ob = outline.boundingBoxOfPath
                if !ob.isEmpty {
                    for _ in 0..<dropletCount {
                        for _ in 0..<14 {
                            let px = ob.minX + CGFloat.random(in: 0..<ob.width)
                            let py = ob.minY + CGFloat.random(in: 0..<ob.height)
                            let pt = CGPoint(x: px, y: py)
                            if !outline.contains(pt) { continue }
                            let r = fontSize * Double.random(in: 0.036...0.068)
                            let dDelay = Double.random(in: 0.10...0.40)
                            let flippedY = Double(ob.maxY - py)
                            let at = CGPoint(x: pad + Double(px), y: pad + textTopOffset + flippedY)
                            let droplet = Droplet(at: at, radius: r, delay: dDelay)
                            container.addSublayer(droplet.layer)
                            word.droplets.append(droplet)
                            break
                        }
                    }
                }
            }
            return word
        }

        private func buildOutlinePath(text: String, font: NSFont) -> CGPath {
            let ctFont = font as CTFont
            let attr = NSAttributedString(string: text, attributes: [.font: ctFont])
            let line = CTLineCreateWithAttributedString(attr)
            let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
            let path = CGMutablePath()
            for run in runs {
                let count = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: count)
                var positions = [CGPoint](repeating: .zero, count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
                for idx in 0..<count {
                    if let gp = CTFontCreatePathForGlyph(ctFont, glyphs[idx], nil) {
                        let tr = CGAffineTransform(translationX: positions[idx].x, y: positions[idx].y)
                        path.addPath(gp, transform: tr)
                    }
                }
            }
            return path
        }

        func applyTint(_ tint: MoonlightTint?) {
            let f = Self.font(size: fontSize)
            for w in words {
                if let cg = bakeWordBitmap(
                    text: w.text,
                    font: f,
                    boxW: w.boxW,
                    boxH: w.boxH,
                    padX: w.pad,
                    padY: w.pad + w.textTopOffset,
                    scale: w.renderScale,
                    blurRadius: 24.0,
                    isSurge: false,
                    tint: tint
                ) {
                    w.glyphLayer.contents = cg
                }
                if w.isClimaxWord, let sl = w.surgeLayer,
                   let surgeCG = bakeWordBitmap(
                        text: w.text,
                        font: f,
                        boxW: w.boxW,
                        boxH: w.boxH,
                        padX: w.pad,
                        padY: w.pad + w.textTopOffset,
                        scale: max(1.0, w.backingScale * 0.6),
                        blurRadius: min(60.0, max(12.0, fontSize * 0.42)),
                        isSurge: true,
                        tint: tint
                   ) {
                    sl.contents = surgeCG
                }
            }
        }

        private func bakeWordBitmap(
            text: String,
            font: NSFont,
            boxW: Double,
            boxH: Double,
            padX: Double,
            padY: Double,
            scale: Double,
            blurRadius: Double,
            isSurge: Bool,
            tint: MoonlightTint?
        ) -> CGImage? {
            let pxW = max(4, Int(ceil(boxW * scale)))
            let pxH = max(4, Int(ceil(boxH * scale)))
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: pxW * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }

            ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            // Flip so text draws upright inside CALayer with isGeometryFlipped = true
            ctx.translateBy(x: 0, y: CGFloat(boxH))
            ctx.scaleBy(x: 1, y: -1)

            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsCtx

            let textColor = tint?.textColor ?? .white
            let innerGlowColor = tint?.innerGlowColor ?? NSColor(srgbRed: 0xE4 / 255.0, green: 0xE4 / 255.0, blue: 0xE7 / 255.0, alpha: 1.0)
            let outerGlowColor = tint?.outerGlowColor ?? .white

            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: isSurge ? outerGlowColor : textColor
            ]
            let pt = NSPoint(x: padX, y: padY)

            if isSurge {
                ctx.saveGState()
                ctx.setShadow(offset: .zero, blur: CGFloat(blurRadius), color: outerGlowColor.withAlphaComponent(0.95).cgColor)
                (text as NSString).draw(at: pt, withAttributes: attrs)
                ctx.restoreGState()
            } else {
                // Wide soft bloom pass
                ctx.saveGState()
                ctx.setShadow(offset: .zero, blur: CGFloat(blurRadius), color: outerGlowColor.withAlphaComponent(0.60).cgColor)
                (text as NSString).draw(at: pt, withAttributes: attrs)
                ctx.restoreGState()

                // Tight inner glow pass
                ctx.saveGState()
                ctx.setShadow(offset: .zero, blur: 9.0, color: innerGlowColor.withAlphaComponent(0.55).cgColor)
                (text as NSString).draw(at: pt, withAttributes: attrs)
                ctx.restoreGState()
            }

            NSGraphicsContext.restoreGraphicsState()
            return ctx.makeImage()
        }

        private func bakePlainTextMask(
            text: String,
            font: NSFont,
            boxW: Double,
            boxH: Double,
            padX: Double,
            padY: Double,
            scale: Double
        ) -> CGImage? {
            let pxW = max(4, Int(ceil(boxW * scale)))
            let pxH = max(4, Int(ceil(boxH * scale)))
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: pxW * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }

            ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            ctx.translateBy(x: 0, y: CGFloat(boxH))
            ctx.scaleBy(x: 1, y: -1)

            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsCtx
            (text as NSString).draw(at: NSPoint(x: padX, y: padY), withAttributes: [.font: font, .foregroundColor: NSColor.white])
            NSGraphicsContext.restoreGraphicsState()
            return ctx.makeImage()
        }

        func swapTokenTimingsInPlace(newTokens: [Token], posMs: Double, wordLeadMs: Double, climaxAtMs: Double) -> Bool {
            guard newTokens.count == words.count else { return false }
            for i in 0..<words.count {
                let a = words[i].text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                let b = newTokens[i].text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                if a != b { return false }
            }
            self.climaxAtMs = climaxAtMs
            for i in 0..<words.count {
                words[i].startMs = newTokens[i].startMs
            }
            reveal(posMs: posMs, wordLeadMs: wordLeadMs)
            apply()
            return true
        }

        func catchUp(posMs: Double, wordLeadMs: Double, stageW: Double, stageH: Double) {
            enterCompleted = true
            enterAge = MoonlightBloomRenderer.slideInSec
            reveal(posMs: posMs, wordLeadMs: wordLeadMs)
            _ = reflow(dt: 0.0, posMs: posMs, wordLeadMs: wordLeadMs, stageW: stageW, stageH: stageH, snap: true)
            apply()
        }

        func update(dt: Double, posMs: Double, wordLeadMs: Double, stageW: Double, stageH: Double, isPlaying: Bool = true) -> Bool {
            // Derive phrase enter, climax, and word animations strictly from playback clock `posMs`.
            if enterCompleted {
                enterAge = MoonlightBloomRenderer.slideInSec
            } else {
                enterAge = max(0.0, min(MoonlightBloomRenderer.slideInSec, (posMs - anchorMs) / 1000.0))
                if enterAge >= MoonlightBloomRenderer.slideInSec { enterCompleted = true }
            }

            if climaxAtMs.isFinite && posMs >= climaxAtMs {
                climaxAge = min(MoonlightBloomRenderer.climaxSec, (posMs - climaxAtMs) / 1000.0)
            } else {
                climaxAge = -1.0
            }

            reveal(posMs: posMs, wordLeadMs: wordLeadMs)
            let reflowSettled = reflow(dt: dt, posMs: posMs, wordLeadMs: wordLeadMs, stageW: stageW, stageH: stageH, snap: !placed)
            apply()

            if !isPlaying {
                return reflowSettled
            }

            let wordsSettled = words.allSatisfy { $0.age < 0 || $0.age >= MoonlightBloomRenderer.liquidSec }
            let climaxSettled = climaxAge < 0 || climaxAge >= MoonlightBloomRenderer.climaxSec
            return enterAge >= MoonlightBloomRenderer.slideInSec && climaxSettled && wordsSettled && reflowSettled
        }

        private func reveal(posMs: Double, wordLeadMs: Double) {
            var count = 0
            for w in words {
                let threshold = w.startMs - wordLeadMs
                if threshold <= posMs {
                    w.age = min(MoonlightBloomRenderer.liquidSec, max(0.0, (posMs - threshold) / 1000.0))
                    count += 1
                } else {
                    w.age = -1.0
                }
            }
            if count == 0 && !words.isEmpty {
                words[0].age = min(MoonlightBloomRenderer.liquidSec, max(0.0, (posMs - (words[0].startMs - wordLeadMs)) / 1000.0))
                count = 1
            }
            revealed = count
        }

        private func reflow(dt: Double, posMs: Double, wordLeadMs: Double, stageW: Double, stageH: Double, snap: Bool) -> Bool {
            if revealed == 0 { return true }
            var settled = true
            var shown = revealed
            while shown < words.count && words[shown].startMs - wordLeadMs - MoonlightBloomRenderer.reflowLeadMs <= posMs {
                shown += 1
            }

            let lastRow = words[shown - 1].row
            for row in 0..<rowX.count {
                var visible = 0.0
                for i in 0..<shown where words[i].row == row {
                    visible = max(visible, words[i].x + words[i].width)
                }

                var target = (stageW - visible) * 0.5
                if visible == 0.0 {
                    if let firstInRow = words.first(where: { $0.row == row }) {
                        target = (stageW - firstInRow.width) * 0.5
                    }
                }

                if snap || row > lastRow {
                    rowX[row] = target
                    rowVelocity[row] = 0.0
                } else if !Self.spring(value: &rowX[row], velocity: &rowVelocity[row], target: target, dt: dt) {
                    settled = false
                }
            }

            let topTarget = (stageH - (Double(lastRow + 1) * rowHeight)) * 0.5
            if snap {
                top = topTarget
                topVelocity = 0.0
                placed = true
            } else if !Self.spring(value: &top, velocity: &topVelocity, target: topTarget, dt: dt) {
                settled = false
            }
            return settled
        }

        private static func spring(value: inout Double, velocity: inout Double, target: Double, dt: Double) -> Bool {
            if abs(target - value) < 0.1 && abs(velocity) < 0.5 {
                value = target
                velocity = 0.0
                return true
            }
            let omega = sqrt(MoonlightBloomRenderer.reflowStiffness)
            let delta = value - target
            let temp = (velocity + omega * delta) * dt
            let decay = exp(-omega * dt)
            velocity = (velocity - omega * temp) * decay
            value = target + ((delta + temp) * decay)
            return false
        }

        private func apply() {
            let enter = min(1.0, max(0.0, enterAge / MoonlightBloomRenderer.slideInSec))
            let glide = pow(1.0 - enter, 3.0)
            var rootT = CATransform3DMakeTranslation(CGFloat(slideFrom * glide), 0, 0)
            rootT = CATransform3DScale(rootT, CGFloat(1.0 + 0.09 * glide), 1.0, 1.0)
            root.transform = rootT

            let climaxT = climaxAge < 0 ? 0.0 : min(1.0, max(0.0, climaxAge / MoonlightBloomRenderer.climaxSec))
            let climax = 1.0 - pow(1.0 - climaxT, 4.0)

            for w in words {
                var tx = rowX[w.row] + w.x
                var ty = top + (Double(w.row) * rowHeight)

                if w.age < 0 {
                    w.layer.opacity = 0.0
                    w.tx = tx; w.ty = ty
                    w.layer.position = CGPoint(x: tx + w.width * 0.5, y: ty + rowHeight * 0.5)
                    continue
                }

                let t = min(1.0, max(0.0, w.age / MoonlightBloomRenderer.wordEnterSec))
                let eased = 1.0 - pow(1.0 - t, 3.0)
                let s = 0.88 + 0.12 * eased
                let ripple = exp(-6.0 * w.age) * sin(w.age * 19.0) * 0.045
                var sx = s * (1.0 + ripple)
                var sy = s * (1.0 - ripple)
                var opacity = min(1.0, max(0.0, t * 1.9))

                applyLiquid(w)

                if climaxAge >= 0 {
                    if let surge = w.surgeLayer {
                        var zoom = max(1.45, min(1.75, (stageMidX * 1.9) / max(1.0, w.width)))
                        if lens {
                            zoom = max(1.0, min(MoonlightBloomRenderer.lensMaxZoom, stageWidth / max(1.0, w.width)))
                        }
                        let scale = 1.0 + ((zoom - 1.0) * climax)
                        sx *= scale
                        sy *= scale
                        tx += (stageMidX - (w.width * 0.5) - tx) * 0.85 * climax
                        ty += (stageMidY - (rowHeight * 0.5) - ty) * 0.85 * climax
                        surge.opacity = Float(0.45 * climax + 0.55 * sin(Double.pi * climaxT))
                    } else {
                        opacity *= 1.0 - (0.93 * climax)
                    }
                }

                w.tx = tx
                w.ty = ty
                w.layer.position = CGPoint(x: tx + w.width * 0.5, y: ty + rowHeight * 0.5)
                w.layer.transform = CATransform3DMakeScale(CGFloat(sx), CGFloat(sy), 1.0)
                w.layer.opacity = Float(opacity)
            }
        }

        private func applyLiquid(_ w: Word) {
            if let sheen = w.sheenLayer {
                let sweep = (w.age - 0.12) / 0.75
                let visible = sweep > 0.0 && sweep < 1.0
                sheen.isHidden = !visible
                if visible {
                    let shift = -1.0 + 2.0 * sweep
                    sheen.locations = [
                        NSNumber(value: shift + 0.18),
                        NSNumber(value: shift + 0.38),
                        NSNumber(value: shift + 0.50),
                        NSNumber(value: shift + 0.60),
                        NSNumber(value: shift + 0.80)
                    ]
                }
            }
            for d in w.droplets {
                d.form(wordAge: w.age)
            }
        }

        func updateExit(dt: Double, stageW: Double) -> Bool {
            exitAge += dt
            let t = min(1.0, max(0.0, exitAge / MoonlightBloomRenderer.exitSec))
            let eased = t * t * (3.0 - 2.0 * t)
            if climaxAge >= 0 {
                let delta = (lens ? 0.10 : 0.45) * eased
                root.transform = CATransform3DMakeScale(CGFloat(1.0 + delta), CGFloat(1.0 + delta), 1.0)
            } else {
                var tr = CATransform3DMakeTranslation(0, CGFloat(-fontSize * 0.55 * eased), 0)
                tr = CATransform3DScale(tr, CGFloat(1.0 - 0.04 * eased), CGFloat(1.0 + 0.38 * eased), 1.0)
                root.transform = tr
            }

            for w in words where w.age >= 0 {
                if let sheen = w.sheenLayer {
                    sheen.isHidden = false
                    let shift = -1.0 + 2.0 * t
                    sheen.locations = [
                        NSNumber(value: shift + 0.18),
                        NSNumber(value: shift + 0.38),
                        NSNumber(value: shift + 0.50),
                        NSNumber(value: shift + 0.60),
                        NSNumber(value: shift + 0.80)
                    ]
                }
                for d in w.droplets {
                    d.fall(t: t, fontSize: fontSize)
                }
            }

            root.opacity = Float((1.0 - t) * (1.0 - t))
            return t >= 1.0
        }

        func getActiveWordBounds() -> (CGRect, Word?) {
            guard revealed > 0 else { return (.zero, nil) }
            var i = revealed - 1
            if i > 0 && Int.random(in: 0..<4) == 0 { i -= 1 }
            let w = words[i]
            let r = CGRect(x: w.tx, y: w.ty + rowHeight * 0.08, width: max(1.0, w.width), height: rowHeight * 0.84)
            return (r, w)
        }
    }
}
