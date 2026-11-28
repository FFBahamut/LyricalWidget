import Foundation
import CryptoKit

final class LyricsWaterfallService: @unchecked Sendable {
    private let session: URLSession
    private let l1Lock = NSLock()
    private var l1Order: [String] = []
    private var l1Map: [String: LrcDocument] = [:]
    private let l1Capacity = 50
    private var refetchKeys: Set<String> = []
    private var inFlightTasks: [String: Task<LrcDocument, Never>] = [:]

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 7.0
        config.timeoutIntervalForResource = 10.0
        config.httpAdditionalHeaders = [
            "User-Agent": "LyricalWidget/2.5 (macOS; native lyrics overlay)"
        ]
        self.session = URLSession(configuration: config)

        Task.detached(priority: .utility) {
            Self.purgePoisonedDiskCache()
            Self.cleanDiskCache()
        }
    }

    func requestRefetch(for track: TrackInfo) {
        guard track.isValid else { return }
        l1Lock.lock()
        refetchKeys.insert(track.cacheKey)
        l1Lock.unlock()
    }

    private func isRefetchPending(_ cacheKey: String) -> Bool {
        l1Lock.lock()
        defer { l1Lock.unlock() }
        return refetchKeys.contains(cacheKey)
    }

    private func completeRefetch(_ cacheKey: String) {
        l1Lock.lock()
        refetchKeys.remove(cacheKey)
        l1Lock.unlock()
    }

    func getLyrics(
        for track: TrackInfo,
        onUpgradeAvailable: (@Sendable (LrcDocument) -> Void)? = nil
    ) async -> LrcDocument {
        guard track.isValid else { return .empty() }

        let cacheKey = track.cacheKey
        let refetch = isRefetchPending(cacheKey)
        var refetchFallback: LrcDocument?

        // 1. Check L1 In-Memory LRU Cache
        if let l1Doc = getFromL1Cache(key: cacheKey), l1Doc.hasSyncedLyrics {
            let path = Self.cacheFileURL(for: track)
            if FileManager.default.fileExists(atPath: path.path) {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path.path)
            }
            if !refetch { return l1Doc }
            refetchFallback = l1Doc
        }

        let cacheFileURL = Self.cacheFileURL(for: track)

        // 2. Check L2 Disk Cache
        if FileManager.default.fileExists(atPath: cacheFileURL.path) {
            do {
                let data = try Data(contentsOf: cacheFileURL)
                if let rawStr = String(data: data, encoding: .utf8), Self.isPoisonedGibberish(rawStr) {
                    try? FileManager.default.removeItem(at: cacheFileURL)
                } else {
                    let cachedDoc = try JSONDecoder().decode(LrcDocument.self, from: data)
                    if cachedDoc.hasSyncedLyrics && !Self.isPoisonedGibberish(cachedDoc) {
                        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: cacheFileURL.path)
                        if !refetch {
                            addToL1Cache(key: cacheKey, doc: cachedDoc)
                            return cachedDoc
                        }
                        refetchFallback = cachedDoc
                    }
                }
            } catch {
                // Ignore corrupted cache file
            }
        }

        if Task.isCancelled { return .empty() }

        if !refetch {
            let existing: Task<LrcDocument, Never>? = l1Lock.withLock { inFlightTasks[cacheKey] }
            if let existing {
                return await existing.value
            }
        }

        let sharedFetchTask = Task<LrcDocument, Never> { [weak self] in
            guard let self else { return .empty() }
            return await self.performFetchWaterfall(
                for: track,
                cacheKey: cacheKey,
                cacheFileURL: cacheFileURL,
                refetchFallback: refetchFallback,
                onUpgradeAvailable: onUpgradeAvailable
            )
        }
        l1Lock.withLock {
            inFlightTasks[cacheKey] = sharedFetchTask
        }
        defer {
            l1Lock.withLock {
                if inFlightTasks[cacheKey] == sharedFetchTask {
                    inFlightTasks.removeValue(forKey: cacheKey)
                }
            }
        }

        return await withTaskCancellationHandler {
            await sharedFetchTask.value
        } onCancel: {
            sharedFetchTask.cancel()
        }
    }

    private func performFetchWaterfall(
        for track: TrackInfo,
        cacheKey: String,
        cacheFileURL: URL,
        refetchFallback: LrcDocument?,
        onUpgradeAvailable: (@Sendable (LrcDocument) -> Void)?
    ) async -> LrcDocument {
        let durationSec = Int(track.duration)
        let cleanTitle = MetadataCleaner.cleanTitle(track.title)
        let cleanArtist = MetadataCleaner.cleanArtist(track.artist)
        let isBrowser = track.isBrowserSource

        // 3. Race LRCLIB and NetEase; return the first synced hit quickly (250ms grace for word-sync),
        // then listen in the background for a word-sync upgrade so UI never stalls 5s waiting on NetEase.
        enum RaceEvent: Sendable {
            case lrclib(LrcDocument?)
            case netease(LrcDocument?)
        }

        let (stream, continuation) = AsyncStream<RaceEvent>.makeStream()
        let sendLrc = Task<LrcDocument?, Never> { [self] in
            let doc = await self.runWithTimeout(seconds: 5.5) {
                if isBrowser {
                    return await self.fetchFirstCandidate(track: track) { title, artist in
                        await self.fetchFromLrcLib(track: track, cleanTitle: title, cleanArtist: artist, durationSec: durationSec)
                    }
                }
                return await self.fetchFromLrcLib(track: track, cleanTitle: cleanTitle, cleanArtist: cleanArtist, durationSec: durationSec)
            }
            continuation.yield(.lrclib(doc))
            return doc
        }
        let neteaseTask = Task<LrcDocument?, Never> { [self] in
            let doc = await self.runWithTimeout(seconds: 5.5) {
                if isBrowser {
                    return await self.fetchFirstCandidate(track: track) { title, artist in
                        await self.fetchFromNetEase(cleanTitle: title, cleanArtist: artist, duration: track.duration, verifyNames: true)
                    }
                }
                return await self.fetchFromNetEase(cleanTitle: cleanTitle, cleanArtist: cleanArtist, duration: track.duration, verifyNames: true)
            }
            continuation.yield(.netease(doc))
            return doc
        }
        let lrcTask = sendLrc

        var winner: LrcDocument?
        var winnerSource: String = ""
        var remainingNeteasePending = true
        var remainingLrcPending = true
        var finishedCount = 0

        for await ev in stream {
            finishedCount += 1
            switch ev {
            case .netease(let doc):
                remainingNeteasePending = false
                if let d = doc, d.hasSyncedLyrics && !Self.isPoisonedGibberish(d) {
                    if winner == nil || d.hasWordSync {
                        winner = d
                        winnerSource = "netease"
                    }
                }
            case .lrclib(let doc):
                remainingLrcPending = false
                if let d = doc, d.hasSyncedLyrics && !Self.isPoisonedGibberish(d) {
                    if winner == nil {
                        winner = d
                        winnerSource = "lrclib"
                    }
                }
            }
            if winner != nil || finishedCount >= 2 || Task.isCancelled {
                break
            }
        }
        continuation.finish()

        if Task.isCancelled {
            lrcTask.cancel()
            neteaseTask.cancel()
            return .empty()
        }

        // If LRCLIB won first without word-sync and NetEase is still running, give NetEase 250ms grace.
        if let cur = winner, !cur.hasWordSync, remainingNeteasePending {
            enum GraceEvent {
                case netease(LrcDocument?)
                case timeout
            }
            let graceRes = await withTaskGroup(of: GraceEvent.self) { g in
                g.addTask { .netease(await neteaseTask.value) }
                g.addTask {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    return .timeout
                }
                let first = await g.next() ?? .timeout
                g.cancelAll()
                return first
            }
            if case .netease(let nd) = graceRes {
                remainingNeteasePending = false
                if let nd, nd.hasSyncedLyrics && nd.hasWordSync && !Self.isPoisonedGibberish(nd) {
                    winner = nd
                    winnerSource = "netease"
                }
            }
        }

        if Task.isCancelled {
            lrcTask.cancel()
            neteaseTask.cancel()
            return .empty()
        }

        if let w = winner {
            if let fallback = refetchFallback {
                w.userOffsetMs = fallback.userOffsetMs
            }
            completeRefetch(cacheKey)
            addToL1Cache(key: cacheKey, doc: w)
            await Self.saveToCache(url: cacheFileURL, doc: w)

            if !w.hasWordSync, remainingNeteasePending, let upgradeCb = onUpgradeAvailable {
                let savedUserOffset = w.userOffsetMs
                Task.detached(priority: .utility) { [weak self] in
                    guard let self else { return }
                    enum UpgradeEvent {
                        case candidate(LrcDocument?)
                        case timeout
                    }
                    let ev = await withTaskGroup(of: UpgradeEvent.self) { g in
                        g.addTask { .candidate(await neteaseTask.value) }
                        g.addTask {
                            try? await Task.sleep(nanoseconds: 3_000_000_000)
                            return .timeout
                        }
                        let res = await g.next() ?? .timeout
                        g.cancelAll()
                        return res
                    }
                    if case .candidate(let cand) = ev,
                       let cand,
                       cand.hasSyncedLyrics,
                       cand.hasWordSync,
                       !Self.isPoisonedGibberish(cand) {
                        cand.userOffsetMs = savedUserOffset
                        self.addToL1Cache(key: cacheKey, doc: cand)
                        await Self.saveToCache(url: cacheFileURL, doc: cand)
                        upgradeCb(cand)
                    } else {
                        neteaseTask.cancel()
                    }
                }
            } else {
                if remainingLrcPending && winnerSource == "netease" { lrcTask.cancel() }
                if remainingNeteasePending && w.hasWordSync { neteaseTask.cancel() }
            }
            return w
        }

        lrcTask.cancel()
        neteaseTask.cancel()
        completeRefetch(cacheKey)

        if let fallback = refetchFallback {
            addToL1Cache(key: cacheKey, doc: fallback)
            return fallback
        }
        return .empty(isInstrumental: false, isNotFound: true, provider: "None")
    }

    private func fetchFirstCandidate(
        track: TrackInfo,
        fetch: @Sendable (String, String) async -> LrcDocument?
    ) async -> LrcDocument? {
        var titleOnlyFallbacks: [String] = []
        for (artist, title) in track.lookupCandidates {
            if Task.isCancelled { return nil }
            let cleanTitle = MetadataCleaner.cleanTitle(title)
            let cleanArtist = MetadataCleaner.cleanArtist(artist)
            if cleanTitle.isEmpty { continue }
            if cleanArtist.isEmpty {
                if !titleOnlyFallbacks.contains(cleanTitle) {
                    titleOnlyFallbacks.append(cleanTitle)
                }
                continue
            }
            if let doc = await fetch(cleanTitle, cleanArtist), doc.hasSyncedLyrics {
                return doc
            }
        }
        for title in titleOnlyFallbacks {
            if Task.isCancelled { return nil }
            if let doc = await fetch(title, ""), doc.hasSyncedLyrics {
                return doc
            }
        }
        return nil
    }

    private func runWithTimeout<T: Sendable>(seconds: Double, operation: @escaping @Sendable () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask {
                await operation()
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func getFromL1Cache(key: String) -> LrcDocument? {
        l1Lock.lock()
        defer { l1Lock.unlock() }
        guard let doc = l1Map[key] else { return nil }
        if let idx = l1Order.firstIndex(of: key) {
            l1Order.remove(at: idx)
            l1Order.insert(key, at: 0)
        }
        return doc
    }

    private func addToL1Cache(key: String, doc: LrcDocument) {
        guard doc.hasSyncedLyrics else { return }
        l1Lock.lock()
        defer { l1Lock.unlock() }
        if let idx = l1Order.firstIndex(of: key) {
            l1Order.remove(at: idx)
        } else if l1Order.count >= l1Capacity, let last = l1Order.popLast() {
            l1Map.removeValue(forKey: last)
        }
        l1Order.insert(key, at: 0)
        l1Map[key] = doc
    }

    func updateCachedUserOffset(for track: TrackInfo, userOffsetMs: Int) {
        guard track.isValid else { return }
        let url = Self.cacheFileURL(for: track)
        Task.detached(priority: .utility) { [weak self] in
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            do {
                let data = try Data(contentsOf: url)
                let doc = try JSONDecoder().decode(LrcDocument.self, from: data)
                doc.userOffsetMs = userOffsetMs
                self?.addToL1Cache(key: track.cacheKey, doc: doc)
                await Self.saveToCache(url: url, doc: doc)
            } catch {}
        }
    }

    // MARK: - LRCLIB Provider

    private func fetchFromLrcLib(track: TrackInfo, cleanTitle: String, cleanArtist: String, durationSec: Int) async -> LrcDocument? {
        var comps = URLComponents(string: "https://lrclib.net/api/get")!
        var items = [
            URLQueryItem(name: "track_name", value: cleanTitle),
            URLQueryItem(name: "artist_name", value: cleanArtist)
        ]
        if !track.album.trimmingCharacters(in: .whitespaces).isEmpty {
            items.append(URLQueryItem(name: "album_name", value: track.album))
        }
        if durationSec > 0 {
            items.append(URLQueryItem(name: "duration", value: String(durationSec)))
        }
        comps.queryItems = items

        if let url = comps.url, let directDoc = await queryLrcLibEndpoint(url), directDoc.hasSyncedLyrics {
            return directDoc
        }

        if !track.album.trimmingCharacters(in: .whitespaces).isEmpty {
            var simpleComps = URLComponents(string: "https://lrclib.net/api/get")!
            var simpleItems = [
                URLQueryItem(name: "track_name", value: cleanTitle),
                URLQueryItem(name: "artist_name", value: cleanArtist)
            ]
            if durationSec > 0 {
                simpleItems.append(URLQueryItem(name: "duration", value: String(durationSec)))
            }
            simpleComps.queryItems = simpleItems
            if let url = simpleComps.url, let simpleDoc = await queryLrcLibEndpoint(url), simpleDoc.hasSyncedLyrics {
                return simpleDoc
            }
        }

        let searchQ = "\(cleanArtist) \(cleanTitle)".trimmingCharacters(in: .whitespaces)
        var searchComps = URLComponents(string: "https://lrclib.net/api/search")!
        searchComps.queryItems = [URLQueryItem(name: "q", value: searchQ)]
        if let searchUrl = searchComps.url {
            let fuzzyDoc = track.isBrowserSource
                ? await queryLrcLibFuzzySearch(searchUrl, targetDurationSec: durationSec, requiredTitle: cleanTitle, requiredArtist: cleanArtist.isEmpty ? nil : cleanArtist)
                : await queryLrcLibFuzzySearch(searchUrl, targetDurationSec: durationSec, requiredTitle: cleanTitle, requiredArtist: cleanArtist.isEmpty ? nil : cleanArtist)
            if let fuzzyDoc, fuzzyDoc.hasSyncedLyrics {
                return fuzzyDoc
            }
        }

        return nil
    }

    private func queryLrcLibEndpoint(_ url: URL) async -> LrcDocument? {
        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

            let instrumental = obj["instrumental"] as? Bool ?? false
            if instrumental {
                return .empty(isInstrumental: true, provider: "LRCLIB")
            }

            if let synced = obj["syncedLyrics"] as? String, !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let lines = LrcParser.parse(synced)
                if !lines.isEmpty {
                    let plain = obj["plainLyrics"] as? String ?? ""
                    return LrcDocument(provider: "LRCLIB", lines: lines, plainLyrics: plain)
                }
            }
        } catch {}
        return nil
    }

    private func queryLrcLibFuzzySearch(
        _ url: URL,
        targetDurationSec: Int,
        requiredTitle: String? = nil,
        requiredArtist: String? = nil
    ) async -> LrcDocument? {
        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            guard let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }

            var bestItem: [String: Any]?
            var bestDiff = Double.greatestFiniteMagnitude
            var firstSynced: [String: Any]?

            for item in arr {
                guard let synced = item["syncedLyrics"] as? String,
                      !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

                if let reqTitle = requiredTitle {
                    let itemTitle = item["trackName"] as? String ?? ""
                    let itemArtist = item["artistName"] as? String ?? ""
                    let itemDur = item["duration"] as? Double ?? 0.0
                    if !MetadataCleaner.namesMatch(MetadataCleaner.cleanTitle(itemTitle), reqTitle) {
                        continue
                    }
                    if let reqArtist = requiredArtist, !reqArtist.isEmpty,
                       !Self.artistMatches(itemArtist, reqArtist) {
                        continue
                    }
                    if targetDurationSec > 0 && abs(itemDur - Double(targetDurationSec)) > 30.0 {
                        continue
                    }
                }

                if firstSynced == nil { firstSynced = item }

                let dur = item["duration"] as? Double ?? 0.0
                let diff = targetDurationSec > 0 ? abs(dur - Double(targetDurationSec)) : 0.0
                if diff < bestDiff {
                    bestDiff = diff
                    bestItem = item
                    if diff <= 1.0 { break }
                }
            }

            let chosen = (bestDiff <= 12.0 && bestItem != nil) ? bestItem : firstSynced
            if let chosen = chosen, let synced = chosen["syncedLyrics"] as? String {
                let lines = LrcParser.parse(synced)
                if !lines.isEmpty {
                    let plain = chosen["plainLyrics"] as? String ?? ""
                    return LrcDocument(provider: "LRCLIB", lines: lines, plainLyrics: plain)
                }
            }
        } catch {}
        return nil
    }

    private static func artistMatches(_ candidate: String, _ required: String) -> Bool {
        MetadataCleaner.namesMatch(candidate, required) ||
        MetadataCleaner.namesMatch(MetadataCleaner.cleanArtist(candidate), required)
    }

    // MARK: - NetEase Provider

    private static func netEaseSongMatches(_ song: [String: Any], title: String, artist: String) -> Bool {
        let songName = song["name"] as? String ?? ""
        guard MetadataCleaner.namesMatch(MetadataCleaner.cleanTitle(songName), title) else { return false }
        if artist.trimmingCharacters(in: .whitespaces).isEmpty {
            return true
        }
        guard let artists = song["artists"] as? [[String: Any]] else { return false }
        for a in artists {
            if let name = a["name"] as? String, artistMatches(name, artist) {
                return true
            }
        }
        return false
    }

    private func fetchFromNetEase(cleanTitle: String, cleanArtist: String, duration: TimeInterval, verifyNames: Bool = false) async -> LrcDocument? {
        do {
            let searchWord = "\(cleanTitle) \(cleanArtist)".trimmingCharacters(in: .whitespaces)
            var searchComps = URLComponents(string: "https://music.163.com/api/search/get")!
            searchComps.queryItems = [
                URLQueryItem(name: "s", value: searchWord),
                URLQueryItem(name: "type", value: "1"),
                URLQueryItem(name: "limit", value: "5")
            ]
            guard let searchURL = searchComps.url else { return nil }

            var searchReq = URLRequest(url: searchURL)
            searchReq.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent")

            let (searchData, searchResp) = try await session.data(for: searchReq)
            guard let http = searchResp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            guard let root = try JSONSerialization.jsonObject(with: searchData) as? [String: Any],
                  let result = root["result"] as? [String: Any],
                  let songs = result["songs"] as? [[String: Any]] else { return nil }

            let targetDurMs = Int64(duration * 1000.0)
            var selectedId: Int64 = 0
            var minDiffSec = 9999.0

            for song in songs {
                if verifyNames && !Self.netEaseSongMatches(song, title: cleanTitle, artist: cleanArtist) { continue }
                guard let id = song["id"] as? Int64 ?? (song["id"] as? Int).map(Int64.init) else { continue }
                let songDurMs = song["duration"] as? Int64 ?? (song["duration"] as? Int).map(Int64.init) ?? 0
                let diffSec = targetDurMs > 0 ? abs(Double(songDurMs - targetDurMs) / 1000.0) : 0.0
                if targetDurMs > 0 && diffSec > 12.0 { continue }

                if diffSec < minDiffSec {
                    minDiffSec = diffSec
                    selectedId = id
                    if diffSec <= 1.5 { break }
                }
            }

            guard selectedId > 0,
                  let lyricURL = URL(string: "https://music.163.com/api/song/lyric?id=\(selectedId)&lv=1&kv=1&tv=-1&yv=1&rv=1") else {
                return nil
            }

            var lyricReq = URLRequest(url: lyricURL)
            lyricReq.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent")

            let (lyricData, lyricResp) = try await session.data(for: lyricReq)
            guard let lHttp = lyricResp as? HTTPURLResponse, (200..<300).contains(lHttp.statusCode) else { return nil }
            guard let lyricObj = try JSONSerialization.jsonObject(with: lyricData) as? [String: Any] else { return nil }

            let subLrc = ((lyricObj["romalrc"] as? [String: Any])?["lyric"] as? String)
                ?? ((lyricObj["rlyric"] as? [String: Any])?["lyric"] as? String)
                ?? ((lyricObj["tlyric"] as? [String: Any])?["lyric"] as? String)

            if let yrcObj = lyricObj["yrc"] as? [String: Any],
               let rawYrc = yrcObj["lyric"] as? String,
               !rawYrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let yrcLines = Self.parseNetEaseYrc(rawYrc)
                if !yrcLines.isEmpty {
                    Self.mergeSubLines(mainLines: yrcLines, subLrc: subLrc)
                    return LrcDocument(provider: "NetEase YRC", lines: yrcLines)
                }
            }

            if let lrcObj = lyricObj["lrc"] as? [String: Any],
               let rawLrc = lrcObj["lyric"] as? String,
               !rawLrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let lines = LrcParser.parse(rawLrc)
                if !lines.isEmpty {
                    Self.mergeSubLines(mainLines: lines, subLrc: subLrc)
                    return LrcDocument(provider: "NetEase", lines: lines)
                }
            }
        } catch {}
        return nil
    }

    private static let yrcLineRegex = try! NSRegularExpression(pattern: #"^\[(\d+),(\d+)\](.*)$"#, options: [])
    private static let yrcWordRegex = try! NSRegularExpression(pattern: #"\((\d+),(\d+),\d+\)([^\(]+)"#, options: [])

    private static func parseNetEaseYrc(_ yrcContent: String) -> [LyricLine] {
        var result: [LyricLine] = []
        let rawLines = yrcContent.components(separatedBy: .newlines)

        for raw in rawLines {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            let nsTrimmed = trimmed as NSString
            let fullRange = NSRange(location: 0, length: nsTrimmed.length)
            guard let match = yrcLineRegex.firstMatch(in: trimmed, options: [], range: fullRange),
                  match.numberOfRanges >= 4 else { continue }

            let startStr = nsTrimmed.substring(with: match.range(at: 1))
            let durStr = nsTrimmed.substring(with: match.range(at: 2))
            let content = nsTrimmed.substring(with: match.range(at: 3))

            guard let startMs = Double(startStr), let durMs = Double(durStr) else { continue }

            let nsContent = content as NSString
            let wordMatches = yrcWordRegex.matches(in: content, options: [], range: NSRange(location: 0, length: nsContent.length))

            var words: [LyricWord] = []
            var fullText = ""

            for wm in wordMatches where wm.numberOfRanges >= 4 {
                let wStartStr = nsContent.substring(with: wm.range(at: 1))
                let wDurStr = nsContent.substring(with: wm.range(at: 2))
                let wText = nsContent.substring(with: wm.range(at: 3))
                if let wStartMs = Double(wStartStr), let wDurMs = Double(wDurStr) {
                    fullText += wText
                    words.append(LyricWord(timestamp: wStartMs / 1000.0, duration: wDurMs / 1000.0, text: wText))
                }
            }

            let trimmedFull = fullText.trimmingCharacters(in: .whitespacesAndNewlines)
            let lineText = trimmedFull.isEmpty ? content : trimmedFull
            result.append(LyricLine(
                timestamp: startMs / 1000.0,
                text: lineText,
                duration: durMs / 1000.0,
                words: words.isEmpty ? nil : words
            ))
        }

        return result
    }

    private static func mergeSubLines(mainLines: [LyricLine], subLrc: String?) {
        guard let subLrc = subLrc, !subLrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !mainLines.isEmpty else { return }
        let subLines = LrcParser.parse(subLrc)
        guard !subLines.isEmpty else { return }

        for main in mainLines {
            var bestMatch: LyricLine?
            var minDiff = 1.5
            for sub in subLines {
                let diff = abs(main.timestamp - sub.timestamp)
                if diff < minDiff {
                    minDiff = diff
                    bestMatch = sub
                }
            }
            if let best = bestMatch, !best.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                main.subText = best.text
            }
        }
    }

    // MARK: - Cache Management

    private static func cacheFileURL(for track: TrackInfo) -> URL {
        let rawKey = "\(track.artist)|\(track.title)|\(track.album)|\(Int(track.duration))"
        let digest = SHA256.hash(data: Data(rawKey.utf8))
        let hashHex = digest.map { String(format: "%02x", $0) }.joined().prefix(16)

        let safeArtist = String(sanitizeFileName(track.artist).prefix(20))
        let safeTitle = String(sanitizeFileName(track.title).prefix(20))
        let fileName = "\(safeArtist)_\(safeTitle)_\(hashHex).json"
        return AppPaths.cacheDirectory.appendingPathComponent(fileName)
    }

    private static func saveToCache(url: URL, doc: LrcDocument) async {
        guard !isPoisonedGibberish(doc) else { return }
        do {
            let dir = url.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            let data = try encoder.encode(doc)
            try data.write(to: url, options: .atomic)
        } catch {}
    }

    static func isPoisonedGibberish(_ text: String?) -> Bool {
        guard let text = text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let lower = text.lowercased()
        return lower.contains("wob gopini den") ||
               lower.contains("tefe woxica fero") ||
               lower.contains("gogoh vudob wiya")
    }

    static func isPoisonedGibberish(_ doc: LrcDocument?) -> Bool {
        guard let doc = doc else { return false }
        for line in doc.lines {
            if isPoisonedGibberish(line.text) || isPoisonedGibberish(line.subText) { return true }
            if let words = line.words {
                for w in words where isPoisonedGibberish(w.text) { return true }
            }
        }
        return false
    }

    static func purgePoisonedDiskCache() {
        let dir = AppPaths.cacheDirectory
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "json" {
            if let str = try? String(contentsOf: file, encoding: .utf8), isPoisonedGibberish(str) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    static func cleanDiskCache() {
        let dir = AppPaths.cacheDirectory
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }

        let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
        var remaining: [(url: URL, date: Date)] = []

        for file in files where file.pathExtension == "json" {
            let modDate = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if modDate < cutoff {
                try? FileManager.default.removeItem(at: file)
            } else {
                remaining.append((file, modDate))
            }
        }

        let maxCapacity = 500
        if remaining.count > maxCapacity {
            remaining.sort { $0.date < $1.date }
            let excess = remaining.count - maxCapacity
            for i in 0..<excess {
                try? FileManager.default.removeItem(at: remaining[i].url)
            }
        }
    }

    func clearCache() {
        l1Lock.lock()
        l1Order.removeAll()
        l1Map.removeAll()
        l1Lock.unlock()

        let dir = AppPaths.cacheDirectory
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "json" {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private static func sanitizeFileName(_ input: String) -> String {
        if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "unknown" }
        var out = ""
        for scalar in input.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
            } else if scalar == " " || scalar == "_" || scalar == "-" {
                out.append("_")
            }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return trimmed.isEmpty ? "track" : trimmed
    }
}
