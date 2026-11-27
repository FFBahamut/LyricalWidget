import AppKit
import Foundation

/// Asynchronously fetches high-resolution (1200x1200 / 1000x1000) album artwork
/// using public keyless endpoints (iTunes Search API with Deezer fallback),
/// caching results in memory for instant reuse.
final class HighResArtworkService: @unchecked Sendable {
    private let session: URLSession
    private let lock = NSLock()
    private var cache: [String: NSImage] = [:]
    private(set) var currentHdArtwork: NSImage?

    var onHighResArtworkLoaded: ((NSImage?) -> Void)?

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 7.0
        config.timeoutIntervalForResource = 10.0
        config.httpAdditionalHeaders = ["User-Agent": "LyricalWidget/2.5"]
        self.session = URLSession(configuration: config)
    }

    func fetchHighResArtwork(artist: String, title: String) async -> NSImage? {
        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedArtist.isEmpty && trimmedTitle.isEmpty {
            lock.withLock {
                currentHdArtwork = nil
            }
            DispatchQueue.main.async { [weak self] in
                self?.onHighResArtworkLoaded?(nil)
            }
            return nil
        }

        let cacheKey = "\(trimmedArtist.lowercased())_\(trimmedTitle.lowercased())"
        let cached: NSImage? = lock.withLock {
            let hit = cache[cacheKey]
            if let hit {
                currentHdArtwork = hit
            }
            return hit
        }

        if let cached {
            DispatchQueue.main.async { [weak self] in
                self?.onHighResArtworkLoaded?(cached)
            }
            return cached
        }

        let cleanArtist = Self.cleanQuery(trimmedArtist)
        let cleanTitle = Self.cleanQuery(trimmedTitle)
        let query = cleanArtist.isEmpty ? cleanTitle : "\(cleanArtist) \(cleanTitle)"

        var result = await tryFetchFromItunes(query: query)
        if result == nil && !Task.isCancelled {
            result = await tryFetchFromDeezer(query: query)
        }

        guard !Task.isCancelled else { return nil }

        lock.withLock {
            if let result {
                if cache.count > 40 { cache.removeAll() }
                cache[cacheKey] = result
            }
            currentHdArtwork = result
        }

        DispatchQueue.main.async { [weak self] in
            self?.onHighResArtworkLoaded?(result)
        }
        return result
    }

    private static func cleanQuery(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let paren = s.firstIndex(of: "("), paren > s.startIndex {
            s = String(s[..<paren])
        }
        if let dash = s.range(of: " - "), dash.lowerBound > s.startIndex {
            s = String(s[..<dash.lowerBound])
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func tryFetchFromItunes(query: String) async -> NSImage? {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "1")
        ]
        guard let url = comps.url else { return nil }

        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = obj["results"] as? [[String: Any]],
                  let first = results.first,
                  let artUrl = first["artworkUrl100"] as? String,
                  !artUrl.trimmingCharacters(in: .whitespaces).isEmpty else {
                return nil
            }

            let hdUrl = artUrl
                .replacingOccurrences(of: "100x100bb.jpg", with: "1200x1200bb.jpg")
                .replacingOccurrences(of: "100x100bb.png", with: "1200x1200bb.png")
                .replacingOccurrences(of: "100x100", with: "1200x1200")
            return await downloadImage(urlString: hdUrl)
        } catch {
            return nil
        }
    }

    private func tryFetchFromDeezer(query: String) async -> NSImage? {
        var comps = URLComponents(string: "https://api.deezer.com/search")!
        comps.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: "1")
        ]
        guard let url = comps.url else { return nil }

        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = obj["data"] as? [[String: Any]],
                  let first = items.first,
                  let album = first["album"] as? [String: Any] else {
                return nil
            }

            let coverUrl = (album["cover_xl"] as? String) ?? (album["cover_big"] as? String)
            guard let coverUrl, !coverUrl.isEmpty else { return nil }
            return await downloadImage(urlString: coverUrl)
        } catch {
            return nil
        }
    }

    private func downloadImage(urlString: String) async -> NSImage? {
        guard let url = URL(string: urlString) else { return nil }
        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  !data.isEmpty,
                  let img = NSImage(data: data) else {
                return nil
            }
            return img
        } catch {
            return nil
        }
    }
}
