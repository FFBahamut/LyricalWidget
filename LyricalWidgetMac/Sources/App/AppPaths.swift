import Foundation

/// Resolves and manages macOS application directories for settings and lyrics cache.
enum AppPaths {
    static let baseDirectory: URL = resolveBaseDirectory()

    static var settingsFileURL: URL {
        baseDirectory.appendingPathComponent("settings.json")
    }

    static var cacheDirectory: URL {
        baseDirectory.appendingPathComponent("cache", isDirectory: true)
    }

    private static func resolveBaseDirectory() -> URL {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let appDir = appSupport.appendingPathComponent("LyricalWidget", isDirectory: true)

        do {
            try ensureSubdirectories(appDir)
            migrateLegacySettingsIfNeeded(targetBaseDir: appDir)
            return appDir
        } catch {
            let fallback = fm.temporaryDirectory.appendingPathComponent("LyricalWidgetData", isDirectory: true)
            try? ensureSubdirectories(fallback)
            return fallback
        }
    }

    private static func ensureSubdirectories(_ baseDir: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: baseDir.path) {
            try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
        }
        let cacheDir = baseDir.appendingPathComponent("cache", isDirectory: true)
        if !fm.fileExists(atPath: cacheDir.path) {
            try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        }
    }

    private static func migrateLegacySettingsIfNeeded(targetBaseDir: URL) {
        let fm = FileManager.default
        let targetSettings = targetBaseDir.appendingPathComponent("settings.json")
        guard !fm.fileExists(atPath: targetSettings.path) else { return }

        let candidates: [URL] = [
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("settings.json"),
            URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("settings.json")
        ]

        for candidate in candidates {
            guard fm.fileExists(atPath: candidate.path),
                  candidate.standardizedFileURL != targetSettings.standardizedFileURL,
                  let attrs = try? fm.attributesOfItem(atPath: candidate.path),
                  let size = attrs[.size] as? NSNumber, size.intValue > 0
            else { continue }

            try? fm.copyItem(at: candidate, to: targetSettings)
            break
        }
    }
}
