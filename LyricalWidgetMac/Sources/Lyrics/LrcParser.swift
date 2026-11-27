import Foundation

enum LrcParser {
    private static let timestampRegex = try! NSRegularExpression(
        pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]"#,
        options: []
    )

    static func parse(_ lrcContent: String?) -> [LyricLine] {
        guard let content = lrcContent, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }

        var rawLines: [(timestamp: TimeInterval, text: String)] = []
        let lines = content.components(separatedBy: .newlines)

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
            let matches = timestampRegex.matches(in: line, options: [], range: nsRange)
            if matches.isEmpty { continue }

            var lastMatchEnd = 0
            for match in matches {
                let end = match.range.location + match.range.length
                if end > lastMatchEnd { lastMatchEnd = end }
            }

            let nsLine = line as NSString
            let text = nsLine.substring(from: lastMatchEnd).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }

            for match in matches {
                guard match.numberOfRanges >= 3 else { continue }
                let minStr = nsLine.substring(with: match.range(at: 1))
                let secStr = nsLine.substring(with: match.range(at: 2))
                if let minVal = Int(minStr), let secVal = Double(secStr) {
                    let timestamp = TimeInterval(minVal) * 60.0 + secVal
                    rawLines.append((timestamp, text))
                }
            }
        }

        rawLines.sort { $0.timestamp < $1.timestamp }

        var result: [LyricLine] = []
        result.reserveCapacity(rawLines.count)

        for i in 0..<rawLines.count {
            var duration: TimeInterval = 4.0
            if i + 1 < rawLines.count {
                let gap = rawLines[i + 1].timestamp - rawLines[i].timestamp
                if gap > 0 {
                    duration = min(gap, 10.0)
                }
            }
            result.append(LyricLine(timestamp: rawLines[i].timestamp, text: rawLines[i].text, duration: duration))
        }

        return result
    }
}
