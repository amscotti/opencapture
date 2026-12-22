import OCBackground
import Testing

@testable import OCStudio

@Suite struct StudioBackgroundCacheTests {
    @Test func hitPromotesEntrySoLRUEvictsInsteadOfFIFO() throws {
        let cache = BackgroundLayerCache()
        let style = BackgroundStyle()
        let e1 = try #require(cache.layer(contentWidth: 64, contentHeight: 64, style: style))
        _ = try #require(cache.layer(contentWidth: 65, contentHeight: 64, style: style))
        _ = try #require(cache.layer(contentWidth: 66, contentHeight: 64, style: style))
        _ = try #require(cache.layer(contentWidth: 67, contentHeight: 64, style: style))
        // Touch width 64 so width 65 becomes the least recently used entry.
        let hit1 = try #require(cache.layer(contentWidth: 64, contentHeight: 64, style: style))
        #expect(hit1 === e1)
        // Adding a 5th entry should evict 65, keeping 64 cached.
        _ = try #require(cache.layer(contentWidth: 68, contentHeight: 64, style: style))
        let stillCached = try #require(cache.layer(contentWidth: 64, contentHeight: 64, style: style))
        #expect(stillCached === e1)
    }
}
