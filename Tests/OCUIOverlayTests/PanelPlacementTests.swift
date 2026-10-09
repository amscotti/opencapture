import CoreGraphics
import Testing

@testable import OCUIOverlay

@Suite struct PanelPlacementTests {
    @Test func progressPanelClearsSelectedContentAndStaysUsable() {
        let usable = CGRect(x: 0, y: 40, width: 1440, height: 860)
        let selected = CGRect(x: 400, y: 260, width: 500, height: 440)
        let panel = PanelPlacement.frame(size: CGSize(width: 300, height: 210), in: usable, avoiding: selected)
        #expect(usable.contains(panel), "CAP-04: scrolling controls must stay on screen")
        #expect(!panel.intersects(selected), "Automatic events must not land on the progress panel")
    }

    @Test func largeSelectionUsesBoundedCornerInsteadOfTargetCenter() {
        let usable = CGRect(x: -1280, y: -700, width: 1280, height: 900)
        let panel = PanelPlacement.frame(size: CGSize(width: 300, height: 210), in: usable, avoiding: usable)
        #expect(usable.contains(panel))
        #expect(!panel.contains(CGPoint(x: usable.midX, y: usable.midY)))
    }

    @Test func oversizedPanelIsConstrainedToVisibleDisplay() {
        let usable = CGRect(x: 100, y: 80, width: 640, height: 480)
        let panel = PanelPlacement.frame(size: CGSize(width: 900, height: 800), in: usable, avoiding: nil)
        #expect(usable.contains(panel))
    }
}
