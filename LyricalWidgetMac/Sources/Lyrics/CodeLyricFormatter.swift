import Foundation

enum CodeTokenType {
    case comment
    case keyword
    case function
    case identifier
    case stringLiteral
    case operatorToken
    case punctuation
    case number
}

struct CodeToken {
    let text: String
    let type: CodeTokenType
    let keywordDoodle: String?
    let startTime: TimeInterval
    let endTime: TimeInterval
}

struct FormattedCodeLine {
    let lineIndex: Int
    let lineNumber: Int
    let tokens: [CodeToken]
    let timestamp: TimeInterval
    let endTime: TimeInterval
    let isHeaderComment: Bool
    let fullText: String
}

/// Procedurally formats synced lyric lines into syntax-highlighted JS/Swift style code tokens.
enum CodeLyricFormatter {
    private static let maxLineLength = 40

    private static let reservedKeywords: Set<String> = [
        "when", "if", "once", "never", "always", "return", "async", "await", "while",
        "const", "let", "var", "function", "class", "new", "this", "true", "false", "null"
    ]

    private static let actionVerbs: Set<String> = [
        "rule", "sweep", "sing", "feel", "hold", "breathe", "listen", "dream",
        "burn", "run", "fly", "fall", "break", "love", "heal", "cry", "dance",
        "shine", "wait", "call", "stay", "remember", "forget", "know", "see",
        "drippin", "drip", "pray", "shake", "drop", "touch", "swim", "climb", "drive", "chase"
    ]

    private static let idiomPairs: [(regex: NSRegularExpression, replacement: String)] = [
        (try! NSRegularExpression(pattern: #"\bused\s+to\b"#, options: .caseInsensitive), "usedTo"),
        (try! NSRegularExpression(pattern: #"\bgotta\s+get\b"#, options: .caseInsensitive), "gottaGet"),
        (try! NSRegularExpression(pattern: #"\bwant\s+to\b"#, options: .caseInsensitive), "wantTo"),
        (try! NSRegularExpression(pattern: #"\btrying\s+to\b"#, options: .caseInsensitive), "tryingTo"),
        (try! NSRegularExpression(pattern: #"\blooking\s+for\b"#, options: .caseInsensitive), "lookingFor"),
        (try! NSRegularExpression(pattern: #"\bwake\s+up\b"#, options: .caseInsensitive), "wakeUp"),
        (try! NSRegularExpression(pattern: #"\bhold\s+on\b"#, options: .caseInsensitive), "holdOn"),
        (try! NSRegularExpression(pattern: #"\blet\s+go\b"#, options: .caseInsensitive), "letGo"),
        (try! NSRegularExpression(pattern: #"\bset\s+free\b"#, options: .caseInsensitive), "setFree")
    ]

    private static let wordReplacements: [(regex: NSRegularExpression, replacement: String)] = [
        (try! NSRegularExpression(pattern: #"\band\b"#, options: .caseInsensitive), " && "),
        (try! NSRegularExpression(pattern: #"\bor\b"#, options: .caseInsensitive), " || "),
        (try! NSRegularExpression(pattern: #"\b(is|was|are|am|were)\b"#, options: .caseInsensitive), " = "),
        (try! NSRegularExpression(pattern: #"\bnot\b"#, options: .caseInsensitive), "!")
    ]

    private static let theDotRegex = try! NSRegularExpression(pattern: #"\bthe\s+([a-zA-Z_][a-zA-Z0-9_']*)"#, options: .caseInsensitive)
    private static let opAndRegex = try! NSRegularExpression(pattern: #"\s*&&\s*"#, options: [])
    private static let opOrRegex = try! NSRegularExpression(pattern: #"\s*\|\|\s*"#, options: [])
    private static let opEqRegex = try! NSRegularExpression(pattern: #"\s*=\s*"#, options: [])

    private static let tokenRegex = try! NSRegularExpression(
        pattern: #"(//.*$)|("[^"]*")|(&&|\|\||==|!=|<=|>=|=>|[=!<>\+\-\*/])|([(){}\[\],;\.])|(\b\d+\b)|([a-zA-Z_][a-zA-Z0-9_']*)|(\s+)"#,
        options: []
    )

    static func formatLyrics(lines: [LyricLine], track: TrackInfo?) -> [FormattedCodeLine] {
        var result: [FormattedCodeLine] = []

        let rawTitle = track?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawArtist = track?.artist.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = rawTitle.isEmpty ? "Track" : rawTitle
        let artist = rawArtist.isEmpty ? "Unknown" : rawArtist

        let headerComment = "// \(title) — \(artist)"
        result.append(FormattedCodeLine(
            lineIndex: -1,
            lineNumber: 1,
            tokens: [CodeToken(text: headerComment, type: .comment, keywordDoodle: nil, startTime: 0, endTime: 2.0)],
            timestamp: 0,
            endTime: 2.0,
            isHeaderComment: true,
            fullText: headerComment
        ))

        var codeLineNumber = 2
        for (i, line) in lines.enumerated() {
            if line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let formatted = formatSingleLine(line, lineIndex: i, codeLineNumber: &codeLineNumber)
            result.append(contentsOf: formatted)
        }
        return result
    }

    private static func formatSingleLine(_ line: LyricLine, lineIndex: Int, codeLineNumber: inout Int) -> [FormattedCodeLine] {
        let duration = line.duration > 0 ? line.duration : 3.5
        let lineEnd = line.timestamp + duration
        let rawText = line.text.trimmingCharacters(in: .whitespacesAndNewlines)

        if hasNonAscii(rawText) {
            let codeStr = "sing(\"\(rawText)\");"
            return wrapAndTokenize(codeStr, lineIndex: lineIndex, codeLineNumber: &codeLineNumber, start: line.timestamp, end: lineEnd, doodle: nil)
        }

        let codeLine = buildCodeStatement(rawText)
        let doodle = detectDoodle(rawText)
        return wrapAndTokenize(codeLine, lineIndex: lineIndex, codeLineNumber: &codeLineNumber, start: line.timestamp, end: lineEnd, doodle: doodle)
    }

    private static func buildCodeStatement(_ raw: String) -> String {
        var text = raw

        for (rx, rep) in idiomPairs {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if let m = rx.firstMatch(in: text, options: [], range: range), let r = Range(m.range, in: text) {
                text.replaceSubrange(r, with: rep)
                break
            }
        }

        for (rx, rep) in wordReplacements {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = rx.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: rep)
        }

        text = theDotRegex.stringByReplacingMatches(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text), withTemplate: "the.$1")
        text = opAndRegex.stringByReplacingMatches(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text), withTemplate: " && ")
        text = opOrRegex.stringByReplacingMatches(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text), withTemplate: " || ")
        text = opEqRegex.stringByReplacingMatches(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text), withTemplate: " = ")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        let words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var verbIndex = -1
        var foundVerb: String?

        for (w, word) in words.enumerated() {
            let clean = cleanForVerbCheck(word)
            if actionVerbs.contains(clean.lowercased()) {
                verbIndex = w
                foundVerb = clean.lowercased()
                break
            }
        }

        if verbIndex >= 0, let foundVerb {
            if verbIndex == 0 {
                let rest = words.count > 1 ? words[1...].joined(separator: " ") : ""
                return rest.isEmpty ? "\(foundVerb)();" : "\(foundVerb)(\(rest));"
            } else {
                let before = words[0..<verbIndex].joined(separator: " ")
                let after = words.count > verbIndex + 1 ? words[(verbIndex + 1)...].joined(separator: " ") : ""

                if before.hasSuffix("&&") || before.hasSuffix("||") || before.hasSuffix("=") {
                    return after.isEmpty ? "\(before) \(foundVerb)();" : "\(before) \(foundVerb)(\(after));"
                } else if before.contains(" && ") || before.contains(" || ") || before.contains(" = ") {
                    let ops = [" && ", " || ", " = "]
                    var bestUpper: String.Index?
                    for op in ops {
                        if let r = before.range(of: op, options: .backwards) {
                            if bestUpper == nil || r.upperBound > bestUpper! {
                                bestUpper = r.upperBound
                            }
                        }
                    }
                    let splitIdx = bestUpper ?? before.startIndex
                    let prefix = String(before[..<splitIdx])
                    let subject = String(before[splitIdx...]).trimmingCharacters(in: .whitespaces)
                    if !subject.isEmpty {
                        return after.isEmpty ? "\(prefix)\(subject).\(foundVerb)();" : "\(prefix)\(subject).\(foundVerb)(\(after));"
                    }
                    return after.isEmpty ? "\(prefix)\(foundVerb)();" : "\(prefix)\(foundVerb)(\(after));"
                } else {
                    return after.isEmpty ? "\(before).\(foundVerb)();" : "\(before).\(foundVerb)(\(after));"
                }
            }
        } else if text.lowercased().hasPrefix("when ") || text.lowercased().hasPrefix("if "),
                  let sp = text.firstIndex(of: " ") {
            let kw = String(text[..<sp]).lowercased()
            let cond = String(text[text.index(after: sp)...]).trimmingCharacters(in: .whitespaces)
            return "\(kw) (\(cond));"
        }

        return text.hasSuffix(";") ? text : "\(text);"
    }

    private static func wrapAndTokenize(
        _ codeLine: String,
        lineIndex: Int,
        codeLineNumber: inout Int,
        start: TimeInterval,
        end: TimeInterval,
        doodle: String?
    ) -> [FormattedCodeLine] {
        if codeLine.count <= maxLineLength {
            let tokens = tokenize(codeLine, start: start, end: end, lineDoodle: doodle)
            let line = FormattedCodeLine(
                lineIndex: lineIndex,
                lineNumber: codeLineNumber,
                tokens: tokens,
                timestamp: start,
                endTime: end,
                isHeaderComment: false,
                fullText: codeLine
            )
            codeLineNumber += 1
            return [line]
        }

        let parts = splitIntoContinuationParts(codeLine, maxLen: maxLineLength)
        let totalChars = max(1.0, Double(parts.reduce(0) { $0 + $1.count }))
        let totalDur = max(0.1, end - start)
        var cur = start
        var result: [FormattedCodeLine] = []

        for (p, part) in parts.enumerated() {
            let partDur = (Double(part.count) / totalChars) * totalDur
            let partStart = cur
            let partEnd = cur + partDur
            cur = partEnd

            let tokens = tokenize(part, start: partStart, end: partEnd, lineDoodle: p == 0 ? doodle : nil)
            result.append(FormattedCodeLine(
                lineIndex: lineIndex,
                lineNumber: codeLineNumber,
                tokens: tokens,
                timestamp: partStart,
                endTime: partEnd,
                isHeaderComment: false,
                fullText: part
            ))
            codeLineNumber += 1
        }
        return result
    }

    private static func splitIntoContinuationParts(_ text: String, maxLen: Int) -> [String] {
        var parts: [String] = []
        var remaining = text

        while remaining.count > maxLen {
            let chars = Array(remaining)
            let searchStart = min(maxLen, chars.count - 1)
            let searchEnd = max(24, maxLen - 16)
            var bestSplit = -1

            if searchStart >= searchEnd {
                for i in stride(from: searchStart, through: searchEnd, by: -1) {
                    let c = chars[i]
                    if c == "," && i + 1 < chars.count && chars[i + 1] == " " {
                        bestSplit = i + 2; break
                    }
                    if c == "(" || c == "{" {
                        bestSplit = i + 1; break
                    }
                    if c == " " && i >= 2 && (chars[i - 1] == "&" || chars[i - 1] == "|" || chars[i - 1] == "=") {
                        bestSplit = i + 1; break
                    }
                }
                if bestSplit < 0 {
                    for i in stride(from: searchStart, through: searchEnd, by: -1) {
                        if chars[i] == " " {
                            bestSplit = i + 1; break
                        }
                    }
                }
            }

            if bestSplit <= 0 || bestSplit >= chars.count {
                bestSplit = maxLen
            }

            let head = String(chars[..<bestSplit]).trimmingCharacters(in: .whitespaces)
            parts.append(head)
            remaining = "    " + String(chars[bestSplit...]).trimmingCharacters(in: .whitespaces)
        }

        if !remaining.trimmingCharacters(in: .whitespaces).isEmpty {
            parts.append(remaining)
        }
        return parts
    }

    private static func tokenize(_ text: String, start: TimeInterval, end: TimeInterval, lineDoodle: String?) -> [CodeToken] {
        let ns = text as NSString
        let matches = tokenRegex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        let totalDur = max(0.1, end - start)
        let totalLen = max(1.0, Double(ns.length))

        var tokens: [CodeToken] = []
        var pendingWs = ""
        var doodleUsed = false

        for m in 0..<matches.count {
            let match = matches[m]
            let val = ns.substring(with: match.range)

            if match.range(at: 7).location != NSNotFound {
                pendingWs += val
                continue
            }

            let tokenText = pendingWs + val
            let wsLen = pendingWs.utf16.count
            pendingWs = ""

            var type: CodeTokenType = .identifier
            var tokenDoodle: String? = nil

            if match.range(at: 1).location != NSNotFound {
                type = .comment
            } else if match.range(at: 2).location != NSNotFound {
                type = .stringLiteral
            } else if match.range(at: 3).location != NSNotFound {
                type = .operatorToken
            } else if match.range(at: 4).location != NSNotFound {
                type = .punctuation
            } else if match.range(at: 5).location != NSNotFound {
                type = .number
            } else if match.range(at: 6).location != NSNotFound {
                let word = val
                let lower = word.lowercased()
                if reservedKeywords.contains(lower) {
                    type = .keyword
                } else if actionVerbs.contains(lower) {
                    type = .function
                } else if m + 1 < matches.count && ns.substring(with: matches[m + 1].range).hasPrefix("(") {
                    type = .function
                } else {
                    type = .identifier
                }

                if !doodleUsed, let lineDoodle, matchesDoodleKeyword(lower, doodle: lineDoodle) {
                    tokenDoodle = lineDoodle
                    doodleUsed = true
                }
            }

            let charStart = max(0, match.range.location - wsLen)
            let charEnd = match.range.location + match.range.length
            let fracStart = min(1.0, max(0.0, Double(charStart) / totalLen))
            let fracEnd = min(1.0, max(0.0, Double(charEnd) / totalLen))

            tokens.append(CodeToken(
                text: tokenText,
                type: type,
                keywordDoodle: tokenDoodle,
                startTime: start + fracStart * totalDur,
                endTime: start + fracEnd * totalDur
            ))
        }

        if !pendingWs.isEmpty, let last = tokens.popLast() {
            tokens.append(CodeToken(
                text: last.text + pendingWs,
                type: last.type,
                keywordDoodle: last.keywordDoodle,
                startTime: last.startTime,
                endTime: last.endTime
            ))
        }

        return tokens
    }

    private static let crownRx = try! NSRegularExpression(pattern: #"\b(rule|king|queen|crown|royal|reign)\b"#, options: .caseInsensitive)
    private static let mirrorRx = try! NSRegularExpression(pattern: #"\b(mirror|reflect|reflection|shadow|ghost)\b"#, options: .caseInsensitive)
    private static let strikeRx = try! NSRegularExpression(pattern: #"\b(never|lie|lies|broken|fake|wrong|lost)\b"#, options: .caseInsensitive)
    private static let waveRx = try! NSRegularExpression(pattern: #"\b(sweep|wave|waves|sea|ocean|rise|burn|fire)\b"#, options: .caseInsensitive)
    private static let sleepRx = try! NSRegularExpression(pattern: #"\b(sleep|sleeping|dream|dreams|night|bed)\b"#, options: .caseInsensitive)

    private static func detectDoodle(_ text: String) -> String? {
        let r = NSRange(text.startIndex..<text.endIndex, in: text)
        if crownRx.firstMatch(in: text, options: [], range: r) != nil { return "crown" }
        if mirrorRx.firstMatch(in: text, options: [], range: r) != nil { return "mirror" }
        if strikeRx.firstMatch(in: text, options: [], range: r) != nil { return "strikethrough" }
        if waveRx.firstMatch(in: text, options: [], range: r) != nil { return "wave" }
        if sleepRx.firstMatch(in: text, options: [], range: r) != nil { return "sleep" }
        return nil
    }

    private static func matchesDoodleKeyword(_ lowerWord: String, doodle: String) -> Bool {
        switch doodle {
        case "crown": return ["rule", "king", "queen", "crown", "royal", "reign"].contains(lowerWord)
        case "mirror": return ["mirror", "reflect", "reflection", "shadow", "ghost"].contains(lowerWord)
        case "strikethrough": return ["never", "lie", "lies", "broken", "fake", "wrong", "lost"].contains(lowerWord)
        case "wave": return ["sweep", "wave", "waves", "sea", "ocean", "rise", "burn", "fire"].contains(lowerWord)
        case "sleep": return ["sleep", "sleeping", "dream", "dreams", "night", "bed"].contains(lowerWord)
        default: return false
        }
    }

    private static func hasNonAscii(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value > 127 }
    }

    private static func cleanForVerbCheck(_ word: String) -> String {
        String(word.unicodeScalars.filter { CharacterSet.letters.contains($0) }.map(Character.init))
    }
}
