import Foundation

/// Manages automatic LaunchAgent login item on macOS (`~/Library/LaunchAgents/com.9headache.LyricalWidget.plist`).
enum StartupService {
    private static let label = "com.9headache.LyricalWidget"

    private static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
    }

    static func isStartupEnabled() -> Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func setStartup(_ enable: Bool) {
        let fm = FileManager.default
        let url = plistURL

        if enable {
            let dir = url.deletingLastPathComponent()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

            let execPath = Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments.first ?? ""
            guard !execPath.isEmpty else { return }

            let dict: [String: Any] = [
                "Label": label,
                "ProgramArguments": [execPath],
                "RunAtLoad": true,
                "KeepAlive": false,
                "ProcessType": "Interactive"
            ]

            if let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0) {
                try? data.write(to: url, options: .atomic)
            }
        } else {
            try? fm.removeItem(at: url)
        }
    }
}
