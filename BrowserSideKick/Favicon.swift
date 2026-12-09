import AppKit
import SwiftUI

/// In-memory favicon cache with request de-duplication. Rows re-render on every Chrome
/// snapshot, so images must come from memory, never from a fresh fetch.
@MainActor
final class FaviconCache {
    static let shared = FaviconCache()

    private let cache = NSCache<NSString, NSImage>()
    private var inFlight: [String: Task<NSImage?, Never>] = [:]
    private var failed = Set<String>()
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.urlCache = URLCache(memoryCapacity: 4 << 20, diskCapacity: 50 << 20,
                                   directory: LibraryStore.directory.appending(path: "FaviconCache"))
        config.timeoutIntervalForRequest = 8
        return URLSession(configuration: config)
    }()

    init() { cache.countLimit = 1000 }

    func cached(_ key: String) -> NSImage? { cache.object(forKey: key as NSString) }

    /// Loads the first source that yields an image.
    func image(for sources: [String]) async -> NSImage? {
        for src in sources where !src.isEmpty && !failed.contains(src) {
            if let img = cached(src) { return img }
            if let img = await load(src) { return img }
        }
        return nil
    }

    private func load(_ src: String) async -> NSImage? {
        if let task = inFlight[src] { return await task.value }
        let task = Task<NSImage?, Never> { [session] in
            if src.hasPrefix("data:"), let comma = src.firstIndex(of: ","),
               let data = Data(base64Encoded: String(src[src.index(after: comma)...])) {
                return NSImage(data: data)
            }
            guard let url = URL(string: src), url.scheme?.hasPrefix("http") == true,
                  let (data, resp) = try? await session.data(from: url),
                  (resp as? HTTPURLResponse)?.statusCode ?? 200 < 400 else { return nil }
            return NSImage(data: data)
        }
        inFlight[src] = task
        let img = await task.value
        inFlight[src] = nil
        if let img { cache.setObject(img, forKey: src as NSString) } else { failed.insert(src) }
        return img
    }
}

/// A tab's icon: the live favicon, else the saved one, else the site's /favicon.ico, else a globe.
struct FaviconView: View {
    let favicon: String?
    let pageURL: String?
    var size: CGFloat = 16

    @State private var image: NSImage?

    private var sources: [String] {
        var s: [String] = []
        if let favicon, !favicon.isEmpty { s.append(favicon) }
        if let pageURL, let u = URL(string: pageURL), let host = u.host(), u.scheme?.hasPrefix("http") == true {
            s.append("https://\(host)/favicon.ico")
        }
        return s
    }

    var body: some View {
        Group {
            if let image = image ?? sources.lazy.compactMap({ FaviconCache.shared.cached($0) }).first {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                Image(systemName: "globe").resizable().foregroundStyle(.secondary).padding(size * 0.08)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
        .task(id: sources) {
            image = await FaviconCache.shared.image(for: sources)
        }
    }
}
