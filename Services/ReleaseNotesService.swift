import Foundation

struct ReleaseNote: Sendable {
    let title: String
    let text: String
}

enum ReleaseNotesService {
    static let fallback: [ReleaseNote] = [
        ReleaseNote(title: "What's New in v2.5.1 — Polish & Presets", text: ""),
        ReleaseNote(title: "Highlights", text: ""),
        ReleaseNote(title: "User Presets Bar", text: "Save, switch, replace, and delete custom desktop widget and Vibe Mode presets from the unlocked quick-access toolbar or Menu Bar."),
        ReleaseNote(title: "Album-Tinted Moonlight Bloom", text: "Moonlight Bloom glows and sparkles tint cleanly to match album art when Theme Lyrics is enabled, and Transparent background now floats lyrics directly over your desktop without a card."),
        ReleaseNote(title: "Gaming Mode & Responsiveness", text: "Gaming Mode now caps widget frame rate at 30 FPS while preserving your 60 FPS preference, and bounds/layout saves debounce smoothly across live resizes."),
        ReleaseNote(title: "Onboarding & Vibe GPU Notice", text: "Added a compact first-run quick guide card, unlock Vibe Mode discovery pill, and a dismissible GPU performance notice in Vibe Mode."),
        ReleaseNote(title: "Fixes (v2.5.0 + Sync & Controls)", text: ""),
        ReleaseNote(title: "", text: "Fixed Vibe window control buttons (Fullscreen, Minimize, Maximize/Restore, Close) and Space/monitor handling."),
        ReleaseNote(title: "", text: "Unified Moonlight Bloom onto a single monotonic playback clock with seamless in-place late word-sync upgrades and accurate seek handling.")
    ]

    static func getForCurrentVersion() async -> [ReleaseNote] {
        guard let url = URL(string: AppVersionInfo.releasesApiUrl) else { return fallback }
        var req = URLRequest(url: url, timeoutInterval: 3.5)
        req.setValue("LyricalWidget", forHTTPHeaderField: "User-Agent")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let str = String(data: data, encoding: .utf8) else {
                return fallback
            }
            return fromReleaseJson(str, version: AppVersionInfo.version)
        } catch {
            return fallback
        }
    }

    static func fromReleaseJson(_ json: String, version: String) -> [ReleaseNote] {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return fallback
        }

        let tag = obj["tag_name"] as? String ?? ""
        let body = obj["body"] as? String ?? ""

        guard let remote = UpdateService.parseCleanVersion(tag),
              let local = UpdateService.parseCleanVersion(version),
              normalize(remote) == normalize(local) else {
            return fallback
        }

        let notes = parseMarkdown(body)
        return notes.isEmpty ? fallback : notes
    }

    private static func normalize(_ v: [Int]) -> [Int] {
        let major = v.count > 0 ? v[0] : 0
        let minor = v.count > 1 ? v[1] : 0
        let build = v.count > 2 ? max(0, v[2]) : 0
        let rev = v.count > 3 ? max(0, v[3]) : 0
        return [major, minor, build, rev]
    }

    private static func parseMarkdown(_ body: String) -> [ReleaseNote] {
        var notes: [ReleaseNote] = []
        var skipSection = false

        let htmlRegex = try? NSRegularExpression(pattern: #"<!--.*?-->|</?[A-Za-z][^>]*>"#, options: [.dotMatchesLineSeparators])
        let hrRegex = try? NSRegularExpression(pattern: #"^([-*_]\s*){3,}$"#, options: [])
        let headingRegex = try? NSRegularExpression(pattern: #"^#{1,6}\s+(.*)$"#, options: [])
        let skipRegex = try? NSRegularExpression(pattern: #"^(how to|install|download)"#, options: [.caseInsensitive])
        let whatsNewRegex = try? NSRegularExpression(pattern: #"^what.?s new"#, options: [.caseInsensitive])
        let bulletRegex = try? NSRegularExpression(pattern: #"^([-*+]|\d+\.)\s+"#, options: [])
        let leadRegex = try? NSRegularExpression(pattern: #"^\*\*(.+?)\*\*\s*[:\-–—]?\s*(.*)$"#, options: [])

        let cleanBody = htmlRegex?.stringByReplacingMatches(in: body, options: [], range: NSRange(body.startIndex..<body.endIndex, in: body), withTemplate: "") ?? body

        for rawLine in cleanBody.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let lineRange = NSRange(line.startIndex..<line.endIndex, in: line)
            if hrRegex?.firstMatch(in: line, options: [], range: lineRange) != nil { continue }

            if let hm = headingRegex?.firstMatch(in: line, options: [], range: lineRange),
               hm.numberOfRanges >= 2,
               let r = Range(hm.range(at: 1), in: line) {
                let title = stripInline(String(line[r]))
                let tRange = NSRange(title.startIndex..<title.endIndex, in: title)
                skipSection = skipRegex?.firstMatch(in: title, options: [], range: tRange) != nil
                if !skipSection && whatsNewRegex?.firstMatch(in: title, options: [], range: tRange) == nil {
                    notes.append(ReleaseNote(title: title, text: ""))
                }
                continue
            }
            if skipSection { continue }

            line = bulletRegex?.stringByReplacingMatches(in: line, options: [], range: NSRange(line.startIndex..<line.endIndex, in: line), withTemplate: "") ?? line
            let postRange = NSRange(line.startIndex..<line.endIndex, in: line)
            if let lm = leadRegex?.firstMatch(in: line, options: [], range: postRange),
               lm.numberOfRanges >= 3,
               let r1 = Range(lm.range(at: 1), in: line),
               let r2 = Range(lm.range(at: 2), in: line) {
                let t = stripInline(String(line[r1])).trimmingCharacters(in: CharacterSet(charactersIn: ": "))
                let bodyText = stripInline(String(line[r2]))
                if !t.isEmpty || !bodyText.isEmpty {
                    notes.append(ReleaseNote(title: t, text: bodyText))
                }
            } else {
                let text = stripInline(line)
                if !text.isEmpty {
                    notes.append(ReleaseNote(title: "", text: text))
                }
            }
        }
        return notes
    }

    private static func stripInline(_ text: String) -> String {
        var s = text
        if let imgRx = try? NSRegularExpression(pattern: #"!\[[^\]]*\]\([^)]*\)"#) {
            s = imgRx.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s), withTemplate: "")
        }
        if let linkRx = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]*\)"#) {
            s = linkRx.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s), withTemplate: "$1")
        }
        if let fmtRx = try? NSRegularExpression(pattern: #"\*\*|__|`"#, options: []) {
            s = fmtRx.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s), withTemplate: "")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
