import Foundation

struct UpdateInfo {
    let tagName: String
    let remoteVersion: String
    let htmlUrl: String
    let body: String
    let downloadUrl: String
    let assetName: String
}

struct UpdateCheckResult {
    let update: UpdateInfo?
    let isUpToDate: Bool
    let errorMessage: String?
}

enum UpdateService {
    static func checkForUpdate() async -> UpdateCheckResult {
        guard let url = URL(string: AppVersionInfo.releasesApiUrl) else {
            return UpdateCheckResult(update: nil, isUpToDate: false, errorMessage: "Invalid API URL")
        }

        var req = URLRequest(url: url, timeoutInterval: 6.0)
        req.setValue("LyricalWidget", forHTTPHeaderField: "User-Agent")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                return UpdateCheckResult(update: nil, isUpToDate: false, errorMessage: "Invalid HTTP response")
            }
            guard (200..<300).contains(http.statusCode) else {
                return UpdateCheckResult(update: nil, isUpToDate: false, errorMessage: "GitHub API returned \(http.statusCode)")
            }

            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return UpdateCheckResult(update: nil, isUpToDate: false, errorMessage: "Malformed release JSON")
            }

            let tagName = obj["tag_name"] as? String ?? ""
            let htmlUrl = obj["html_url"] as? String ?? AppVersionInfo.repositoryUrl
            let body = obj["body"] as? String ?? ""

            guard let remoteComps = parseCleanVersion(tagName) else {
                return UpdateCheckResult(update: nil, isUpToDate: false, errorMessage: "Could not parse release tag: \(tagName)")
            }
            let currentComps = parseCleanVersion(AppVersionInfo.version) ?? [2, 5, 0]

            if compareVersions(remoteComps, currentComps) <= 0 {
                return UpdateCheckResult(update: nil, isUpToDate: true, errorMessage: nil)
            }

            var downloadUrl = ""
            var assetName = ""
            if let assets = obj["assets"] as? [[String: Any]] {
                for asset in assets {
                    let name = asset["name"] as? String ?? ""
                    let dUrl = asset["browser_download_url"] as? String ?? ""
                    if (name.lowercased().hasSuffix(".dmg") || name.lowercased().hasSuffix(".zip")) &&
                        name.lowercased().contains("mac") {
                        downloadUrl = dUrl
                        assetName = name
                        break
                    }
                }
            }

            let info = UpdateInfo(
                tagName: tagName,
                remoteVersion: remoteComps.map(String.init).joined(separator: "."),
                htmlUrl: htmlUrl,
                body: body,
                downloadUrl: downloadUrl,
                assetName: assetName
            )
            return UpdateCheckResult(update: info, isUpToDate: false, errorMessage: nil)
        } catch {
            return UpdateCheckResult(update: nil, isUpToDate: false, errorMessage: error.localizedDescription)
        }
    }

    static func parseCleanVersion(_ raw: String) -> [Int]? {
        var clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("v") || clean.hasPrefix("V") {
            clean.removeFirst()
        }
        if let idx = clean.firstIndex(where: { "·+- ".contains($0) }) {
            clean = String(clean[..<idx]).trimmingCharacters(in: .whitespaces)
        }
        let parts = clean.split(separator: ".").compactMap { Int($0) }
        return parts.count >= 2 ? parts : nil
    }

    private static func compareVersions(_ a: [Int], _ b: [Int]) -> Int {
        let maxCount = max(a.count, b.count)
        for i in 0..<maxCount {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av < bv ? -1 : 1 }
        }
        return 0
    }
}
