import AppKit
import CoreGraphics
import Foundation
import OCCapture
import OCCore
import OCExport
import OCPlatform
import OCUIOverlay
import TestSupport
import Testing

@MainActor
private func selectionModel() -> SelectionModel {
    let main = DisplaySnapshot(
        displayID: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 2, isMain: true)
    return SelectionModel(displays: [main], windows: [], mainHeightPoints: 800)
}

@MainActor
private func mainDisplay() -> DisplaySnapshot {
    DisplaySnapshot(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 2, isMain: true)
}

@Suite struct SelectionModelTests {
    @Test @MainActor func displayConfirmationDoesNotCaptureAStaleArea() {
        let model = selectionModel()
        model.setSelection(CGRect(x: 100, y: 100, width: 200, height: 100))
        model.switchMode(to: .display)
        var confirmed: SelectionResult?
        model.onConfirm = { result, _ in confirmed = result }
        model.confirmKeyboard(controlHeld: false)
        #expect(confirmed == .display(displayID: 1), "CAP-05: Return must honor the selected output mode")
    }

    @Test @MainActor func recordingRegionsUseTheAreaSelectionChrome() {
        let model = selectionModel()
        model.switchMode(to: .record)
        #expect(model.isRegionMode, "REC-01: recording area drags must display selection/readout/handles")
    }

    @Test @MainActor func dragReleaseConfirmsByDefault() {
        let model = selectionModel()
        let display = mainDisplay()
        var confirmed: SelectionResult?
        model.onConfirm = { result, _ in confirmed = result }
        model.pointerDown(at: CGPoint(x: 100, y: 100), in: display)
        model.pointerDragged(to: CGPoint(x: 300, y: 200), in: display)
        model.pointerUp(controlHeld: false)
        if case .area(let rect) = confirmed {
            #expect(rect.width == 200)
            #expect(rect.height == 100)
        } else {
            Issue.record("expected area confirmation")
        }
    }

    @Test @MainActor func refineModeKeepsSelectionOpen() {
        let model = selectionModel()
        model.refineAfterRelease = true
        let display = mainDisplay()
        var confirmed = false
        model.onConfirm = { _, _ in confirmed = true }
        model.pointerDown(at: CGPoint(x: 100, y: 100), in: display)
        model.pointerDragged(to: CGPoint(x: 300, y: 200), in: display)
        model.pointerUp(controlHeld: false)
        #expect(!confirmed)
        #expect(model.phase == .refine)
        model.confirmKeyboard(controlHeld: false)
        #expect(confirmed)
    }

    @Test @MainActor func recordDragConfirmsArea() {
        let model = selectionModel()
        model.switchMode(to: .record)
        let display = mainDisplay()
        var confirmed: SelectionResult?
        model.onConfirm = { result, _ in confirmed = result }
        model.pointerDown(at: CGPoint(x: 100, y: 100), in: display)
        model.pointerDragged(to: CGPoint(x: 300, y: 200), in: display)
        model.pointerUp(controlHeld: false)
        if case .area(let rect) = confirmed {
            #expect(rect.width == 200)
            #expect(rect.height == 100)
        } else {
            Issue.record("expected area confirmation")
        }
    }

    @Test @MainActor func recordClickConfirmsHoveredWindow() {
        let main = DisplaySnapshot(
            displayID: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 2, isMain: true)
        let window = ShareableWindow(
            windowID: 42, title: "Safari", appBundleID: "com.apple.Safari", appName: "Safari",
            frameQuartzPoints: CGRect(x: 50, y: 50, width: 200, height: 200),
            isOnScreen: true, layer: 0)
        let model = SelectionModel(displays: [main], windows: [window], mainHeightPoints: 800)
        model.switchMode(to: .record)
        var confirmed: SelectionResult?
        model.onConfirm = { result, _ in confirmed = result }
        // Local (100,100) → desktop (100,700) → quartz (100,100): inside the window.
        model.pointerDown(at: CGPoint(x: 100, y: 100), in: main)
        model.pointerUp(controlHeld: false)
        if case .window(let picked) = confirmed {
            #expect(picked.windowID == 42)
        } else {
            Issue.record("expected window confirmation")
        }
    }

    @Test @MainActor func emptyDragCancelsWithoutConfirming() {
        let model = selectionModel()
        let display = mainDisplay()
        var confirmed = false
        model.onConfirm = { _, _ in confirmed = true }
        model.pointerDown(at: CGPoint(x: 100, y: 100), in: display)
        model.pointerUp(controlHeld: false)
        #expect(!confirmed)
        #expect(model.phase == .idle)
    }

    @Test @MainActor func controlHeldAtReleaseIsReported() {
        let model = selectionModel()
        let display = mainDisplay()
        var copyRequested = false
        model.onConfirm = { _, controlHeld in copyRequested = controlHeld }
        model.pointerDown(at: CGPoint(x: 100, y: 100), in: display)
        model.pointerDragged(to: CGPoint(x: 300, y: 200), in: display)
        model.pointerUp(controlHeld: true)
        #expect(copyRequested)
    }

    @Test @MainActor func shiftHeldIsSampledAtConfirm() {
        let model = selectionModel()
        let display = mainDisplay()
        #expect(!model.shiftHeldAtConfirm)
        model.pointerDown(at: CGPoint(x: 100, y: 100), in: display)
        model.pointerDragged(to: CGPoint(x: 300, y: 200), in: display)
        model.pointerUp(controlHeld: false, shiftHeld: true)
        #expect(model.shiftHeldAtConfirm)
    }

    @Test @MainActor func shiftHeldDefaultsToFalse() {
        let model = selectionModel()
        let display = mainDisplay()
        model.pointerDown(at: CGPoint(x: 100, y: 100), in: display)
        model.pointerDragged(to: CGPoint(x: 300, y: 200), in: display)
        model.pointerUp(controlHeld: false)
        #expect(!model.shiftHeldAtConfirm)
        model.refineAfterRelease = true
        model.pointerDown(at: CGPoint(x: 100, y: 100), in: display)
        model.pointerDragged(to: CGPoint(x: 300, y: 200), in: display)
        model.pointerUp(controlHeld: false, shiftHeld: true)
        #expect(model.phase == .refine)
        model.confirmKeyboard(controlHeld: false, shiftHeld: false)
        #expect(!model.shiftHeldAtConfirm)
    }

    @Test @MainActor func nudgeMovesOneOutputPixel() {
        let model = selectionModel()
        model.setSelection(CGRect(x: 100, y: 100, width: 200, height: 100))
        model.nudge(deltaX: 1, deltaY: 0, large: false)
        // 1 output pixel at 2x is half a point.
        #expect(model.selectionAppKit?.origin.x == 100.5)
        model.nudge(deltaX: 0, deltaY: 1, large: true)
        #expect(model.selectionAppKit?.origin.y == 105)
    }

    @Test @MainActor func arrowWithoutSelectionStartsKeyboardSelection() {
        let model = selectionModel()
        #expect(model.selectionAppKit == nil)
        model.nudge(deltaX: 1, deltaY: 0, large: false)
        #expect(model.selectionAppKit != nil)
        #expect(model.phase == .refine)
    }

    @Test @MainActor func resizeKeyboardGrowsSelection() {
        let model = selectionModel()
        model.setSelection(CGRect(x: 100, y: 100, width: 200, height: 100))
        model.resizeKeyboard(deltaX: 2, deltaY: 0, large: false)
        #expect(model.selectionAppKit?.width == 201)
    }

    @Test @MainActor func edgesSnapToScreenBounds() {
        let model = selectionModel()
        let display = mainDisplay()
        model.pointerDown(at: CGPoint(x: 100, y: 100), in: display)
        // Drag to 4pt from the right edge (x=1000): snaps to 1000.
        model.pointerDragged(to: CGPoint(x: 996, y: 200), in: display)
        #expect(model.selectionAppKit?.maxX == 1000)
        #expect(model.snappedEdges.contains(.maxX))
    }

    @Test @MainActor func aspectRatioConstrainsDrag() {
        let model = selectionModel()
        model.aspect = .ratio(width: 1, height: 1)
        let display = mainDisplay()
        model.pointerDown(at: CGPoint(x: 100, y: 100), in: display)
        model.pointerDragged(to: CGPoint(x: 300, y: 150), in: display)
        let selection = model.selectionAppKit
        #expect(selection?.width == selection?.height)
    }

    @Test @MainActor func exactPixelsSizesAtDisplayScale() {
        let model = selectionModel()
        model.setSelection(CGRect(x: 100, y: 100, width: 10, height: 10))
        model.applyExactPixels(width: 400, height: 200)
        // 2x display: 400x200 px = 200x100 pt.
        #expect(model.selectionAppKit?.size == CGSize(width: 200, height: 100))
    }

    @Test @MainActor func readoutShowsPixelsWhileSizing() {
        let model = selectionModel()
        model.setSelection(CGRect(x: 100, y: 100, width: 200, height: 100))
        #expect(model.readoutText() == "400 × 200")
    }

    @Test @MainActor func coordinateConversionRoundTrips() {
        let model = selectionModel()
        let display = mainDisplay()
        let local = CGPoint(x: 100, y: 100)
        let desktop = model.localToDesktop(local, in: display)
        #expect(desktop == CGPoint(x: 100, y: 700))
        let back = CGPoint(x: desktop.x - display.frame.minX, y: display.frame.maxY - desktop.y)
        #expect(back == local)
    }
}

@Suite struct LoupeSamplerTests {
    @Test func loupeMagnifiesCenterPixel() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let sampled = try #require(
            LoupeSampler.sample(
                frozen: card, centerPixels: CGPoint(x: 16, y: 16), diameter: 40, zoom: 8))
        #expect(sampled.width == 40)
        // Center of the top-left (red) quadrant stays red under zoom.
        let pixel = try #require(SyntheticCaptureImage.pixel(sampled, pointX: 20, pointY: 20))
        #expect(pixel.red == 255)
        #expect(pixel.green == 0)
    }

    @Test func loupeOutsideFrameReturnsNil() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        #expect(LoupeSampler.sample(frozen: card, centerPixels: CGPoint(x: 500, y: 500), diameter: 40, zoom: 8) == nil)
        #expect(LoupeSampler.sample(frozen: nil, centerPixels: .zero, diameter: 40, zoom: 8) == nil)
    }
}

@Suite struct OverlayCatalogTests {
    @Test func catalogCoversEveryKey() throws {
        let url = try #require(OCUIOverlayBundle.bundle.url(forResource: "Localizable", withExtension: "xcstrings"))
        let data = try Data(contentsOf: url)
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        for key in OCOverlayStrings.allKeys {
            #expect(strings[key] != nil, "missing catalog key \(key)")
        }
        #expect(Set(strings.keys) == Set(OCOverlayStrings.allKeys))
    }
}

@Suite struct SwipeDismissTests {
    @Test @MainActor func swipeFiresCallback() throws {
        let view = SwipeDismissNSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        var fired = false
        view.onSwipe = { fired = true }
        // AppKit offers no public swipe-event factory; the override
        // ignores the payload, so any event exercises the callback.
        // Real two-finger delivery is reviewer-verified in QA.
        let event = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0))
        view.swipe(with: event)
        #expect(fired)
    }

    @Test @MainActor func targetFindsCardUnderPoint() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 300),
            styleMask: [.borderless], backing: .buffered, defer: false)
        let content = try #require(window.contentView)
        let card = SwipeDismissNSView(frame: NSRect(x: 50, y: 50, width: 100, height: 100))
        content.addSubview(card)
        let inside = SwipeDismissNSView.target(in: content, windowPoint: NSPoint(x: 100, y: 100))
        #expect(inside === card)
        let outside = SwipeDismissNSView.target(in: content, windowPoint: NSPoint(x: 10, y: 10))
        #expect(outside == nil)
    }
}
