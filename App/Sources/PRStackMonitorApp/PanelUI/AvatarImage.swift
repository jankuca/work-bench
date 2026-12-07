import AppKit
import SwiftUI

/// A reviewer's GitHub picture in a circle, over a fallback that shows until it loads and
/// stays if it never does.
///
/// The panel rebuilds its rows on every poll and every progress step, so a plain
/// `AsyncImage` would start from its placeholder each time and flicker the initials back in.
/// Pictures are kept in ``AvatarCache`` instead, and a row that has seen one starts with it.
struct AvatarImage<Fallback: View>: View {
    var url: URL?
    var size: CGFloat
    @ViewBuilder var fallback: () -> Fallback

    @State private var image: NSImage?

    init(url: URL?, size: CGFloat, @ViewBuilder fallback: @escaping () -> Fallback) {
        self.url = url
        self.size = size
        self.fallback = fallback
        _image = State(initialValue: AvatarCache.shared.cached(AvatarCache.sized(url, points: size)))
    }

    var body: some View {
        ZStack {
            fallback()
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: url) {
            let sized = AvatarCache.sized(url, points: size)
            image = AvatarCache.shared.cached(sized)
            if image == nil { image = await AvatarCache.shared.load(sized) }
        }
    }
}

/// Reviewer pictures for the life of the process, keyed by their sized URL.
///
/// In memory only: a few dozen small images, and GitHub's own cache headers already make a
/// relaunch cheap through `URLCache`. A URL that failed is remembered too, so a picture that
/// 404s costs one request rather than one per rebuild.
@MainActor
final class AvatarCache {
    static let shared = AvatarCache()

    private var images: [URL: NSImage] = [:]
    private var failed: Set<URL> = []
    private var inFlight: [URL: Task<NSImage?, Never>] = [:]

    func cached(_ url: URL?) -> NSImage? {
        url.flatMap { images[$0] }
    }

    func load(_ url: URL?) async -> NSImage? {
        guard let url, !failed.contains(url) else { return nil }
        if let image = images[url] { return image }
        if let task = inFlight[url] { return await task.value }
        let task = Task<NSImage?, Never> {
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200
            else { return nil }
            return NSImage(data: data)
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image { images[url] = image } else { failed.insert(url) }
        return image
    }

    /// Asks GitHub for a picture at twice the drawn size, so it is sharp on Retina without
    /// downloading the 460 px original for an 18 pt circle.
    nonisolated static func sized(_ url: URL?, points: CGFloat) -> URL? {
        guard let url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        let pixels = String(Int((points * 2).rounded(.up)))
        var items = (components.queryItems ?? []).filter { $0.name != "s" && $0.name != "size" }
        items.append(URLQueryItem(name: components.host == "github.com" ? "size" : "s", value: pixels))
        components.queryItems = items
        return components.url ?? url
    }
}
