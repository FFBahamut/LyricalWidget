import AppKit
import Foundation

final class TrackInfo: @unchecked Sendable {
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var thumbnail: NSImage?
    var artworkUrl: String = ""
    var duration: TimeInterval = 0
    var isPlaying: Bool = false
    var sourceAppId: String = ""
    var lookupCandidates: [(artist: String, title: String)] = []

    var isBrowserSource: Bool {
        MacMediaService.isBrowserApp(sourceAppId)
    }

    var isValid: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var isDjOrInterstitial: Bool {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines)

        if t.caseInsensitiveCompare("DJ") == .orderedSame ||
           t.caseInsensitiveCompare("DJ X") == .orderedSame ||
           t.caseInsensitiveCompare("Advertisement") == .orderedSame ||
           t.caseInsensitiveCompare("Spotify") == .orderedSame {
            return true
        }

        // Browser titles are free-form, so the guesses below would misfire on them
        if isBrowserSource { return false }

        if (a.isEmpty || a.caseInsensitiveCompare("Spotify") == .orderedSame) && duration <= 18.0 {
            return true
        }

        let lowerT = t.lowercased()
        if lowerT.hasPrefix("dj ") ||
           lowerT.contains("dj commentary") ||
           lowerT.contains("spotify dj") ||
           lowerT.contains("audio ad") ||
           lowerT.contains("advertisement") {
            return true
        }

        let lowerA = a.lowercased()
        if lowerA == "dj" || lowerA == "dj x" || lowerA.contains("spotify dj") {
            return true
        }

        return false
    }

    var cacheKey: String {
        "\(artist)_\(title)_\(album)_\(Int(duration))"
    }
}

/// Native macOS Media Session Service supporting Spotify, Apple Music, and Web Browsers (Chrome, Brave, Safari, Edge, Arc).
final class MacMediaService: @unchecked Sendable {
    private static let browserBundleIds: Set<String> = [
        "com.google.Chrome",
        "com.brave.browser",
        "com.microsoft.edgemac",
        "company.thebrowser.Browser",
        "com.apple.Safari",
        "org.mozilla.firefox",
        "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi"
    ]

    static func isBrowserApp(_ bundleId: String) -> Bool {
        browserBundleIds.contains(bundleId)
    }

    private let lock = NSLock()
    private let scriptQueue = DispatchQueue(label: "com.9headache.LyricalWidget.MediaScript", qos: .userInitiated)

    struct PlaybackClockSnapshot {
        let positionSec: Double
        let lastRawPosSec: Double
        let driftMs: Double
        let isPlaying: Bool
    }

    private var basePosition: TimeInterval = 0
    private var baseMonotonicTime: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var playbackRate: Double = 1.0
    private var _isPlaying: Bool = false
    private var trackDuration: TimeInterval = 0
    private var lastReportedRawPosition: TimeInterval = 0
    private var lastReportedTimestamp: TimeInterval = 0
    private var lastMeasuredDriftMs: Double = 0.0

    private var pollingTimer: DispatchSourceTimer?
    private var isPolling = false
    private var isDisposed = false
    private var deniedBundleIds: Set<String> = []
    private var artworkCache: [String: NSImage] = [:]
    private var activeBundleId: String = ""
    private var browserStartUptime: TimeInterval = 0
    private var lastBrowserTrackIdentity: String = ""

    private var distributedObservers: [NSObjectProtocol] = []
    private var ytMetadataCache: [String: (title: String, author: String)] = [:]
    private var compiledScripts: [String: NSAppleScript] = [:]
    private var lastBrowserPollUptime: TimeInterval = 0
    private var lastFullBrowserScanUptime: TimeInterval = 0
    private var lastActiveBrowserBundle: String = ""

    private(set) var currentTrack: TrackInfo = TrackInfo()
    private var _browserBehavior: BrowserMediaBehavior = .youTubeLyricsWithClockFallback
    private var _isBrowserSuppressed: Bool = false

    var browserBehavior: BrowserMediaBehavior {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _browserBehavior
        }
        set {
            lock.lock()
            _browserBehavior = newValue
            lock.unlock()
        }
    }

    var isBrowserSuppressed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isBrowserSuppressed
    }

    var onTrackChanged: ((TrackInfo) -> Void)?
    var onArtworkUpdated: ((TrackInfo) -> Void)?
    var onPlaybackStateChanged: ((Bool) -> Void)?
    var onTimelineResynced: ((TimeInterval) -> Void)?
    var onBrowserSuppressionChanged: (() -> Void)?

    var isPlaying: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isPlaying
    }

    static func extrapolatePosition(
        basePosition: Double,
        elapsedSec: Double,
        playbackRate: Double,
        duration: Double,
        isPlaying: Bool
    ) -> Double {
        guard isPlaying, playbackRate > 0.0 else {
            return max(0.0, basePosition)
        }
        var current = basePosition + max(0.0, elapsedSec) * playbackRate
        if duration > 0 && current > duration {
            current = duration
        }
        return max(0.0, current)
    }

    func clockSnapshot() -> PlaybackClockSnapshot {
        lock.lock()
        defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        let pos = currentPositionLocked(now: now)
        return PlaybackClockSnapshot(
            positionSec: pos,
            lastRawPosSec: lastReportedRawPosition,
            driftMs: lastMeasuredDriftMs,
            isPlaying: _isPlaying
        )
    }

    var currentPosition: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return currentPositionLocked(now: ProcessInfo.processInfo.systemUptime)
    }

    func initialize() {
        registerDistributedObservers()
        startPolling()
        pollOnce(forceTrackRefresh: true)
    }

    func reevaluateSessions() {
        pollOnce(forceTrackRefresh: true)
    }

    func forceReconnect() {
        lock.lock()
        deniedBundleIds.removeAll()
        lock.unlock()
        pollOnce(forceTrackRefresh: true)
    }

    private func registerDistributedObservers() {
        let dnc = DistributedNotificationCenter.default()
        let obs1 = dnc.addObserver(forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: nil) { [weak self] _ in
            self?.pollOnce(forceTrackRefresh: false)
        }
        let obs2 = dnc.addObserver(forName: NSNotification.Name("com.apple.Music.playerInfo"), object: nil, queue: nil) { [weak self] _ in
            self?.pollOnce(forceTrackRefresh: false)
        }
        distributedObservers = [obs1, obs2]
    }

    private func startPolling() {
        let timer = DispatchSource.makeTimerSource(queue: scriptQueue)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.55)
        timer.setEventHandler { [weak self] in
            self?.pollOnce(forceTrackRefresh: false)
        }
        timer.resume()
        pollingTimer = timer
    }

    private struct MediaSnapshot {
        let bundleId: String
        let title: String
        let artist: String
        let album: String
        let duration: TimeInterval
        let position: TimeInterval
        let isPlaying: Bool
        let artworkUrl: String
        let score: Int
        let isBrowser: Bool
        let hasRealClock: Bool
        let capturedAt: TimeInterval
        let lookupCandidates: [(artist: String, title: String)]
    }

    private func pollOnce(forceTrackRefresh: Bool) {
        scriptQueue.async { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            if self.isDisposed || self.isPolling {
                self.lock.unlock()
                return
            }
            self.isPolling = true
            let ignoreBrowsers = (self._browserBehavior == .showClock)
            self.lock.unlock()

            defer {
                self.lock.lock()
                self.isPolling = false
                self.lock.unlock()
            }

            let runningBundles = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
            var candidates: [MediaSnapshot] = []

            if runningBundles.contains("com.spotify.client"), !self.isDenied("com.spotify.client") {
                if let snap = self.querySpotify() {
                    candidates.append(snap)
                }
            }

            if runningBundles.contains("com.apple.Music"), !self.isDenied("com.apple.Music") {
                if let snap = self.queryAppleMusic() {
                    candidates.append(snap)
                }
            }

            let dedicatedPlaying = candidates.contains { $0.isPlaying }
            var suppressedAnyBrowser = false
            let pollNow = ProcessInfo.processInfo.systemUptime

            if !dedicatedPlaying && (forceTrackRefresh || (pollNow - self.lastBrowserPollUptime) >= 0.90) {
                self.lastBrowserPollUptime = pollNow
                let browsers: [(bundle: String, name: String, isSafari: Bool)] = [
                    ("com.google.Chrome", "Google Chrome", false),
                    ("com.brave.browser", "Brave Browser", false),
                    ("com.microsoft.edgemac", "Microsoft Edge", false),
                    ("company.thebrowser.Browser", "Arc", false),
                    ("com.apple.Safari", "Safari", true)
                ]
                let activeBrowserKnown = !self.lastActiveBrowserBundle.isEmpty && runningBundles.contains(self.lastActiveBrowserBundle)
                let doFullScan = forceTrackRefresh || !activeBrowserKnown || (pollNow - self.lastFullBrowserScanUptime) >= 2.5

                for b in browsers where runningBundles.contains(b.bundle) && !self.isDenied(b.bundle) {
                    if !doFullScan && b.bundle != self.lastActiveBrowserBundle { continue }
                    if let snap = self.queryBrowser(bundleId: b.bundle, appName: b.name, isSafari: b.isSafari) {
                        self.lastActiveBrowserBundle = b.bundle
                        if ignoreBrowsers {
                            suppressedAnyBrowser = true
                        } else {
                            candidates.append(snap)
                        }
                    }
                }
                if doFullScan {
                    self.lastFullBrowserScanUptime = pollNow
                    if !candidates.contains(where: { $0.isBrowser }) {
                        self.lastActiveBrowserBundle = ""
                    }
                }
            }

            let best = candidates.max(by: { $0.score < $1.score })
            // Keep active browser session alive on ticks where browser scan was intentionally throttled
            if best == nil && !dedicatedPlaying && !forceTrackRefresh && !ignoreBrowsers && !self.lastActiveBrowserBundle.isEmpty && (pollNow - self.lastBrowserPollUptime) < 0.90 {
                self.lock.lock()
                let currentlyBrowser = self.currentTrack.isValid && self.currentTrack.isBrowserSource
                self.lock.unlock()
                if currentlyBrowser {
                    return
                }
            }
            let suppressed = (best == nil) ? suppressedAnyBrowser : (suppressedAnyBrowser && !(best?.isPlaying ?? false))

            var suppressionChanged = false
            self.lock.lock()
            if self._isBrowserSuppressed != suppressed {
                self._isBrowserSuppressed = suppressed
                suppressionChanged = true
            }
            self.lock.unlock()

            if suppressionChanged {
                DispatchQueue.main.async { [weak self] in
                    self?.onBrowserSuppressionChanged?()
                }
            }

            self.applySnapshot(best, forceTrackRefresh: forceTrackRefresh)
        }
    }

    private func isDenied(_ bundleId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return deniedBundleIds.contains(bundleId)
    }

    private func markDenied(_ bundleId: String) {
        lock.lock()
        deniedBundleIds.insert(bundleId)
        lock.unlock()
    }

    private func compiledScript(for source: String) -> NSAppleScript? {
        if let existing = compiledScripts[source] {
            return existing
        }
        guard let script = NSAppleScript(source: source) else { return nil }
        script.compileAndReturnError(nil)
        if compiledScripts.count > 24 { compiledScripts.removeAll() }
        compiledScripts[source] = script
        return script
    }

    private func runAppleScript(_ source: String, bundleId: String) -> String? {
        guard let script = compiledScript(for: source) else { return nil }
        var errorDict: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorDict)
        if let err = errorDict {
            if let code = err[NSAppleScript.errorNumber] as? Int, code == -1743 {
                markDenied(bundleId)
            }
            return nil
        }
        return descriptor.stringValue
    }

    private func runAppleScriptData(_ source: String, bundleId: String) -> Data? {
        guard let script = compiledScript(for: source) else { return nil }
        var errorDict: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorDict)
        if let err = errorDict {
            if let code = err[NSAppleScript.errorNumber] as? Int, code == -1743 {
                markDenied(bundleId)
            }
            return nil
        }
        return descriptor.data
    }

    private func querySpotify() -> MediaSnapshot? {
        let sep = "|||LW|||"
        let src = """
        tell application id "com.spotify.client"
            set pState to (player state as string)
            if pState is "stopped" then
                return "STOPPED"
            end if
            set tName to name of current track
            set tArtist to artist of current track
            set tAlbum to album of current track
            set tDur to duration of current track
            set tPos to player position
            set tArt to artwork url of current track
            return pState & "\(sep)" & tName & "\(sep)" & tArtist & "\(sep)" & tAlbum & "\(sep)" & (tDur as string) & "\(sep)" & (tPos as string) & "\(sep)" & tArt
        end tell
        """
        guard let raw = runAppleScript(src, bundleId: "com.spotify.client") else { return nil }
        let capturedAt = ProcessInfo.processInfo.systemUptime
        if raw == "STOPPED" { return nil }
        let parts = raw.components(separatedBy: sep)
        guard parts.count >= 7 else { return nil }

        let isPlaying = parts[0].lowercased().contains("playing")
        let title = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
        let album = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
        let rawDur = Double(parts[4].replacingOccurrences(of: ",", with: ".")) ?? 0
        let duration = rawDur > 1800.0 ? rawDur / 1000.0 : rawDur
        let position = Double(parts[5].replacingOccurrences(of: ",", with: ".")) ?? 0
        var artUrl = parts[6].trimmingCharacters(in: .whitespacesAndNewlines)
        if artUrl == "missing value" { artUrl = "" }

        let score = 150 + (isPlaying ? 100 : 0)
        return MediaSnapshot(
            bundleId: "com.spotify.client",
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            position: position,
            isPlaying: isPlaying,
            artworkUrl: artUrl,
            score: score,
            isBrowser: false,
            hasRealClock: true,
            capturedAt: capturedAt,
            lookupCandidates: []
        )
    }

    private func queryAppleMusic() -> MediaSnapshot? {
        let sep = "|||LW|||"
        let src = """
        tell application id "com.apple.Music"
            set pState to (player state as string)
            if pState is "stopped" then
                return "STOPPED"
            end if
            set tName to name of current track
            set tArtist to artist of current track
            set tAlbum to album of current track
            set tDur to duration of current track
            set tPos to player position
            return pState & "\(sep)" & tName & "\(sep)" & tArtist & "\(sep)" & tAlbum & "\(sep)" & (tDur as string) & "\(sep)" & (tPos as string)
        end tell
        """
        guard let raw = runAppleScript(src, bundleId: "com.apple.Music") else { return nil }
        let capturedAt = ProcessInfo.processInfo.systemUptime
        if raw == "STOPPED" { return nil }
        let parts = raw.components(separatedBy: sep)
        guard parts.count >= 6 else { return nil }

        let isPlaying = parts[0].lowercased().contains("playing")
        let title = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
        let album = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
        let duration = Double(parts[4].replacingOccurrences(of: ",", with: ".")) ?? 0
        let position = Double(parts[5].replacingOccurrences(of: ",", with: ".")) ?? 0

        let score = 100 + (isPlaying ? 60 : 0)
        return MediaSnapshot(
            bundleId: "com.apple.Music",
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            position: position,
            isPlaying: isPlaying,
            artworkUrl: "",
            score: score,
            isBrowser: false,
            hasRealClock: true,
            capturedAt: capturedAt,
            lookupCandidates: []
        )
    }

    private func queryBrowser(bundleId: String, appName: String, isSafari: Bool) -> MediaSnapshot? {
        let sep = "|||LW|||"
        let jsProbe = "(function(){var v=document.querySelector('video,audio');if(!v||!isFinite(v.duration))return '';return (v.paused?'0':'1')+'|'+(v.currentTime||0)+'|'+(v.duration||0);})()"
        let src: String
        if isSafari {
            src = """
            tell application "\(appName)"
                if (count of windows) is 0 then return ""
                try
                    set ct to current tab of front window
                    set cu to URL of ct
                    if cu contains "open.spotify.com" or cu contains "music.youtube.com" or cu contains "youtube.com/watch" or cu contains "soundcloud.com" or cu contains "music.apple.com" then
                        set jv to ""
                        try
                            set jv to do JavaScript "\(jsProbe)" in ct
                        end try
                        return (name of ct) & "\(sep)" & cu & "\(sep)" & jv
                    end if
                end try
                repeat with w in windows
                    repeat with t in tabs of w
                        set u to URL of t
                        if u contains "open.spotify.com" or u contains "music.youtube.com" or u contains "youtube.com/watch" or u contains "soundcloud.com" or u contains "music.apple.com" then
                            set jv to ""
                            try
                                set jv to do JavaScript "\(jsProbe)" in t
                            end try
                            return (name of t) & "\(sep)" & u & "\(sep)" & jv
                        end if
                    end repeat
                end repeat
                return ""
            end tell
            """
        } else {
            src = """
            tell application "\(appName)"
                if (count of windows) is 0 then return ""
                try
                    set atab to active tab of front window
                    set au to URL of atab
                    if au contains "open.spotify.com" or au contains "music.youtube.com" or au contains "youtube.com/watch" or au contains "soundcloud.com" or au contains "music.apple.com" then
                        set jv to ""
                        try
                            set jv to execute atab javascript "\(jsProbe)"
                        end try
                        return (title of atab) & "\(sep)" & au & "\(sep)" & jv
                    end if
                end try
                repeat with w in windows
                    repeat with t in tabs of w
                        set u to URL of t
                        if u contains "open.spotify.com" or u contains "music.youtube.com" or u contains "youtube.com/watch" or u contains "soundcloud.com" or u contains "music.apple.com" then
                            set jv to ""
                            try
                                set jv to execute t javascript "\(jsProbe)"
                            end try
                            return (title of t) & "\(sep)" & u & "\(sep)" & jv
                        end if
                    end repeat
                end repeat
                return ""
            end tell
            """
        }

        guard let raw = runAppleScript(src, bundleId: bundleId), !raw.isEmpty else { return nil }
        let capturedAt = ProcessInfo.processInfo.systemUptime
        let parts = raw.components(separatedBy: sep)
        guard parts.count >= 2 else { return nil }

        let tabTitle = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let tabUrl = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let jsTelemetry = parts.count >= 3 ? parts[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        guard !tabTitle.isEmpty else { return nil }

        let lowerTitle = tabTitle.lowercased()
        if lowerTitle == "spotify" ||
           lowerTitle == "spotify – web player" ||
           lowerTitle == "spotify - web player" ||
           lowerTitle == "spotify web player" ||
           lowerTitle == "youtube music" ||
           lowerTitle == "youtube" ||
           lowerTitle == "soundcloud" {
            return nil
        }

        var cleanTitle: String
        var cleanArtist: String
        var candidates: [(artist: String, title: String)] = []

        var videoId = ""
        if (tabUrl.contains("youtube.com/watch") || tabUrl.contains("music.youtube.com/watch")),
           let comps = URLComponents(string: tabUrl),
           let vid = comps.queryItems?.first(where: { $0.name == "v" })?.value,
           !vid.isEmpty {
            videoId = vid
        }

        if tabUrl.contains("youtube.com") || tabUrl.contains("music.youtube.com") {
            let ytInfo = videoId.isEmpty ? nil : fetchYouTubeOEmbedIfNeeded(videoId: videoId)
            let effectiveRawTitle = (ytInfo?.title.isEmpty == false) ? ytInfo!.title : tabTitle
            let effectiveChannel = ytInfo?.author ?? ""

            candidates = MetadataCleaner.parseBrowserMedia(rawTitle: effectiveRawTitle, rawChannel: effectiveChannel)
            if effectiveRawTitle != tabTitle {
                for extra in MetadataCleaner.parseBrowserMedia(rawTitle: tabTitle, rawChannel: effectiveChannel) {
                    if !candidates.contains(where: { $0.artist == extra.artist && $0.title == extra.title }) {
                        candidates.append(extra)
                    }
                }
            }
            if let best = candidates.first {
                cleanArtist = best.artist
                cleanTitle = best.title
            } else {
                (cleanTitle, cleanArtist) = Self.cleanWebMetadata(rawTitle: effectiveRawTitle, rawArtist: effectiveChannel, appId: bundleId, url: tabUrl)
            }
        } else {
            (cleanTitle, cleanArtist) = Self.cleanWebMetadata(rawTitle: tabTitle, rawArtist: "", appId: bundleId, url: tabUrl)
            if !cleanTitle.isEmpty {
                candidates = [(cleanArtist, cleanTitle)]
            }
        }
        guard !cleanTitle.isEmpty else { return nil }

        var hasRealClock = false
        var browserPos: TimeInterval = 0
        var browserDur: TimeInterval = 0
        var browserPlaying = true
        let jsParts = jsTelemetry.components(separatedBy: "|")
        if jsParts.count == 3, let cur = Double(jsParts[1]), let dur = Double(jsParts[2]), dur > 0 {
            hasRealClock = true
            browserPlaying = jsParts[0] == "1"
            browserPos = cur
            browserDur = dur
        } else {
            let identity = "\(cleanTitle)|\(cleanArtist)|\(tabUrl)"
            if identity != lastBrowserTrackIdentity {
                lastBrowserTrackIdentity = identity
                browserStartUptime = capturedAt
            }
            browserPos = max(0.0, capturedAt - browserStartUptime)
        }

        let artUrl = videoId.isEmpty ? "" : "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"

        return MediaSnapshot(
            bundleId: bundleId,
            title: cleanTitle,
            artist: cleanArtist,
            album: "",
            duration: browserDur,
            position: browserPos,
            isPlaying: browserPlaying,
            artworkUrl: artUrl,
            score: browserPlaying ? 155 : 90,
            isBrowser: true,
            hasRealClock: hasRealClock,
            capturedAt: capturedAt,
            lookupCandidates: candidates
        )
    }

    private func applySnapshot(_ snapshot: MediaSnapshot?, forceTrackRefresh: Bool) {
        guard let snap = snapshot, !snap.title.isEmpty else {
            var hadTrack = false
            lock.lock()
            hadTrack = currentTrack.isValid || _isPlaying
            if hadTrack {
                currentTrack = TrackInfo()
                _isPlaying = false
                basePosition = 0
                lastReportedRawPosition = 0
                trackDuration = 0
                activeBundleId = ""
            }
            lock.unlock()

            if hadTrack || forceTrackRefresh {
                let emptyTrack = TrackInfo()
                DispatchQueue.main.async { [weak self] in
                    self?.onPlaybackStateChanged?(false)
                    self?.onTrackChanged?(emptyTrack)
                }
            }
            return
        }

        let (cleanedTitle, cleanedArtist) = snap.isBrowser
            ? (snap.title, snap.artist)
            : Self.cleanWebMetadata(rawTitle: snap.title, rawArtist: snap.artist, appId: snap.bundleId, url: "")

        let now = snap.capturedAt
        var trackChanged = false
        var playbackChanged = false
        var timelineResynced = false
        var trackToEmit: TrackInfo?

        lock.lock()
        activeBundleId = snap.bundleId
        let sameTrack = (currentTrack.title == cleanedTitle &&
                         currentTrack.artist == cleanedArtist &&
                         currentTrack.sourceAppId == snap.bundleId)

        if !sameTrack || forceTrackRefresh {
            trackChanged = true
            let t = TrackInfo()
            t.title = cleanedTitle
            t.artist = cleanedArtist
            t.album = snap.album
            t.duration = snap.duration
            t.isPlaying = snap.isPlaying
            t.sourceAppId = snap.bundleId
            t.artworkUrl = snap.artworkUrl
            t.lookupCandidates = snap.lookupCandidates
            if !snap.artworkUrl.isEmpty, let cachedImg = artworkCache[snap.artworkUrl] {
                t.thumbnail = cachedImg
            }
            currentTrack = t
            trackDuration = snap.duration
            basePosition = snap.position
            baseMonotonicTime = now
            lastReportedRawPosition = snap.position
            lastReportedTimestamp = now
            trackToEmit = t
        } else {
            if snap.duration > 0 && abs(snap.duration - trackDuration) > 0.5 {
                trackDuration = snap.duration
                currentTrack.duration = snap.duration
            }
        }

        if _isPlaying != snap.isPlaying || forceTrackRefresh {
            playbackChanged = true
            _isPlaying = snap.isPlaying
            currentTrack.isPlaying = snap.isPlaying
            basePosition = snap.position
            baseMonotonicTime = now
            lastReportedRawPosition = snap.position
            lastReportedTimestamp = now
        } else if snap.hasRealClock {
            let currentInterp = currentPositionLocked(now: now)
            if !(_isPlaying && snap.position == 0 && currentInterp > 2.0) {
                lastMeasuredDriftMs = (snap.position - currentInterp) * 1000.0
                let drift = abs(snap.position - currentInterp)
                if drift > 0.14 || (!_isPlaying && abs(snap.position - lastReportedRawPosition) > 0.05) {
                    basePosition = snap.position
                    baseMonotonicTime = now
                    lastReportedRawPosition = snap.position
                    lastReportedTimestamp = now
                    if drift > 0.28 || !_isPlaying {
                        timelineResynced = true
                    }
                }
            }
        }
        lock.unlock()

        if trackChanged, let t = trackToEmit {
            DispatchQueue.main.async { [weak self] in
                self?.onTrackChanged?(t)
            }
            loadArtworkIfNeeded(for: t, snapshot: snap)
        }

        if playbackChanged {
            let playing = snap.isPlaying
            DispatchQueue.main.async { [weak self] in
                self?.onPlaybackStateChanged?(playing)
            }
        }

        if timelineResynced && !trackChanged {
            let pos = snap.position
            DispatchQueue.main.async { [weak self] in
                self?.onTimelineResynced?(pos)
            }
        }
    }

    private func currentPositionLocked(now: TimeInterval) -> TimeInterval {
        if !_isPlaying || playbackRate <= 0 {
            return lastReportedRawPosition > 0 ? lastReportedRawPosition : basePosition
        }
        let elapsed = max(0.0, now - baseMonotonicTime)
        return Self.extrapolatePosition(
            basePosition: basePosition,
            elapsedSec: elapsed,
            playbackRate: playbackRate,
            duration: trackDuration,
            isPlaying: true
        )
    }

    private func fetchYouTubeOEmbedIfNeeded(videoId: String) -> (title: String, author: String)? {
        lock.lock()
        let cached = ytMetadataCache[videoId]
        lock.unlock()
        if let cached { return cached }

        guard let url = URL(string: "https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=\(videoId)&format=json") else {
            return nil
        }
        var req = URLRequest(url: url, timeoutInterval: 1.5)
        req.setValue("LyricalWidget/2.5", forHTTPHeaderField: "User-Agent")

        let sem = DispatchSemaphore(value: 0)
        var fetched: (title: String, author: String)?
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            defer { sem.signal() }
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            let t = (obj["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let a = (obj["author_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty || !a.isEmpty {
                fetched = (t, a)
            }
        }.resume()
        _ = sem.wait(timeout: .now() + 1.6)

        if let fetched {
            lock.lock()
            if ytMetadataCache.count > 40 { ytMetadataCache.removeAll() }
            ytMetadataCache[videoId] = fetched
            lock.unlock()
        }
        return fetched
    }

    private func loadArtworkIfNeeded(for track: TrackInfo, snapshot: MediaSnapshot) {
        if !snapshot.artworkUrl.isEmpty, let url = URL(string: snapshot.artworkUrl) {
            lock.lock()
            let cached = artworkCache[snapshot.artworkUrl]
            lock.unlock()
            if cached != nil { return }

            URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                guard let self = self, let data = data, let img = NSImage(data: data) else { return }
                self.lock.lock()
                if self.artworkCache.count > 40 { self.artworkCache.removeAll() }
                self.artworkCache[snapshot.artworkUrl] = img
                let stillCurrent = (self.currentTrack.title == track.title && self.currentTrack.artist == track.artist)
                if stillCurrent {
                    self.currentTrack.thumbnail = img
                }
                let updatedTrack = self.currentTrack
                self.lock.unlock()

                if stillCurrent {
                    DispatchQueue.main.async {
                        self.onArtworkUpdated?(updatedTrack)
                    }
                }
            }.resume()
        } else if snapshot.bundleId == "com.apple.Music" {
            scriptQueue.async { [weak self] in
                guard let self = self else { return }
                let src = """
                tell application id "com.apple.Music"
                    if (count of artworks of current track) > 0 then
                        return raw data of artwork 1 of current track
                    end if
                end tell
                """
                if let data = self.runAppleScriptData(src, bundleId: "com.apple.Music"),
                   let img = NSImage(data: data) {
                    self.lock.lock()
                    let stillCurrent = (self.currentTrack.title == track.title && self.currentTrack.artist == track.artist)
                    if stillCurrent {
                        self.currentTrack.thumbnail = img
                    }
                    let updatedTrack = self.currentTrack
                    self.lock.unlock()
                    if stillCurrent {
                        DispatchQueue.main.async {
                            self.onArtworkUpdated?(updatedTrack)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Media Controls

    func trySkipPrevious() {
        lock.lock()
        let bundle = activeBundleId
        lock.unlock()

        scriptQueue.async { [weak self] in
            if bundle == "com.spotify.client" {
                _ = self?.runAppleScript("tell application id \"com.spotify.client\" to previous track", bundleId: bundle)
            } else if bundle == "com.apple.Music" {
                _ = self?.runAppleScript("tell application id \"com.apple.Music\" to previous track", bundleId: bundle)
            } else {
                Self.postMediaKey(Self.NX_KEYTYPE_PREVIOUS)
            }
        }
    }

    func tryTogglePlayPause() {
        lock.lock()
        let bundle = activeBundleId
        lock.unlock()

        scriptQueue.async { [weak self] in
            if bundle == "com.spotify.client" {
                _ = self?.runAppleScript("tell application id \"com.spotify.client\" to playpause", bundleId: bundle)
            } else if bundle == "com.apple.Music" {
                _ = self?.runAppleScript("tell application id \"com.apple.Music\" to playpause", bundleId: bundle)
            } else {
                Self.postMediaKey(Self.NX_KEYTYPE_PLAY)
            }
        }
    }

    func trySkipNext() {
        lock.lock()
        let bundle = activeBundleId
        lock.unlock()

        scriptQueue.async { [weak self] in
            if bundle == "com.spotify.client" {
                _ = self?.runAppleScript("tell application id \"com.spotify.client\" to next track", bundleId: bundle)
            } else if bundle == "com.apple.Music" {
                _ = self?.runAppleScript("tell application id \"com.apple.Music\" to next track", bundleId: bundle)
            } else {
                Self.postMediaKey(Self.NX_KEYTYPE_NEXT)
            }
        }
    }

    func trySeek(to position: TimeInterval) {
        let clamped = max(0.0, position)
        lock.lock()
        let bundle = activeBundleId
        lock.unlock()

        scriptQueue.async { [weak self] in
            if bundle == "com.spotify.client" {
                _ = self?.runAppleScript("tell application id \"com.spotify.client\" to set player position to \(clamped)", bundleId: bundle)
            } else if bundle == "com.apple.Music" {
                _ = self?.runAppleScript("tell application id \"com.apple.Music\" to set player position to \(clamped)", bundleId: bundle)
            }

            self?.lock.lock()
            self?.basePosition = clamped
            self?.baseMonotonicTime = ProcessInfo.processInfo.systemUptime
            self?.lastReportedRawPosition = clamped
            self?.lock.unlock()

            DispatchQueue.main.async {
                self?.onTimelineResynced?(clamped)
            }
        }
    }

    private static let NX_KEYTYPE_PLAY: Int32 = 16
    private static let NX_KEYTYPE_NEXT: Int32 = 17
    private static let NX_KEYTYPE_PREVIOUS: Int32 = 18

    private static func postMediaKey(_ key: Int32) {
        func send(down: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((key << 16) | ((down ? 0xA : 0xB) << 8))
            if let ev = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            )?.cgEvent {
                ev.post(tap: .cghidEventTap)
            }
        }
        send(down: true)
        send(down: false)
    }

    static func cleanWebMetadata(rawTitle: String, rawArtist: String, appId: String, url: String) -> (String, String) {
        var title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        var artist = rawArtist.trimmingCharacters(in: .whitespacesAndNewlines)

        let suffixes = [
            #"\s*[-•|]\s*Spotify(\s+Free)?\s*$"#,
            #"\s*[-•|]\s*YouTube Music\s*$"#,
            #"\s*[-•|]\s*YouTube\s*$"#,
            #"\s*[-•|]\s*SoundCloud\s*$"#,
            #"\s*[-•|]\s*Apple Music\s*$"#
        ]
        for pattern in suffixes {
            if let rx = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let r1 = NSRange(title.startIndex..<title.endIndex, in: title)
                title = rx.stringByReplacingMatches(in: title, options: [], range: r1, withTemplate: "").trimmingCharacters(in: .whitespaces)
                let r2 = NSRange(artist.startIndex..<artist.endIndex, in: artist)
                artist = rx.stringByReplacingMatches(in: artist, options: [], range: r2, withTemplate: "").trimmingCharacters(in: .whitespaces)
            }
        }

        if artist.isEmpty || artist.caseInsensitiveCompare("Spotify") == .orderedSame {
            let delimiters = [" • ", " - ", " – ", " — "]
            for delim in delimiters {
                if let range = title.range(of: delim), range.lowerBound > title.startIndex {
                    let p1 = String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                    let p2 = String(title[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                    if !p1.isEmpty && !p2.isEmpty {
                        if url.contains("youtube.com") || url.contains("soundcloud.com") {
                            artist = p1
                            title = p2
                        } else {
                            title = p1
                            artist = p2
                        }
                        break
                    }
                }
            }
        }

        return (title, artist)
    }

    func dispose() {
        lock.lock()
        if isDisposed {
            lock.unlock()
            return
        }
        isDisposed = true
        lock.unlock()

        pollingTimer?.cancel()
        pollingTimer = nil

        let dnc = DistributedNotificationCenter.default()
        for obs in distributedObservers {
            dnc.removeObserver(obs)
        }
        distributedObservers.removeAll()
    }

    deinit {
        dispose()
    }
}
