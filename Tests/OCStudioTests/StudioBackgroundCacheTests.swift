import OCBackground
import Testing

@testable import OCStudio

@Suite struct StudioBackgroundCacheTests {
    @Test func hitPromotesEntrySoLRUEvictsInsteadOfFIFO() throws {
        let cache = BackgroundLayerCache()
        let style = BackgroundStyle()
        let firstEntry = try #require(cache.layer(contentWidth: 64, contentHeight: 64, style: style))
        _ = try #require(cache.layer(contentWidth: 65, contentHeight: 64, style: style))
        _ = try #require(cache.layer(contentWidth: 66, contentHeight: 64, style: style))
        _ = try #require(cache.layer(contentWidth: 67, contentHeight: 64, style: style))
        // Touch width 64 so width 65 becomes the least recently used entry.
        let hit1 = try #require(cache.layer(contentWidth: 64, contentHeight: 64, style: style))
        #expect(hit1 === firstEntry)
        // Adding a 5th entry should evict 65, keeping 64 cached.
        _ = try #require(cache.layer(contentWidth: 68, contentHeight: 64, style: style))
        let stillCached = try #require(cache.layer(contentWidth: 64, contentHeight: 64, style: style))
        #expect(stillCached === firstEntry)
    }

    @Test func removeAllClearsCachedEntriesAndShadowFreeBuildsDirectly() throws {
        let cache = BackgroundLayerCache()
        let flat = BackgroundStyle(
            fill: .color(red: 0.1, green: 0.2, blue: 0.3, alpha: 1), padding: 16,
            contentCornerRadius: 0, shadowRadius: 0, shadowOpacity: 0, shadowOffsetY: 0)
        let entry = try #require(cache.layer(contentWidth: 64, contentHeight: 48, style: flat))
        #expect(entry.canvasWidth == 96)
        #expect(entry.canvasHeight == 80)
        #expect(entry.cornerMaskCI == nil)
        #expect(cache.count == 1)
        cache.removeAll()
        #expect(cache.isEmpty)
        let rebuilt = try #require(cache.layer(contentWidth: 64, contentHeight: 48, style: flat))
        #expect(rebuilt !== entry)
    }
}
