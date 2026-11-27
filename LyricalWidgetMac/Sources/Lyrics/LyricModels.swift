import Foundation

struct LyricWord: Codable, Equatable {
    var timestamp: TimeInterval // seconds
    var duration: TimeInterval  // seconds
    var text: String

    var endTime: TimeInterval { timestamp + duration }

    init(timestamp: TimeInterval, duration: TimeInterval, text: String) {
        self.timestamp = timestamp
        self.duration = duration
        self.text = text
    }
}

final class LyricLine: Codable, @unchecked Sendable {
    var timestamp: TimeInterval
    var duration: TimeInterval
    var text: String
    var subText: String?
    var words: [LyricWord]?

    var hasWordSync: Bool {
        guard let w = words else { return false }
        return !w.isEmpty
    }

    var hasSubText: Bool {
        guard let s = subText else { return false }
        return !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var endTime: TimeInterval {
        duration > 0 ? timestamp + duration : timestamp + 4.0
    }

    init(timestamp: TimeInterval, text: String, duration: TimeInterval = 4.0, words: [LyricWord]? = nil, subText: String? = nil) {
        self.timestamp = timestamp
        self.text = text
        self.duration = duration
        self.words = words
        self.subText = subText
    }
}

final class LrcDocument: Codable, @unchecked Sendable {
    var isInstrumental: Bool = false
    var isNotFound: Bool = false
    var provider: String = ""
    var userOffsetMs: Int = 0
    var lines: [LyricLine] = []
    var plainLyrics: String = ""

    var hasSyncedLyrics: Bool { !lines.isEmpty }

    var hasWordSync: Bool {
        lines.contains { $0.hasWordSync }
    }

    init(
        isInstrumental: Bool = false,
        isNotFound: Bool = false,
        provider: String = "",
        userOffsetMs: Int = 0,
        lines: [LyricLine] = [],
        plainLyrics: String = ""
    ) {
        self.isInstrumental = isInstrumental
        self.isNotFound = isNotFound
        self.provider = provider
        self.userOffsetMs = userOffsetMs
        self.lines = lines
        self.plainLyrics = plainLyrics
    }

    static func empty(isInstrumental: Bool = false, isNotFound: Bool = false, provider: String = "") -> LrcDocument {
        LrcDocument(isInstrumental: isInstrumental, isNotFound: isNotFound, provider: provider)
    }
}
