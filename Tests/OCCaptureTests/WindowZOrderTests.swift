import CoreGraphics
import Testing

@testable import OCCapture

@Suite("Window z-order")
struct WindowZOrderTests {
    private func window(_ id: UInt32, onScreen: Bool = true) -> ShareableWindow {
        ShareableWindow(
            windowID: id, title: nil, appBundleID: nil, appName: nil,
            frameQuartzPoints: CGRect(x: 0, y: 0, width: 500, height: 500),
            isOnScreen: onScreen, layer: 0)
    }

    @Test("Front-to-back order follows the desktop list, not input order")
    func followsDesktopOrder() {
        let windows = [window(10), window(30), window(20)]
        let ordered = WindowZOrder.frontToBack(windows: windows, desktopOrder: [30, 20, 10])
        #expect(ordered.map(\.windowID) == [30, 20, 10])
    }

    @Test("The topmost containing window wins a hover hit test")
    func topmostWinsHitTest() {
        // Input order deliberately buries the topmost window.
        let windows = [window(10), window(30), window(20)]
        let ordered = WindowZOrder.frontToBack(windows: windows, desktopOrder: [30, 20, 10])
        let hit = WindowDiscovery.window(at: CGPoint(x: 100, y: 100), in: ordered)
        #expect(hit?.windowID == 30)
    }

    @Test("Windows missing from the desktop order keep relative order at the back")
    func unknownIDsSinkStably() {
        let windows = [window(7), window(30), window(8)]
        let ordered = WindowZOrder.frontToBack(windows: windows, desktopOrder: [30])
        #expect(ordered.map(\.windowID) == [30, 7, 8])
    }

    @Test("Empty desktop order preserves input")
    func emptyOrderPreservesInput() {
        let windows = [window(3), window(1)]
        let ordered = WindowZOrder.frontToBack(windows: windows, desktopOrder: [])
        #expect(ordered.map(\.windowID) == [3, 1])
    }

    @Test("Duplicate desktop entries use the first rank")
    func duplicateOrderEntries() {
        let windows = [window(5), window(6)]
        let ordered = WindowZOrder.frontToBack(windows: windows, desktopOrder: [6, 5, 6])
        #expect(ordered.map(\.windowID) == [6, 5])
    }
}
