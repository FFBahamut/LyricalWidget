import Foundation

enum MetadataCleaner {
    private static let featRegex = try! NSRegularExpression(
        pattern: #"\s*[\(\[](feat\.|ft\.|featuring).*?[\)\]]"#,
        options: [.caseInsensitive]
    )
    private static let featTrailingRegex = try! NSRegularExpression(
        pattern: #"\s+(feat\.|ft\.|featuring)\s+.*$"#,
        options: [.caseInsensitive]
    )
    private static let remasterRegex = try! NSRegularExpression(
        pattern: #"\s*[\(\[](remastered|remaster|deluxe|bonus|anniversary|expanded).*?[\)\]]"#,
        options: [.caseInsensitive]
    )
    private static let remasterDashRegex = try! NSRegularExpression(
        pattern: #"\s*-\s*(remastered|remaster|deluxe|bonus|anniversary|expanded).*$"#,
        options: [.caseInsensitive]
    )
    private static let videoRegex = try! NSRegularExpression(
        pattern: #"\s*[\(\[](official\s*(music\s*)?video|official\s*audio|visualizer|lyric\s*video|lyrics|audio|4k|hd|hq).*?[\)\]]"#,
        options: [.caseInsensitive]
    )
    private static let videoBracketsRegex = try! NSRegularExpression(
        pattern: #"\s*\[(4k|hd|hq|official\s*video)\]"#,
        options: [.caseInsensitive]
    )
    private static let topicRegex = try! NSRegularExpression(
        pattern: #"\s*[-–—]\s*Topic\s*$"#,
        options: [.caseInsensitive]
    )

    // YouTube / browser titles
    private static let notificationCountRegex = try! NSRegularExpression(
        pattern: #"^\(\d+\+?\)\s+"#,
        options: []
    )
    private static let youTubeSuffixRegex = try! NSRegularExpression(
        pattern: #"\s*[-–—]\s*YouTube(\s+Music)?\s*$"#,
        options: [.caseInsensitive]
    )
    private static let pipeTailRegex = try! NSRegularExpression(
        pattern: #"\s*[|｜].*$"#,
        options: []
    )
    private static let videoTagRegex = try! NSRegularExpression(
        pattern: #"\s*[\(\[【](?=[^\)\]】]*\b(official|lyrics?|letra|m/?v|music\s+video|video\s*clip|visuali[sz]er|audio|video|4k|8k|uhd|hd|hq|1080p|2160p|60\s*fps)\b)[^\)\]】]*[\)\]】]"#,
        options: [.caseInsensitive]
    )
    private static let trailingVideoWordsRegex = try! NSRegularExpression(
        pattern: #"[\s\-–—]+(official\s+(hd\s+|4k\s+)?(music\s+video|lyric\s+video|video|audio|m/?v|visuali[sz]er)|lyric\s+video|music\s+video|m/v)\s*$"#,
        options: [.caseInsensitive]
    )
    private static let dashSplitRegex = try! NSRegularExpression(
        pattern: #"\s+[-–—]\s+"#,
        options: []
    )
    private static let quotedTitleRegex = try! NSRegularExpression(
        pattern: #"^(.+?)\s+['"‘“]([^'"’”]+(?:['’]\w+[^'"’”]*)*)['"’”]$"#,
        options: []
    )
    private static let versionNoteRegex = try! NSRegularExpression(
        pattern: #"^(live|radio\s+edit|acoustic|single\s+version|album\s+version|extended|mono|stereo|demo|instrumental|from\s|\w+\s+remix$|\d{4}\s+(remaster|mix))"#,
        options: [.caseInsensitive]
    )
    private static let vevoRegex = try! NSRegularExpression(
        pattern: #"\s*VEVO$"#,
        options: [.caseInsensitive]
    )

    private static let genericChannels: Set<String> = [
        "youtube", "youtube music", "spotify", "google chrome", "microsoft edge",
        "mozilla firefox", "firefox", "brave", "brave browser", "arc", "safari", "opera", "vivaldi"
    ]

    private static func replacing(_ regex: NSRegularExpression, in input: String, with template: String = "") -> String {
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: template)
    }

    static func cleanYouTubeTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var clean = replacing(notificationCountRegex, in: trimmed)
        clean = replacing(youTubeSuffixRegex, in: clean)
        clean = replacing(pipeTailRegex, in: clean)
        clean = replacing(videoTagRegex, in: clean)
        clean = replacing(trailingVideoWordsRegex, in: clean)
        clean = clean.trimmingCharacters(in: CharacterSet(charactersIn: " -—–"))
        return clean.isEmpty ? trimmed : clean
    }

    static func parseBrowserMedia(rawTitle: String, rawChannel: String) -> [(artist: String, title: String)] {
        let title = cleanYouTubeTitle(rawTitle)
        var channel = rawChannel.trimmingCharacters(in: .whitespacesAndNewlines)
        if genericChannels.contains(channel.lowercased()) { channel = "" }

        let channelRange = NSRange(channel.startIndex..<channel.endIndex, in: channel)
        let isTopicChannel = topicRegex.firstMatch(in: channel, options: [], range: channelRange) != nil
        channel = replacing(topicRegex, in: channel)
        channel = replacing(vevoRegex, in: channel).trimmingCharacters(in: .whitespacesAndNewlines)

        var guesses: [(artist: String, title: String)] = []
        let songTrimSet = CharacterSet(charactersIn: " \"“”")

        func addGuess(_ artist: String, _ song: String) {
            let a = artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let s = song.trimmingCharacters(in: songTrimSet)
            guard !s.isEmpty else { return }
            if !guesses.contains(where: { $0.artist == a && $0.title == s }) {
                guesses.append((a, s))
            }
        }

        if !isTopicChannel {
            let tRange = NSRange(title.startIndex..<title.endIndex, in: title)
            if let dash = dashSplitRegex.firstMatch(in: title, options: [], range: tRange),
               dash.range.location > 0,
               let swiftRange = Range(dash.range, in: title) {
                let left = String(title[..<swiftRange.lowerBound])
                let right = String(title[swiftRange.upperBound...])

                let rightRange = NSRange(right.startIndex..<right.endIndex, in: right)
                let isVersion = versionNoteRegex.firstMatch(in: right, options: [], range: rightRange) != nil
                let isRemaster = remasterDashRegex.firstMatch(in: title, options: [], range: tRange) != nil
                if !isVersion && !isRemaster {
                    if !channel.isEmpty && namesMatch(right, channel) && !namesMatch(left, channel) {
                        addGuess(right, left)
                    } else {
                        addGuess(left, right)
                    }
                }
            } else if let quoted = quotedTitleRegex.firstMatch(in: title, options: [], range: tRange),
                      quoted.numberOfRanges >= 3,
                      let r1 = Range(quoted.range(at: 1), in: title),
                      let r2 = Range(quoted.range(at: 2), in: title) {
                addGuess(String(title[r1]), String(title[r2]))
            }
        }

        addGuess(channel, title)
        return guesses
    }

    static func namesMatch(_ a: String, _ b: String) -> Bool {
        let x = normalizeName(a)
        let y = normalizeName(b)
        if x.isEmpty || y.isEmpty { return false }
        if x == y { return true }

        let (shorter, longer) = x.count <= y.count ? (x, y) : (y, x)
        return shorter.count >= 4 && Double(shorter.count) >= Double(longer.count) * 0.5 && longer.contains(shorter)
    }

    private static func normalizeName(_ value: String) -> String {
        let folded = value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        var out = ""
        out.reserveCapacity(folded.count)
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    static func cleanTitle(_ title: String) -> String {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        var clean = replacing(featRegex, in: title)
        clean = replacing(featTrailingRegex, in: clean)
        clean = replacing(remasterRegex, in: clean)
        clean = replacing(remasterDashRegex, in: clean)
        clean = replacing(videoRegex, in: clean)
        clean = replacing(videoBracketsRegex, in: clean)
        let trimChars = CharacterSet(charactersIn: " -—–()[]\"'")
        return clean.trimmingCharacters(in: trimChars)
    }

    static func cleanArtist(_ artist: String) -> String {
        guard !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        var clean = replacing(topicRegex, in: artist)
        clean = replacing(featRegex, in: clean)
        clean = replacing(featTrailingRegex, in: clean)

        let separators = [",", ";", "/", "&", " feat.", " ft."]
        for sep in separators {
            if let range = clean.range(of: sep, options: .caseInsensitive), range.lowerBound > clean.startIndex {
                clean = String(clean[..<range.lowerBound])
            }
        }

        let trimChars = CharacterSet(charactersIn: " -—–")
        return clean.trimmingCharacters(in: trimChars)
    }
}
