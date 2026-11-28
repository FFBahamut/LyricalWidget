import AppKit
import Foundation

@main
struct VerifyMacPort {
    static func main() {
        var passed = 0
        var failed = 0

        func check(_ name: String, _ cond: Bool, _ detail: String = "") {
            if cond {
                passed += 1
            } else {
                failed += 1
                print("FAIL: \(name) \(detail)")
            }
        }

        // 1. MetadataCleaner
        check("MetadataCleaner.cleanTitle feat", MetadataCleaner.cleanTitle("Blinding Lights (feat. Someone)") == "Blinding Lights")
        check("MetadataCleaner.cleanTitle remaster", MetadataCleaner.cleanTitle("Bohemian Rhapsody - Remastered 2011") == "Bohemian Rhapsody")
        check("MetadataCleaner.cleanTitle video", MetadataCleaner.cleanTitle("Stay [Official Music Video] (4K)") == "Stay")
        check("MetadataCleaner.cleanArtist topic", MetadataCleaner.cleanArtist("The Weeknd - Topic") == "The Weeknd")
        check("MetadataCleaner.cleanArtist multi", MetadataCleaner.cleanArtist("Daft Punk, Pharrell Williams") == "Daft Punk")

        // 2. LrcParser
        let lrcSample = """
        [ti:Sample]
        [00:12.50]First line here
        [00:15.00][00:45.00]Repeated chorus
        [00:18.25]
        [00:20.00]Final line
        """
        let lines = LrcParser.parse(lrcSample)
        check("LrcParser count", lines.count == 4, "got \(lines.count)")
        check("LrcParser order 0", abs(lines[0].timestamp - 12.50) < 0.01)
        check("LrcParser order 1", abs(lines[1].timestamp - 15.00) < 0.01 && lines[1].text == "Repeated chorus")
        check("LrcParser order 2", abs(lines[2].timestamp - 20.00) < 0.01)
        check("LrcParser order 3", abs(lines[3].timestamp - 45.00) < 0.01 && lines[3].text == "Repeated chorus")
        check("LrcParser duration clamp", lines[2].duration == 10.0, "got \(lines[2].duration)")

        // 3. SpringDamper
        var pos = 0.0
        var vel = 0.0
        var settled = false
        for _ in 0..<240 {
            settled = SpringDamper.lineFluid.step(position: &pos, velocity: &vel, target: 100.0, dt: 1.0 / 60.0)
            if settled { break }
        }
        check("SpringDamper converges", settled && abs(pos - 100.0) < 0.1, "pos=\(pos)")

        // 4. ColorExtractor (Chromatic, Monochrome, Baked Ambient Backdrop)
        let colorImg = NSImage(size: NSSize(width: 64, height: 64))
        colorImg.lockFocus()
        NSColor(srgbRed: 0.92, green: 0.24, blue: 0.45, alpha: 1.0).setFill()
        NSRect(x: 0, y: 0, width: 64, height: 64).fill()
        NSColor(srgbRed: 0.15, green: 0.72, blue: 0.95, alpha: 1.0).setFill()
        NSRect(x: 32, y: 0, width: 32, height: 64).fill()
        colorImg.unlockFocus()

        let pal = ColorExtractor.extractPalette(from: colorImg)
        check("ColorExtractor chromatic", !pal.isMonochrome && pal.colors.count == 5)
        let themed = ColorExtractor.computeThemedLyricColors(palette: pal, enabled: true)
        let (_, _, activeL) = ColorExtractor.rgbToHsl(color: themed.activeColor)
        check("ColorExtractor active lightness range", activeL >= 0.69 && activeL <= 0.83, "L=\(activeL)")

        let monoImg = NSImage(size: NSSize(width: 64, height: 64))
        monoImg.lockFocus()
        NSColor(srgbRed: 0.2, green: 0.2, blue: 0.2, alpha: 1.0).setFill()
        NSRect(x: 0, y: 0, width: 64, height: 64).fill()
        NSColor(srgbRed: 0.8, green: 0.8, blue: 0.8, alpha: 1.0).setFill()
        NSRect(x: 0, y: 32, width: 64, height: 32).fill()
        monoImg.unlockFocus()
        let monoPal = ColorExtractor.extractPalette(from: monoImg)
        check("ColorExtractor monochrome gate", monoPal.isMonochrome)

        let baked = ColorExtractor.bakeAmbientBackdrop(from: colorImg)
        check("ColorExtractor baked backdrop", baked != nil && baked!.size == NSSize(width: 48, height: 48))

        // 5. FluidLyricWaveHelper layout & word wave
        let sampleLine = LyricLine(timestamp: 1.0, text: "Shine bright like a diamond", duration: 3.0)
        let visual = FluidLyricWaveHelper.buildLineVisual(
            line: sampleLine,
            centered: true,
            viewportWidth: 420,
            fontSize: 22,
            showSubLines: true,
            colors: themed,
            isGamingMode: false,
            backingScale: 2.0
        )
        check("FluidLyricWaveHelper words built", visual.words.count == 5 && visual.measuredHeight >= 28.0)
        _ = FluidLyricWaveHelper.updateWordWave(line: visual, effectivePos: 2.0, dt: 1.0 / 60.0, isGamingMode: false)
        check("FluidLyricWaveHelper gradient progressed", visual.words[0].lastProgress > 0.0)

        // 6. KineticLayoutDirector (Editorial + Poster)
        let director = KineticLayoutDirector()
        let edPhrase = director.createPhrase(
            line: sampleLine,
            lineIndex: 0,
            allLines: [sampleLine],
            palette: pal,
            vibeSetting: "Auto",
            kineticPreset: "Editorial",
            viewportSize: CGSize(width: 1920, height: 1080)
        )
        check("Kinetic Editorial phrase", !edPhrase.isPosterMode && edPhrase.words.count == 5 && edPhrase.visualSize.width > 100)

        for idx in 0..<12 {
            let testLine = LyricLine(timestamp: Double(idx * 3), text: idx == 0 ? "Why drop low?" : "Split turn line high!", duration: 2.5)
            let pPhrase = director.createPhrase(
                line: testLine,
                lineIndex: idx,
                allLines: [testLine],
                palette: pal,
                vibeSetting: "Auto",
                kineticPreset: "Poster",
                viewportSize: CGSize(width: 1920, height: 1080)
            )
            check("Kinetic Poster phrase \(idx)", pPhrase.isPosterMode && !pPhrase.words.isEmpty && pPhrase.visualSize.width > 0)
        }

        // 7. AppSettings roundtrip & sanitization
        let s = AppSettings()
        s.fontSize = 999
        s.fpsCap = 120
        s.sanitize()
        check("AppSettings sanitize", s.fontSize == 22.0 && s.fpsCap == 60)

        // 8. CleanWebMetadata
        let (wt, wa) = MacMediaService.cleanWebMetadata(rawTitle: "Starboy - The Weeknd - YouTube Music", rawArtist: "", appId: "com.google.Chrome", url: "https://music.youtube.com/watch?v=123")
        check("MacMediaService cleanWebMetadata", wt == "The Weeknd" || wa == "The Weeknd", "t=\(wt) a=\(wa)")

        // 9. Poisoned gibberish check
        check("LyricsWaterfallService poison check", LyricsWaterfallService.isPoisonedGibberish("hello wob gopini den world") && !LyricsWaterfallService.isPoisonedGibberish("Hello from the other side"))

        // 10. v2.5.0 MetadataCleaner (YouTube & Browser parsing + namesMatch)
        check("MetadataCleaner cleanYouTubeTitle", MetadataCleaner.cleanYouTubeTitle("Midnight City (Official Video)") == "Midnight City")
        let ytCandidates = MetadataCleaner.parseBrowserMedia(rawTitle: "The Weeknd - Blinding Lights (Official Audio) - YouTube", rawChannel: "TheWeekndVEVO")
        check("MetadataCleaner parseBrowserMedia candidates", !ytCandidates.isEmpty && ytCandidates.contains { MetadataCleaner.namesMatch($0.title, "Blinding Lights") })
        check("MetadataCleaner namesMatch", MetadataCleaner.namesMatch("The Weeknd", "Weeknd") && !MetadataCleaner.namesMatch("Daft Punk", "Nirvana"))

        // 11. v2.5.0 AppSettings normalization & album art clamp
        s.widgetAlbumArtSize = 999
        s.animationStyle = "moonlight"
        s.fullscreenKineticPreset = "unknown"
        s.sanitize()
        check("AppSettings clampAlbumArtSize max", AppSettings.clampAlbumArtSize(999) == AppSettings.maxAlbumArtSize)
        check("AppSettings clampAlbumArtSize min", AppSettings.clampAlbumArtSize(5) == AppSettings.minAlbumArtSize)
        check("AppSettings normalizeAnimationStyle", AppSettings.normalizeAnimationStyle("moonlight bloom") == AppSettings.moonlightBloomStyle)
        check("AppSettings normalizeKineticPreset fallback", AppSettings.normalizeKineticPreset("invalid") == "MoonlightBloom")

        // 12. v2.5.0 CodeLyricFormatter
        let codeTrack = TrackInfo()
        codeTrack.title = "Viva La Vida"
        codeTrack.artist = "Coldplay"
        codeTrack.album = "Viva La Vida"
        codeTrack.duration = 240
        codeTrack.sourceAppId = "Spotify"
        let codeLines = CodeLyricFormatter.formatLyrics(lines: [LyricLine(timestamp: 1.0, text: "I used to rule the world and never lie", duration: 4.0)], track: codeTrack)
        check("CodeLyricFormatter header + tokens", codeLines.count >= 2 && codeLines[0].isHeaderComment && !codeLines[1].tokens.isEmpty)

        // 13. v2.5.0 ReleaseNotesService markdown parsing
        let mockRelease = """
        {
          "tag_name": "v2.5.0",
          "body": "## Highlights\\n- **Moonlight Bloom**: Glowing word sweeps.\\n- General cleanup"
        }
        """
        let parsedNotes = ReleaseNotesService.fromReleaseJson(mockRelease, version: "2.5.0")
        check("ReleaseNotesService fromReleaseJson", parsedNotes.count == 3 && parsedNotes[1].title == "Moonlight Bloom", "count=\(parsedNotes.count)")
        let mismatchNotes = ReleaseNotesService.fromReleaseJson(#"{"tag_name":"v1.0.0","body":"old"}"#, version: "2.5.0")
        check("ReleaseNotesService fallback on version mismatch", mismatchNotes.count == ReleaseNotesService.fallback.count)

        // 14. v2.5.0 MoonlightBloomRenderer + FisheyeLens
        let stage = FlippedView(frame: CGRect(x: 0, y: 0, width: 640, height: 220))
        let moonlight = MoonlightBloomRenderer(stage: stage, showInterludeNote: true)
        moonlight.updateLyrics(LrcDocument(lines: [sampleLine]))
        _ = moonlight.updateFrame(dt: 1.0 / 60.0, positionSec: 1.5, isPlaying: true, beatImpulse: 0.4, snareImpulse: 0.2)
        moonlight.reset()
        let lens = FisheyeLens(targetView: stage)
        lens.setActive(true)
        lens.updateSize()
        let mapped = FisheyeLens.map(u: 0.5, v: 0.0)
        check("MoonlightBloomRenderer + FisheyeLens", Double(mapped.x) > 0.5 && lens.isActive)
        lens.setActive(false)

        // 15. MonitorService
        let monitors = MonitorService.getMonitors()
        check("MonitorService getMonitors", !monitors.isEmpty)

        // 16. KineticPhraseVisual & KineticLayoutDirector anchor-safe transform regression
        let dir = KineticLayoutDirector()
        let kineticVP = CGSize(width: 1280, height: 720)
        for preset in ["Editorial", "Poster"] {
            let phrase = dir.createPhrase(
                line: sampleLine,
                lineIndex: 0,
                allLines: [sampleLine],
                palette: .default(),
                vibeSetting: "Auto",
                kineticPreset: preset,
                viewportSize: kineticVP
            )
            phrase.container.bounds = CGRect(origin: .zero, size: phrase.visualSize)
            phrase.applyContainerTransform()
            let layer = phrase.container
            let ty = CGFloat(phrase.posterInfo?.pushTranslateY ?? 0.0)
            let centeredOk = abs(layer.position.x - phrase.worldAnchor.x) < 1.5 && abs(layer.position.y - (phrase.worldAnchor.y + ty)) < 1.5
            check("Kinetic \(preset) CALayer container transform", centeredOk, "pos=\(layer.position) anchor=\(phrase.worldAnchor)")
        }

        // 17. KineticLiveCodeRenderer CALayer hierarchy & population regression
        let lcHost = FlippedView(frame: CGRect(x: 0, y: 0, width: 800, height: 400))
        let liveCode = KineticLiveCodeRenderer(hostView: lcHost)
        liveCode.setVisible(true)
        liveCode.activate(width: 800, height: 400)
        liveCode.updateLyrics(LrcDocument(lines: [sampleLine]))
        func containsTextLayer(in view: NSView) -> Bool {
            func scanLayer(_ layer: CALayer) -> Bool {
                if layer is CATextLayer { return true }
                return (layer.sublayers ?? []).contains { scanLayer($0) }
            }
            if let l = view.layer, scanLayer(l) { return true }
            return view.subviews.contains { containsTextLayer(in: $0) }
        }
        check("LiveCode attaches pure CALayer text layers", containsTextLayer(in: lcHost) && lcHost.wantsLayer)

        // 18. KineticSpotlightFogRenderer hostView layer initialization
        let sfHost = FlippedView(frame: CGRect(x: 0, y: 0, width: 800, height: 400))
        let spotlight = KineticSpotlightFogRenderer(hostView: sfHost)
        spotlight.setVisible(true)
        spotlight.activate(width: 800, height: 400)
        spotlight.updateLyrics(LrcDocument(lines: [sampleLine]))
        check("SpotlightFog initializes host layer safely", sfHost.wantsLayer && sfHost.layer != nil && !sfHost.subviews.isEmpty)

        // 19. Browser title-only candidate fallback (YouTube Music tab without channel)
        let ytMusicCandidates = MetadataCleaner.parseBrowserMedia(rawTitle: "Blinding Lights - YouTube Music", rawChannel: "")
        check("Browser title-only candidate kept", !ytMusicCandidates.isEmpty && ytMusicCandidates.contains { $0.title == "Blinding Lights" && $0.artist.isEmpty })

        // 20. FluidLyricEngine zero-overlap word frames and anchor-safe container transform
        let overlapLine = LyricLine(timestamp: 1.0, text: "I tried some other drugs same without you don't", duration: 4.0)
        let lineVisual = FluidLyricWaveHelper.buildLineVisual(
            line: overlapLine,
            centered: true,
            viewportWidth: 360.0,
            fontSize: 22.0,
            showSubLines: false,
            colors: .defaultWhite(),
            isGamingMode: false,
            backingScale: 2.0
        )
        let hostWin = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 360, height: 220), styleMask: [.borderless], backing: .buffered, defer: false)
        hostWin.contentView = lineVisual.container
        hostWin.layoutIfNeeded()
        FluidLyricWaveHelper.applyLineTransform(line: lineVisual, viewportWidth: 360.0, currentY: 50.0, currentScale: 1.045, opacity: 1.0)
        var wordsOverlap = false
        for i in 0..<(lineVisual.words.count - 1) {
            let a = lineVisual.words[i].layer
            let b = lineVisual.words[i + 1].layer
            if abs(a.position.y - b.position.y) < 1.0 {
                let aMaxX = a.position.x + a.bounds.width * 0.5
                let bMinX = b.position.x - b.bounds.width * 0.5
                if bMinX < aMaxX - 0.5 {
                    wordsOverlap = true
                }
            }
        }
        check(
            "FluidLyricEngine words non-overlapping after layout",
            !wordsOverlap && lineVisual.container.layer?.anchorPoint == .zero && lineVisual.words.first?.layer.anchorPoint == CGPoint(x: 0.5, y: 0.5),
            "words=\(lineVisual.words.count)"
        )

        // 21. High-frequency SpringDamper stability at 30fps (dt=0.033)
        let fastSpring = SpringDamper(frequencyHz: 5.5, dampingRatio: 0.82)
        var sp = 0.0, sv = 0.0
        for _ in 0..<60 {
            fastSpring.step(position: &sp, velocity: &sv, target: 500.0, dt: 0.033)
        }
        check("High-frequency SpringDamper converges cleanly at 30fps", sp.isFinite && abs(sp - 500.0) < 1.0, "pos=\(sp)")

        // 22. FullscreenVibeWindow controls, .miniaturizable in fullscreen, zoom & accessibility
        let vibeWin = FullscreenVibeWindow(
            mediaService: MacMediaService(),
            lyricsService: LyricsWaterfallService(),
            audioBeatService: AudioBeatService(),
            settings: AppSettings(),
            initialLyrics: nil,
            initialTrack: nil,
            initialPalette: nil,
            targetScreen: NSScreen.main
        )
        let preZoomFrame = vibeWin.frame
        vibeWin.zoom(nil)
        let zoomedFrame = vibeWin.frame
        vibeWin.zoom(nil)
        vibeWin.toggleFullscreen()
        let fsHasMini = vibeWin.styleMask.contains(.miniaturizable)
        vibeWin.toggleFullscreen()
        let btnCtrl = WindowControlButton(frame: CGRect(x: 0, y: 0, width: 26, height: 26))
        btnCtrl.setAccessibilityLabel("Close Visualizer")
        check(
            "FullscreenVibeWindow zoom + fullscreen .miniaturizable + control accessibility",
            fsHasMini && zoomedFrame.width >= preZoomFrame.width && btnCtrl.accessibilityLabel() == "Close Visualizer",
            "fsMini=\(fsHasMini) zoomed=\(zoomedFrame) screens=\(NSScreen.screens.count)"
        )

        // 23. Exercise real WindowControlButton hitTest + action dispatch (not obstructed by windowHairline)
        func findControlButtons(in view: NSView) -> [WindowControlButton] {
            var list: [WindowControlButton] = []
            if let b = view as? WindowControlButton { list.append(b) }
            for sub in view.subviews { list.append(contentsOf: findControlButtons(in: sub)) }
            return list
        }
        let ctrlBtns = findControlButtons(in: vibeWin.contentView!)
        var hitAllControls = ctrlBtns.count == 4
        for b in ctrlBtns {
            let winPt = b.convert(NSPoint(x: b.bounds.midX, y: b.bounds.midY), to: nil)
            if vibeWin.contentView?.hitTest(winPt) !== b { hitAllControls = false }
        }
        var closedByBtn = false
        vibeWin.onClosedCallback = { closedByBtn = true }
        if let maxBtn = ctrlBtns.first(where: { $0.accessibilityLabel() == "Maximize" || $0.accessibilityLabel() == "Restore" }) {
            _ = NSApp.sendAction(maxBtn.action!, to: maxBtn.target, from: maxBtn)
        }
        let maxDidZoom = vibeWin.isZoomed
        if let fsBtn = ctrlBtns.first(where: { $0.accessibilityLabel() == "Fullscreen" || $0.accessibilityLabel() == "Exit Fullscreen" }) {
            _ = NSApp.sendAction(fsBtn.action!, to: fsBtn.target, from: fsBtn)
        }
        let fsDidEnter = vibeWin.styleMask.contains(.miniaturizable) && vibeWin.frame.size == (NSScreen.main?.frame.size ?? vibeWin.frame.size)
        if let closeBtn = ctrlBtns.first(where: { $0.accessibilityLabel() == "Close Visualizer" }) {
            _ = NSApp.sendAction(closeBtn.action!, to: closeBtn.target, from: closeBtn)
        }
        check(
            "WindowControlButton hitTest unobstructed + action paths execute",
            hitAllControls && maxDidZoom && fsDidEnter && closedByBtn,
            "hitAll=\(hitAllControls) zoom=\(maxDidZoom) fs=\(fsDidEnter) closed=\(closedByBtn)"
        )

        // 24. Monotonic playback clock extrapolation & pause/duration bounds
        let pPlay = MacMediaService.extrapolatePosition(basePosition: 10.0, elapsedSec: 0.35, playbackRate: 1.0, duration: 180.0, isPlaying: true)
        let pPause = MacMediaService.extrapolatePosition(basePosition: 10.35, elapsedSec: 4.0, playbackRate: 1.0, duration: 180.0, isPlaying: false)
        let pCap = MacMediaService.extrapolatePosition(basePosition: 179.0, elapsedSec: 5.0, playbackRate: 1.0, duration: 180.0, isPlaying: true)
        check(
            "MacMediaService monotonic clock extrapolation + pause freeze + duration cap",
            abs(pPlay - 10.35) < 0.001 && abs(pPause - 10.35) < 0.001 && abs(pCap - 180.0) < 0.001,
            "play=\(pPlay) pause=\(pPause) cap=\(pCap)"
        )

        // 25. Deterministic Moonlight Bloom timeline simulation:
        // play (estimated) -> late word-sync upgrade (in-place swap, zero reset) -> pause/resume -> jitter smooth -> backward seek (<800ms) -> backward line seek -> forward seek -> interlude
        let mbStage = FlippedView(frame: CGRect(x: 0, y: 0, width: 900, height: 500))
        let mbSync = MoonlightBloomRenderer(stage: mbStage, showInterludeNote: false)
        let estLines = [
            LyricLine(timestamp: 1.0, text: "I tried some drugs", duration: 3.0),
            LyricLine(timestamp: 4.5, text: "same without you", duration: 3.2),
            LyricLine(timestamp: 8.0, text: "blinded by lights", duration: 2.8),
            LyricLine(timestamp: 25.0, text: "far later line", duration: 3.0)
        ]
        let wsLines = [
            LyricLine(timestamp: 1.0, text: "I tried some drugs", duration: 3.0, words: [
                LyricWord(timestamp: 1.0, duration: 0.4, text: "I "),
                LyricWord(timestamp: 1.5, duration: 0.6, text: "tried "),
                LyricWord(timestamp: 2.3, duration: 0.6, text: "some "),
                LyricWord(timestamp: 3.0, duration: 0.8, text: "drugs")
            ]),
            LyricLine(timestamp: 4.5, text: "same without you", duration: 3.2, words: [
                LyricWord(timestamp: 4.5, duration: 0.8, text: "same "),
                LyricWord(timestamp: 5.3, duration: 0.9, text: "without "),
                LyricWord(timestamp: 6.4, duration: 1.0, text: "you")
            ]),
            LyricLine(timestamp: 8.0, text: "blinded by lights", duration: 2.8),
            LyricLine(timestamp: 25.0, text: "far later line", duration: 3.0)
        ]
        mbSync.updateLyrics(LrcDocument(provider: "LRCLIB", lines: estLines))

        // Play through line 0 in estimated mode
        _ = mbSync.updateFrame(dt: 1.0 / 60.0, positionSec: 1.05, isPlaying: true)
        _ = mbSync.updateFrame(dt: 1.0 / 60.0, positionSec: 2.35, isPlaying: true)
        let estOk = mbSync.debugActiveLineIndex == 0 && !mbSync.debugIsWordSyncedActive

        // Late word-sync upgrade arrives mid-line (must preserve line 0, position, and phrase generation without replay)
        let genBeforeUpgrade = mbSync.debugPhraseGeneration
        mbSync.updateLyrics(LrcDocument(provider: "NetEase", lines: wsLines), preserveActivePhrase: true)
        _ = mbSync.updateFrame(dt: 1.0 / 60.0, positionSec: 2.37, isPlaying: true)
        let swapOk = mbSync.debugPhraseGeneration == genBeforeUpgrade
            && mbSync.debugActiveLineIndex == 0
            && mbSync.debugIsWordSyncedActive
            && mbSync.debugActiveWordText == "some"

        // Pause freezes word count & position, resume advances seamlessly
        let revealedAtPause = mbSync.debugRevealedWordCount
        for _ in 0..<8 {
            _ = mbSync.updateFrame(dt: 1.0 / 60.0, positionSec: 2.37, isPlaying: false)
        }
        let pauseOk = mbSync.debugRevealedWordCount == revealedAtPause && abs(mbSync.debugLastPosMs - 2370.0) < 0.1
        _ = mbSync.updateFrame(dt: 1.0 / 60.0, positionSec: 3.05, isPlaying: true)
        let resumeWordOk = mbSync.debugActiveWordText == "drugs"

        // Advance to line 1 (5.80s), verify small jitter (-80ms) is smoothed while playing, then real backward seek (-500ms) updates line/words
        _ = mbSync.updateFrame(dt: 1.0 / 60.0, positionSec: 4.55, isPlaying: true)
        _ = mbSync.updateFrame(dt: 1.0 / 60.0, positionSec: 5.80, isPlaying: true)
        _ = mbSync.updateFrame(dt: 1.0 / 60.0, positionSec: 5.72, isPlaying: true)
        let jitterSmoothed = abs(mbSync.debugLastPosMs - 5800.0) < 0.1
        _ = mbSync.updateFrame(dt: 1.0 / 60.0, positionSec: 5.20, isPlaying: true) // -600ms real backward seek (<800ms old clamp!)
        let backWithinLineOk = abs(mbSync.debugLastPosMs - 5200.0) < 0.1 && mbSync.debugActiveLineIndex == 1 && mbSync.debugActiveWordText == "same"
        _ = mbSync.updateFrame(dt: 1.0 / 60.0, positionSec: 1.60, isPlaying: true) // backward seek across lines
        let backLineOk = mbSync.debugActiveLineIndex == 0 && mbSync.debugActiveWordText == "tried"
        _ = mbSync.updateFrame(dt: 1.0 / 60.0, positionSec: 8.20, isPlaying: true) // forward seek to line 2
        let fwdLineOk = mbSync.debugActiveLineIndex == 2
        _ = mbSync.updateFrame(dt: 1.0 / 60.0, positionSec: 16.50, isPlaying: true) // interlude gap before line 3
        let interludeOk = mbSync.debugActiveLineIndex == -1
        let settingsPreserved = AppSettings().syncOffsetMs == 150 && abs(AppSettings().moonlightWordLeadMs - 60.0) < 0.1
        check(
            "Moonlight Bloom simulation: late swap, pause/resume, jitter vs seek, lookup & offsets",
            estOk && swapOk && pauseOk && resumeWordOk && jitterSmoothed && backWithinLineOk && backLineOk && fwdLineOk && interludeOk && settingsPreserved,
            "est=\(estOk) swap=\(swapOk) pause=\(pauseOk) res=\(resumeWordOk) jit=\(jitterSmoothed) bwIn=\(backWithinLineOk) bwL=\(backLineOk) fwL=\(fwdLineOk) gap=\(interludeOk)"
        )

        // 26. v2.5.0 -> v2.5.1 settings migration (decodes legacy JSON preserving user offsets/bounds & initializing presets)
        let v250Json = """
        {
          "animationStyle" : "Moonlight Bloom",
          "audioReactiveGlow" : false,
          "autoHideWhenPaused" : false,
          "backgroundStyle" : "Transparent",
          "browserMediaBehavior" : 0,
          "displayMode" : "AlbumAndLyrics",
          "fontSize" : 22,
          "fpsCap" : 60,
          "fullscreenKineticIcons" : true,
          "fullscreenKineticPreset" : "MoonlightBloom",
          "fullscreenKineticVibe" : "Auto",
          "fullscreenLayoutMode" : "Split",
          "gamingMode" : false,
          "hasCustomPosition" : true,
          "hasSeenWelcome" : true,
          "height" : 361,
          "isHidden" : false,
          "isLocked" : false,
          "lastSeenVersion" : "2.5.0",
          "left" : 460,
          "lyricAlignment" : "Center",
          "moonlightFisheyeEnabled" : false,
          "moonlightWordLeadMs" : 60,
          "opacity" : 0.95,
          "posterDimMode" : true,
          "showIdleClock" : true,
          "showKineticPacingPill" : true,
          "showSubLines" : true,
          "showTrackSwitchBanner" : true,
          "spotlightBackdropMode" : "HdArtwork",
          "syncOffsetMs" : 0,
          "themeColoredLyrics" : true,
          "top" : 626,
          "vibeIsFullscreen" : false,
          "vibeWindowBounds" : { "height" : 754, "left" : 239, "top" : 199, "width" : 1231 },
          "vibeWindowState" : "Normal",
          "visibleLinesMode" : "5",
          "widgetAlbumArtSize" : 150,
          "width" : 667
        }
        """
        let migrated = try? SettingsService.decodeAndMigrate(data: Data(v250Json.utf8))
        check(
            "Settings v2.5.0 -> v2.5.1 migration preserves values & initializes defaults",
            migrated != nil
                && migrated?.settingsVersion == AppSettings.currentSchemaVersion
                && migrated?.hasSeenWelcome == true
                && migrated?.hasCompletedOnboarding == false
                && migrated?.syncOffsetMs == 0
                && abs((migrated?.moonlightWordLeadMs ?? 0) - 60.0) < 0.1
                && migrated?.vibeWindowBounds?.width == 1231
                && migrated?.presets.isEmpty == true
                && migrated?.restoreVibeLayout == false,
            "ver=\(migrated?.settingsVersion ?? -1)"
        )

        // 27. WidgetPreset & WidgetState capture, clean, apply & match (ignoring bounds)
        let presetSample = AppSettings()
        presetSample.displayMode = "LyricsOnly"
        presetSample.backgroundStyle = "Transparent"
        let captured = WidgetPreset(name: "  Night\nMode  ", state: WidgetState.capture(presetSample))
        let dup = WidgetPreset(name: "nightmode", state: WidgetState.capture(presetSample))
        let cleaned = WidgetPreset.clean([captured, dup, WidgetPreset(name: "   ", state: WidgetState())])
        let movedCopy = AppSettings()
        captured.state.apply(to: movedCopy)
        movedCopy.left = 910
        movedCopy.top = 240
        check(
            "WidgetPreset clean, apply & coordinate-invariant matches",
            cleaned.count == 1 && cleaned.first?.name == "NightMode" && captured.state.matches(movedCopy),
            "count=\(cleaned.count) name=\(cleaned.first?.name ?? "") match=\(captured.state.matches(movedCopy))"
        )

        // 28. MoonlightTint chromatic vs monochrome + non-resetting setTint
        let tintChromatic = MoonlightTint.fromPalette(pal)
        let tintMono = MoonlightTint.fromPalette(VibePalette.default())
        let genBeforeTint = mbSync.debugPhraseGeneration
        mbSync.setTint(tintChromatic)
        let tintPreservedPhrase = mbSync.debugPhraseGeneration == genBeforeTint && mbSync.currentTint == tintChromatic
        check(
            "MoonlightTint lifting + in-place renderer setTint without phrase reset",
            tintChromatic != nil && tintMono == nil && tintPreservedPhrase,
            "chrom=\(tintChromatic != nil) monoNil=\(tintMono == nil) preserved=\(tintPreservedPhrase)"
        )

        // 29. Gaming Mode 30 FPS cap preserves user fpsCap while clamping active rate
        check(
            "AppSettings Gaming Mode 30 FPS cap + version 2.5.1",
            AppSettings.effectiveWidgetFps(fpsCap: 60, gamingMode: true) == 30
                && AppSettings.effectiveWidgetFps(fpsCap: 60, gamingMode: false) == 60
                && AppVersionInfo.version == "2.5.1"
        )

        // 30. Idle throttling cadence & minute-boundary wake logic
        let idleStopped = MainOverlayController.targetRenderCadence(
            hasSyncedLyrics: false, displayMode: "AlbumAndLyrics", isPlaying: false,
            isInIdleClockMode: true, anyClockRolling: false, fpsCap: 60, gamingMode: false
        ) == .stopped
        let idleRolling = MainOverlayController.targetRenderCadence(
            hasSyncedLyrics: false, displayMode: "AlbumAndLyrics", isPlaying: false,
            isInIdleClockMode: true, anyClockRolling: true, fpsCap: 60, gamingMode: false
        ) == .active(fps: 60)
        let noLyricsPlaying = MainOverlayController.targetRenderCadence(
            hasSyncedLyrics: false, displayMode: "AlbumAndLyrics", isPlaying: true,
            isInIdleClockMode: false, anyClockRolling: false, fpsCap: 60, gamingMode: false
        ) == .progressOnly(hz: 4.0)
        let albumOnlySynced = MainOverlayController.targetRenderCadence(
            hasSyncedLyrics: true, displayMode: "AlbumOnly", isPlaying: true,
            isInIdleClockMode: false, anyClockRolling: false, fpsCap: 60, gamingMode: false
        ) == .progressOnly(hz: 4.0)
        let albumOnlyPaused = MainOverlayController.targetRenderCadence(
            hasSyncedLyrics: true, displayMode: "AlbumOnly", isPlaying: false,
            isInIdleClockMode: false, anyClockRolling: false, fpsCap: 60, gamingMode: false
        ) == .stopped
        let activeGaming = MainOverlayController.targetRenderCadence(
            hasSyncedLyrics: true, displayMode: "LyricsOnly", isPlaying: true,
            isInIdleClockMode: false, anyClockRolling: false, fpsCap: 60, gamingMode: true
        ) == .active(fps: 30)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let dMid = cal.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12, minute: 0, second: 45, nanosecond: 500_000_000))!
        let dEdge = cal.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12, minute: 0, second: 59, nanosecond: 990_000_000))!
        let delayMid = MainOverlayController.delayUntilNextMinuteBoundary(from: dMid, calendar: cal)
        let delayEdge = MainOverlayController.delayUntilNextMinuteBoundary(from: dEdge, calendar: cal)
        check(
            "Idle throttling cadence (idle stop, minute roll, 4 Hz no-lyrics/AlbumOnly, wake delay)",
            idleStopped && idleRolling && noLyricsPlaying && albumOnlySynced && albumOnlyPaused && activeGaming
                && abs(delayMid - 14.53) < 0.05 && delayEdge >= 0.05,
            "mid=\(delayMid) edge=\(delayEdge)"
        )

        // 31. Resize hold keeps Moonlight Bloom holdLayout consistent without resetting phrase
        let genBeforeHold = mbSync.debugPhraseGeneration
        mbSync.holdLayout = true
        _ = mbSync.updateFrame(dt: 1.0 / 60.0, positionSec: 16.52, isPlaying: true)
        mbSync.holdLayout = false
        check(
            "MoonlightBloomRenderer holdLayout toggles safely without resetting phrase",
            !mbSync.holdLayout && mbSync.debugPhraseGeneration == genBeforeHold
        )

        // 32. Theme Lyrics on/off palette selection + dark cover brightness/saturation clamp + no-replay toggle
        let darkCoverColor = NSColor(srgbRed: 0.08, green: 0.02, blue: 0.03, alpha: 1.0) // very dark crimson cover
        let mutedGreenColor = NSColor(srgbRed: 0.16, green: 0.24, blue: 0.20, alpha: 1.0)
        let darkPalette = VibePalette(
            primary: darkCoverColor,
            secondary: darkCoverColor,
            accent: mutedGreenColor,
            highlight: mutedGreenColor,
            darkAnchor: .black,
            colors: [darkCoverColor, mutedGreenColor],
            isMonochrome: false
        )
        let themeOnTint = MoonlightTint.fromPalette(darkPalette)
        let greyColor = NSColor(srgbRed: 0.28, green: 0.28, blue: 0.28, alpha: 1.0)
        let greyTint = MoonlightTint.fromPalette(primary: greyColor, accent: greyColor, monochrome: false)
        let themeOffTint: MoonlightTint? = nil

        var clampOk = false
        if let t = themeOnTint {
            let (_, tSat, tL) = ColorExtractor.rgbToHsl(color: t.textColor)
            let (_, _, inL) = ColorExtractor.rgbToHsl(color: t.innerGlowColor)
            let (_, outSat, outL) = ColorExtractor.rgbToHsl(color: t.outerGlowColor)
            clampOk = tSat >= 0.20 && outSat >= 0.44 && outSat <= 0.86 && tL >= 0.88 && inL >= 0.78 && outL >= 0.66
        }
        let genTheme = mbSync.debugPhraseGeneration
        mbSync.setTint(themeOnTint)
        let appliedOn = mbSync.currentTint == themeOnTint && mbSync.debugPhraseGeneration == genTheme
        mbSync.setTint(themeOffTint)
        let appliedOff = mbSync.currentTint == nil && mbSync.debugPhraseGeneration == genTheme
        let missingArtTint = MoonlightTint.fromPalette(VibePalette.default()) == nil
        check(
            "Theme Lyrics on/off + dark cover brightness/saturation clamp + live toggle without replay",
            clampOk && greyTint == nil && missingArtTint && appliedOn && appliedOff,
            "clamp=\(clampOk) greyNil=\(greyTint == nil) miss=\(missingArtTint) on=\(appliedOn) off=\(appliedOff)"
        )

        // 33. Fisheye Retina contentsScale == window.backingScaleFactor, trilinear filter, pixel output & dirty gating
        let fWin = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 460, height: 180),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let fStage = BackingAwareFlippedView(frame: NSRect(x: 0, y: 0, width: 460, height: 180))
        fStage.wantsLayer = true
        let fHolder = FlippedView(frame: fStage.bounds)
        fHolder.wantsLayer = true
        let fCanvas = FlippedView(frame: fStage.bounds.insetBy(dx: 460 * 0.12, dy: 180 * 0.10))
        fCanvas.wantsLayer = true
        fHolder.addSubview(fCanvas)
        fStage.addSubview(fHolder)
        fWin.contentView = fStage
        fWin.orderBack(nil)
        fStage.layoutSubtreeIfNeeded()

        let fRenderer = MoonlightBloomRenderer(stage: fCanvas, showInterludeNote: false)
        fRenderer.lensMode = true
        fRenderer.updateLyrics(LrcDocument(provider: "NetEase", lines: wsLines))
        var pausedSettled = false
        for _ in 0..<240 {
            pausedSettled = fRenderer.updateFrame(dt: 1.0 / 60.0, positionSec: 2.4, isPlaying: false)
            if pausedSettled { break }
        }
        let revSettled = fRenderer.visualRevision
        let settledStays = fRenderer.updateFrame(dt: 1.0 / 60.0, positionSec: 2.4, isPlaying: false)
            && fRenderer.visualRevision == revSettled

        let fLens = FisheyeLens(
            targetView: fStage,
            sourceView: fCanvas,
            sourceHolder: fHolder,
            sourceLayer: fRenderer.contentLayer
        )
        fLens.setActive(true)
        let didRender1 = fLens.renderIfNeeded(contentRevision: fRenderer.visualRevision)
        let passAfter1 = fLens.renderPassCount
        let didRenderSameRev = fLens.renderIfNeeded(contentRevision: fRenderer.visualRevision)
        let passAfterSame = fLens.renderPassCount

        let expectedScale = fWin.backingScaleFactor
        let filteredSublayer = fStage.layer?.sublayers?.last
        let scaleMatched = abs((fStage.layer?.contentsScale ?? 0) - expectedScale) < 0.01
            && abs((filteredSublayer?.contentsScale ?? 0) - expectedScale) < 0.01
            && abs((filteredSublayer?.rasterizationScale ?? 0) - expectedScale) < 0.01
            && filteredSublayer?.magnificationFilter == .trilinear
            && filteredSublayer?.minificationFilter == .trilinear
        let pixelWidthMatched = (fLens.lastRenderedImage?.width ?? 0) == Int(round(460.0 * Double(expectedScale)))
            && (fLens.lastRenderedImage?.height ?? 0) == Int(round(180.0 * Double(expectedScale)))
        var nonBlackLensPixels = 0
        if let cg = fLens.lastRenderedImage,
           let raw = cg.dataProvider?.data,
           let ptr = CFDataGetBytePtr(raw) {
            let count = CFDataGetLength(raw) / 4
            for i in stride(from: 0, to: count, by: 4) {
                let off = i * 4
                if ptr[off] > 8 || ptr[off + 1] > 8 || ptr[off + 2] > 8 {
                    nonBlackLensPixels += 1
                }
            }
        }
        fWin.close()
        check(
            "Fisheye Retina contentsScale/rasterizationScale == backingScaleFactor, trilinear, pixel-res & paused idle skip",
            pausedSettled && settledStays && didRender1 && !didRenderSameRev && passAfter1 == 1 && passAfterSame == 1 && scaleMatched && pixelWidthMatched && nonBlackLensPixels > 200,
            "pSet=\(pausedSettled) stays=\(settledStays) r1=\(didRender1) rSame=\(didRenderSameRev) scale=\(expectedScale) matched=\(scaleMatched) px=\(fLens.lastRenderedImage?.width ?? -1)x\(fLens.lastRenderedImage?.height ?? -1) nonBlack=\(nonBlackLensPixels)"
        )

        // 34. Paused widget with fisheye ON performs zero lens renders over a simulated 5s idle period (and ignores spurious layout ticks)
        fRenderer.useSupersampledGlyphs = false
        let idleWin = NSWindow(
            contentRect: NSRect(x: 90, y: 90, width: 460, height: 180),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let idleStage = BackingAwareFlippedView(frame: NSRect(x: 0, y: 0, width: 460, height: 180))
        idleStage.wantsLayer = true
        let idleHolder = FlippedView(frame: idleStage.bounds)
        idleHolder.wantsLayer = true
        let idleCanvas = FlippedView(frame: idleStage.bounds.insetBy(dx: 460 * 0.12, dy: 180 * 0.10))
        idleCanvas.wantsLayer = true
        idleHolder.addSubview(idleCanvas)
        idleStage.addSubview(idleHolder)
        idleWin.contentView = idleStage
        idleWin.orderBack(nil)
        idleStage.layoutSubtreeIfNeeded()

        let idleRenderer = MoonlightBloomRenderer(stage: idleCanvas, showInterludeNote: false)
        idleRenderer.useSupersampledGlyphs = false
        idleRenderer.lensMode = true
        idleRenderer.updateLyrics(LrcDocument(provider: "NetEase", lines: wsLines))
        _ = idleRenderer.updateFrame(dt: 1.0 / 60.0, positionSec: 2.4, isPlaying: false)
        let idleLens = FisheyeLens(targetView: idleStage, sourceView: idleCanvas, sourceHolder: idleHolder, sourceLayer: idleRenderer.contentLayer)
        idleLens.setActive(true)
        let initialRendered = idleLens.renderIfNeeded(contentRevision: idleRenderer.visualRevision)
        let passBeforeIdle = idleLens.renderPassCount
        var zeroRendersDuringIdle = initialRendered && passBeforeIdle == 1
        // Simulate 300 ticks (5 seconds at 60Hz) while paused + same frame notification
        for _ in 0..<300 {
            let frameSettled = idleRenderer.updateFrame(dt: 1.0 / 60.0, positionSec: 2.4, isPlaying: false)
            NotificationCenter.default.post(name: NSView.frameDidChangeNotification, object: idleStage)
            let rerendered = idleLens.renderIfNeeded(contentRevision: idleRenderer.visualRevision)
            if !frameSettled || rerendered {
                zeroRendersDuringIdle = false
                break
            }
        }
        // Also simulate held note between lines while playing: after line settles at t=11.0, sway/sparkles must not bump visualRevision
        for _ in 0..<60 {
            _ = idleRenderer.updateFrame(dt: 1.0 / 60.0, positionSec: 11.0, isPlaying: true)
        }
        _ = idleLens.renderIfNeeded(contentRevision: idleRenderer.visualRevision)
        let passAtHold = idleLens.renderPassCount
        let revAtHold = idleRenderer.visualRevision
        var heldPlayStable = true
        for k in 1...60 {
            let p = 11.0 + Double(k) * 0.005
            _ = idleRenderer.updateFrame(dt: 1.0 / 60.0, positionSec: p, isPlaying: true)
            if idleLens.renderIfNeeded(contentRevision: idleRenderer.visualRevision) {
                heldPlayStable = false
                break
            }
        }
        idleWin.close()
        check(
            "Paused fisheye widget performs 0 lens renders over simulated 5s idle period and skips sway/sparkle churn",
            zeroRendersDuringIdle && heldPlayStable && idleRenderer.visualRevision == revAtHold && idleLens.renderPassCount == passAtHold,
            "zeroIdle=\(zeroRendersDuringIdle) heldPlay=\(heldPlayStable) passes=\(idleLens.renderPassCount)/\(passAtHold)"
        )

        print("SUMMARY: passed=\(passed) failed=\(failed)")
        exit(failed == 0 ? 0 : 1)
    }
}
