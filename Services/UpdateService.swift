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
            guard let httpResponse = resp as? HTTPURLResponse else {
                return UpdateCheckResult(update: nil, isUpToDate: false, errorMessage: "Invalid HTTP response")
            }
            guard (200..<300).contains(httpResponse.statusCode) else {
                return UpdateCheckResult(update: nil, isUpToDate: false, errorMessage: "GitHub API returned \(httpResponse.statusCode)")
            }

            guard let release = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return UpdateCheckResult(update: nil, isUpToDate: false, errorMessage: "Malformed release JSON")
            }

            let tagName = release["tag_name"] as? String ?? ""
            let htmlUrl = release["html_url"] as? String ?? AppVersionInfo.repositoryUrl
            let body = release["body"] as? String ?? ""

            guard let releaseVersion = parseCleanVersion(tagName) else {
                return UpdateCheckResult(update: nil, isUpToDate: false, errorMessage: "Could not parse release tag: \(tagName)")
            }
            let installedVersion = parseCleanVersion(AppVersionInfo.version) ?? [2, 5, 0]

            if compareVersions(releaseVersion, installedVersion) <= 0 {
                return UpdateCheckResult(update: nil, isUpToDate: true, errorMessage: nil)
            }

            var downloadUrl = ""
            var assetName = ""
            if let assets = release["assets"] as? [[String: Any]] {
                for asset in assets {
                    let candidateName = asset["name"] as? String ?? ""
                    let candidateURL = asset["browser_download_url"] as? String ?? ""
                    if (candidateName.lowercased().hasSuffix(".dmg") || candidateName.lowercased().hasSuffix(".zip")) &&
                        candidateName.lowercased().contains("mac") {
                        downloadUrl = candidateURL
                        assetName = candidateName
                        break
                    }
                }
            }

            let info = UpdateInfo(
                tagName: tagName,
                remoteVersion: releaseVersion.map(String.init).joined(separator: "."),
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

    static func parseCleanVersion(_ versionTag: String) -> [Int]? {
        var version = versionTag.trimmingCharacters(in: .whitespacesAndNewlines)
        if version.hasPrefix("v") || version.hasPrefix("V") {
            version.removeFirst()
        }
        if let idx = version.firstIndex(where: { "·+- ".contains($0) }) {
            version = String(version[..<idx]).trimmingCharacters(in: .whitespaces)
        }
        let components = version.split(separator: ".").compactMap { Int($0) }
        return components.count >= 2 ? components : nil
    }

    private static func compareVersions(_ remote: [Int], _ installed: [Int]) -> Int {
        let maxCount = max(remote.count, installed.count)
        for i in 0..<maxCount {
            let remotePart = i < remote.count ? remote[i] : 0
            let installedPart = i < installed.count ? installed[i] : 0
            if remotePart != installedPart { return remotePart < installedPart ? -1 : 1 }
        }
        return 0
    }
}
