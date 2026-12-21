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

    @ViewState private var image: NSImage?

    init(url: URL?, size: CGFloat, @ViewBuilder fallback: @escaping () -> Fallback) {
        self.url = url
        self.size = size
        self.fallback = fallback
        _image = ViewState(wrappedValue: AvatarCache.shared.cached(AvatarCache.sized(url, points: size)))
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
            // Retried while the view stays up: the panel can be kept open for hours, and a
            // picture that failed while offline should arrive without a reopen. A URL the
            // cache knows is gone for good answers nil at once, without a request.
            while image == nil, !Task.isCancelled {
                let loaded = await AvatarCache.shared.load(sized)
                // A new URL cancels this task, and what it loaded belongs to whoever this
                // view showed before: it must not replace the current picture or clear it.
                guard !Task.isCancelled else { return }
                image = loaded
                if image == nil {
                    try? await Task.sleep(nanoseconds: UInt64(AvatarCache.retryDelay * 1_000_000_000))
                }
            }
        }
    }
}

/// Reviewer pictures for the life of the process, keyed by their sized URL.
///
/// In memory only: a few dozen small images, and GitHub's own cache headers already make a
/// relaunch cheap through `URLCache`. A URL that failed is remembered too, so a picture that
/// is missing costs one request rather than one per rebuild — for good on a 404 or 410, and
/// for ``retryDelay`` on anything else, so being offline or a 503 does not leave initials
/// in place until the app restarts.
@MainActor
final class AvatarCache {
    static let shared = AvatarCache()

    private var images: [URL: NSImage] = [:]
    private var failedUntil: [URL: Date] = [:]
    static let retryDelay: TimeInterval = 5 * 60
    private var inFlight: [URL: Task<Outcome, Never>] = [:]

    private enum Outcome {
        case image(NSImage)
        /// Gone for good: a 404, a 410, or bytes that are not an image.
        case missing
        /// Offline, timed out, or a status that may pass.
        case retryLater
    }

    func cached(_ url: URL?) -> NSImage? {
        url.flatMap { images[$0] }
    }

    func load(_ url: URL?) async -> NSImage? {
        guard let url else { return nil }
        if let until = failedUntil[url] {
            guard until <= Date() else { return nil }
            failedUntil[url] = nil
        }
        if let image = images[url] { return image }
        if let task = inFlight[url] {
            // The caller that started the task records its outcome; a waiter only reads it.
            if case .image(let image) = await task.value { return image }
            return nil
        }
        let task = Task<Outcome, Never> {
            guard let (data, response) = try? await URLSession.shared.data(from: url) else {
                return .retryLater
            }
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: return NSImage(data: data).map(Outcome.image) ?? .missing
            case 404, 410: return .missing
            default: return .retryLater
            }
        }
        inFlight[url] = task
        let outcome = await task.value
        inFlight[url] = nil
        switch outcome {
        case .image(let image):
            images[url] = image
            return image
        case .missing:
            failedUntil[url] = .distantFuture
        case .retryLater:
            failedUntil[url] = Date().addingTimeInterval(Self.retryDelay)
        }
        return nil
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
