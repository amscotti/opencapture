import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import OCCore
import OCRecording

/// Proxy preview through the common render graph. Requests carry a
/// generation: a newer request cancels stale renders instead of
/// queueing every inspector change. The frame cache is bounded; long
/// projects page thumbnails through the same bound.
public actor StudioPreviewService {
    /// Maximum cached preview frames (proxy scale).
    public static let maxCachedFrames = 24
    /// Proxy long edge for interactive preview.
    public static let proxyLongEdge = 960.0

    private var generation = 0
    private var cache: [(key: String, image: CGImage)] = []
    private var providers: PreviewProviders?
    /// Latest in-flight detached render; cancelled when a newer scrub
    /// request supersedes it.
    private var renderTask: Task<CGImage?, Never>?

    public init() {}

    public struct PreviewProviders: Sendable {
        public var screenURL: URL
        public var cameraURL: URL?
        public var backgroundAssets: [String: CGImage]

        public init(
            screenURL: URL,
            cameraURL: URL? = nil,
            backgroundAssets: [String: CGImage] = [:]
        ) {
            self.screenURL = screenURL
            self.cameraURL = cameraURL
            self.backgroundAssets = backgroundAssets
        }
    }

    public func configure(providers: PreviewProviders) {
        self.providers = providers
        cache.removeAll()
        generation += 1
    }

    public func setBackgroundAssets(_ assets: [String: CGImage]) {
        guard var current = providers else { return }
        current.backgroundAssets = assets
        providers = current
        cache.removeAll()
        generation += 1
    }

    /// Next request generation. In-flight renders from older
    /// generations discard their results.
    public func nextGeneration() -> Int {
        generation += 1
        return generation
    }

    /// Renders one proxy frame, or nil when the request is stale, the
    /// time is uncovered, or no frame decodes. Pure graph work runs
    /// off the actor via a cancellable renderer: a superseded scrub
    /// request stops decoding instead of queuing behind every earlier
    /// one (§5.10 scrub budget).
    public func frame(
        document: StudioProjectDocument,
        journal: EventJournal,
        timelineTime: Double,
        generation: Int
    ) async -> CGImage? {
        guard generation == self.generation, let providers else {
            return nil
        }
        let key = cacheKey(document: document, time: timelineTime)
        if let hit = cache.first(where: { $0.key == key }) {
            return hit.image
        }
        let providersCopy = providers
        renderTask?.cancel()
        let task = Task.detached(priority: .userInitiated) {
            StudioPreviewService.renderDetached(
                document: document, journal: journal, timelineTime: timelineTime,
                providers: providersCopy)
        }
        renderTask = task
        let image = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        renderTask = nil
        guard generation == self.generation, !Task.isCancelled else {
            return nil
        }
        if let image {
            cache.append((key: key, image: image))
            if cache.count > Self.maxCachedFrames {
                cache.removeFirst(cache.count - Self.maxCachedFrames)
            }
        }
        return image
    }

    public func dropCache() {
        cache.removeAll()
    }

    nonisolated static func renderDetached(
        document: StudioProjectDocument,
        journal: EventJournal,
        timelineTime: Double,
        providers: PreviewProviders
    ) -> CGImage? {
        let segments = StudioTimeMap.normalized(document.segments)
        guard StudioTimeMap.sourceTime(at: timelineTime, segments: segments) != nil else {
            return nil
        }
        let longEdge = max(Double(document.source.width), Double(document.source.height))
        let proxyScale = longEdge > 0 ? min(Self.proxyLongEdge / longEdge, 1) : 1
        let maxDecode = CGSize(width: Self.proxyLongEdge, height: Self.proxyLongEdge)
        let inputs = StudioFrameInputs(
            document: document, timelineTime: timelineTime, journal: journal,
            screenFrame: { sourceTime in
                frameAt(url: providers.screenURL, time: sourceTime, maximumSize: maxDecode)
            },
            cameraFrame: { sourceTime in
                guard let cameraURL = providers.cameraURL else {
                    return nil
                }
                return frameAt(url: cameraURL, time: sourceTime, maximumSize: maxDecode)
            },
            proxyScale: proxyScale,
            backgroundAssets: providers.backgroundAssets)
        return StudioRenderGraph.render(inputs)
    }

    /// Exact-frame read for scrub/preview providers, reusing a cached
    /// `AVAssetImageGenerator` per `(url, maximumSize)` for responsive scrubbing.
    public nonisolated static func frameAt(
        url: URL, time: Double, maximumSize: CGSize = .zero
    ) -> CGImage? {
        let entry = PreviewGeneratorPool.shared.entry(for: url, maximumSize: maximumSize)
        var actual = CMTime.zero
        return entry.lock.withLock {
            try? entry.generator.copyCGImage(
                at: CMTime(seconds: time, preferredTimescale: 600), actualTime: &actual)
        }
    }

    private func cacheKey(document: StudioProjectDocument, time: Double) -> String {
        var hasher = Hasher()
        hasher.combine(document)
        hasher.combine(time.bitPattern)
        if case .customImage(let assetName) = document.background.style?.fill,
            let asset = providers?.backgroundAssets[assetName]
        {
            hasher.combine(ObjectIdentifier(asset))
        }
        return String(hasher.finalize())
    }
}

/// Thread-safe bounded LRU cache of `AVAssetImageGenerator` instances so
/// repeated scrub/preview reads avoid recreating decoders every frame.
/// Each entry owns an `NSLock` because `AVAssetImageGenerator.copyCGImage`
/// is not safe to invoke concurrently on one instance.
private final class PreviewGeneratorPool: @unchecked Sendable {
    static let shared = PreviewGeneratorPool()

    struct Key: Hashable {
        let path: String
        let width: Int
        let height: Int
    }

    final class Entry: @unchecked Sendable {
        let key: Key
        let generator: AVAssetImageGenerator
        let lock = NSLock()

        init(key: Key, generator: AVAssetImageGenerator) {
            self.key = key
            self.generator = generator
        }
    }

    private let lock = NSLock()
    private var entries: [Entry] = []
    private let limit = 8

    func entry(for url: URL, maximumSize: CGSize) -> Entry {
        let key = Key(path: url.path, width: Int(maximumSize.width), height: Int(maximumSize.height))
        return lock.withLock {
            if let index = entries.firstIndex(where: { $0.key == key }) {
                let existing = entries.remove(at: index)
                entries.append(existing)
                return existing
            }
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            if maximumSize.width > 0, maximumSize.height > 0 {
                generator.maximumSize = maximumSize
            }
            let created = Entry(key: key, generator: generator)
            entries.append(created)
            if entries.count > limit {
                entries.removeFirst(entries.count - limit)
            }
            return created
        }
    }
}

/// Bounded thumbnail strip for the timeline. Long projects request
/// thumbnails in pages; the model never holds more than one page plus
/// the visible window.
public struct StudioThumbnailPlan: Sendable, Equatable {
    /// Maximum thumbnails per page.
    public static let pageSize = 60

    public var timelineDuration: Double
    public var page: Int

    public init(timelineDuration: Double, page: Int = 0) {
        self.timelineDuration = timelineDuration
        self.page = page
    }

    /// Timeline times for this page's thumbnails (evenly spaced,
    /// clamped into the duration).
    public var times: [Double] {
        guard timelineDuration > 0 else {
            return []
        }
        let total = pageCount
        guard page < total else {
            return []
        }
        let perPage = Double(Self.pageSize)
        let start = Double(page) * perPage / Double(total * Self.pageSize) * timelineDuration
        let end = Double(page + 1) * perPage / Double(total * Self.pageSize) * timelineDuration
        return (0..<Self.pageSize).map { index in
            min(start + (end - start) * (Double(index) + 0.5) / perPage, timelineDuration)
        }
    }

    /// Page count for the duration at a target density of one
    /// thumbnail per 5 timeline seconds (minimum one page).
    public var pageCount: Int {
        max(Int((timelineDuration / 5).rounded(.up) / Double(Self.pageSize)), 1)
    }
}
