import AppKit
import Foundation
import OCCapture
import OCCore
import OCDesign
import OCPlatform
import Observation

/// Area/window/display selection state (CAP-01/02/03). The model owns
/// desktop-coordinate geometry; each display's view converts between
/// local view points and the desktop. All geometry snapshots are
/// immutable for the session: a target that disappears invalidates the
/// selection instead of remapping it.
@Observable
@MainActor
public final class SelectionModel {
    public let displays: [DisplaySnapshot]
    public let windows: [ShareableWindow]
    public let mainHeightPoints: CGFloat
    /// Frozen pixels per display (Quartz coverage = display frame).
    public let frozenFrames: [UInt32: CGImage]
    public let freezeBadgeVisible: Bool

    public var phase: SelectionPhase = .idle
    public var mode: OverlayMode = .area
    /// True for area-like region selection (area, scroll, text):
    /// drag-select with loupe, readout, and refine handles.
    public var isRegionMode: Bool {
        mode == .area || mode == .scroll || mode == .text || mode == .record
    }
    /// Current selection in AppKit desktop points.
    public var selectionAppKit: CGRect?
    public var hoverAppKit: CGPoint?
    public var hoverDisplayID: UInt32?
    public var snappedEdges: Set<SnapEdge> = []
    public var aspect: AspectPreset = .unconstrained
    /// Default drag release captures immediately; refine mode keeps the
    /// selection open with handles for adjustment + Return confirmation.
    public var refineAfterRelease = false
    /// Transient ⌘-held crosshair toggle, sampled by the host.
    public var commandHeld = false
    /// Sampled at confirmation: ⌃ held at release means capture & copy.
    public internal(set) var controlHeldAtConfirm = false
    /// Sampled at confirmation: ⇧ held at release skips the active
    /// capture preset for one shot. The session reads this flag when
    /// applying preset format/framing overrides at delivery.
    public internal(set) var shiftHeldAtConfirm = false
    /// Selection dimming opacity, carried from settings (30–60%).
    public var overlayDimOpacity = OCDesignTokens.Color.overlayDimOpacity

    public var onConfirm: ((SelectionResult, Bool) -> Void)?
    public var onCancel: (() -> Void)?

    private var dragStartAppKit: CGPoint?

    public init(
        displays: [DisplaySnapshot],
        windows: [ShareableWindow],
        mainHeightPoints: CGFloat,
        frozenFrames: [UInt32: CGImage] = [:],
        freezeBadgeVisible: Bool = false
    ) {
        self.displays = displays
        self.windows = windows
        self.mainHeightPoints = mainHeightPoints
        self.frozenFrames = frozenFrames
        self.freezeBadgeVisible = freezeBadgeVisible
    }

    // MARK: - Pointer

    public func pointerMoved(to local: CGPoint, in display: DisplaySnapshot) {
        let desktop = localToDesktop(local, in: display)
        hoverAppKit = desktop
        hoverDisplayID = display.displayID
    }

    public func pointerDown(at local: CGPoint, in display: DisplaySnapshot) {
        let desktop = localToDesktop(local, in: display)
        switch mode {
        case .area, .scroll, .text, .record:
            // Scroll, text, and record modes select a region exactly
            // like area mode; the session routes the confirmed
            // region to the scroll loop, the text recognizer, or
            // recording setup. In record mode a click without a drag
            // confirms the hovered window instead (see pointerUp).
            dragStartAppKit = desktop
            selectionAppKit = CGRect(origin: desktop, size: .zero)
            phase = .dragging
            snappedEdges = []
        case .window:
            if let window = hoveredWindow(at: desktop) {
                confirm(.window(window))
            }
        case .display:
            confirm(.display(displayID: display.displayID))
        }
    }

    public func pointerDragged(to local: CGPoint, in display: DisplaySnapshot) {
        guard phase == .dragging, let start = dragStartAppKit else {
            return
        }
        let desktop = localToDesktop(local, in: display)
        hoverAppKit = desktop
        var rect = normalizedRect(from: start, to: desktop)
        rect = aspect.apply(to: rect, outputScale: scale(at: desktop))
        rect = snap(rect)
        selectionAppKit = rect
    }

    public func pointerUp(controlHeld: Bool, shiftHeld: Bool = false) {
        controlHeldAtConfirm = controlHeld
        shiftHeldAtConfirm = shiftHeld
        guard phase == .dragging else {
            return
        }
        guard let selection = selectionAppKit, OCGeometry.isNonEmptyCaptureRect(selection) else {
            // Record mode: a click without a drag confirms the
            // hovered window as the record target.
            if mode == .record, let start = dragStartAppKit,
                let window = hoveredWindow(at: start)
            {
                phase = .idle
                selectionAppKit = nil
                dragStartAppKit = nil
                confirm(.window(window))
                return
            }
            cancelSelection()
            return
        }
        if refineAfterRelease {
            phase = .refine
        } else {
            confirm(.area(rectAppKit: selection))
        }
    }

    // MARK: - Keyboard

    /// Arrow-key nudge (1 output pixel; ⇧ = 10). Starts a keyboard
    /// selection when none exists.
    public func nudge(deltaX: Int, deltaY: Int, large: Bool) {
        ensureKeyboardSelection()
        guard let selection = selectionAppKit else {
            return
        }
        let step = CGFloat(large ? 10 : 1) / scale(at: center(of: selection)).pixelsPerPoint
        snappedEdges = []
        selectionAppKit = selection.offsetBy(dx: CGFloat(deltaX) * step, dy: CGFloat(deltaY) * step)
        phase = .refine
    }

    /// ⌥+arrows resize from the bottom-right corner.
    public func resizeKeyboard(deltaX: Int, deltaY: Int, large: Bool) {
        ensureKeyboardSelection()
        guard let selection = selectionAppKit else {
            return
        }
        let step = CGFloat(large ? 10 : 1) / scale(at: center(of: selection)).pixelsPerPoint
        var next = selection
        next.size.width = max(1, next.width + CGFloat(deltaX) * step)
        next.size.height = max(1, next.height + CGFloat(deltaY) * step)
        selectionAppKit = snap(next)
        phase = .refine
    }

    /// Direct selection replacement for resize handles. Snaps and keeps
    /// the refine phase.
    public func setSelection(_ rect: CGRect) {
        selectionAppKit = snap(rect)
        if phase == .idle {
            phase = .refine
        }
    }

    /// Applies an exact output size in pixels at the current selection
    /// center (or display center), anchoring the top-left.
    public func applyExactPixels(width: Int, height: Int) {
        guard width > 0, height > 0 else {
            return
        }
        let anchor = selectionAppKit?.origin ?? centerOfMainDisplay()
        let scale = scale(at: anchor)
        let factor = CGFloat(scale.pixelsPerPoint)
        setSelection(
            CGRect(
                x: anchor.x, y: anchor.y,
                width: CGFloat(width) / factor, height: CGFloat(height) / factor))
    }

    private func centerOfMainDisplay() -> CGPoint {
        let main = displays.first { $0.isMain } ?? displays.first
        guard let main else {
            return .zero
        }
        return CGPoint(x: main.frame.midX, y: main.frame.midY)
    }

    public func cancel() {
        onCancel?()
    }

    /// Keyboard mode switch (1–6): sets the mode and drops an
    /// in-progress drag so a half-drawn region never lands in a mode
    /// that cannot use it. A finished selection survives: region
    /// modes share it, and window/display modes ignore it until a
    /// region mode returns.
    public func switchMode(to next: OverlayMode) {
        mode = next
        dragStartAppKit = nil
        if phase == .dragging {
            phase = .idle
            selectionAppKit = nil
        }
    }

    // MARK: - Window hover

    // MARK: - Readout

    /// Live readout: output W×H while sizing, position while moving.
    public func readoutText() -> String {
        if let selection = selectionAppKit, OCGeometry.isNonEmptyCaptureRect(selection) {
            let scale = scale(at: center(of: selection))
            let pixels = OCPixelSize(points: selection.size, scale: scale)
            let rounded = pixels.roundedOut
            return "\(rounded.width) × \(rounded.height)"
        }
        if let hover = hoverAppKit {
            return "\(Int(hover.x)), \(Int(hover.y))"
        }
        return ""
    }

    // MARK: - Private

    func confirm(_ result: SelectionResult) {
        onConfirm?(result, controlHeldAtConfirm)
    }

    private func cancelSelection() {
        selectionAppKit = nil
        dragStartAppKit = nil
        phase = .idle
    }

    private func ensureKeyboardSelection() {
        if selectionAppKit == nil {
            let main = displays.first { $0.isMain } ?? displays.first
            if let main {
                let size = CGSize(width: 400, height: 300)
                let origin = CGPoint(
                    x: main.frame.midX - size.width / 2,
                    y: main.frame.midY - size.height / 2)
                selectionAppKit = CGRect(origin: origin, size: size)
                phase = .refine
            }
        }
    }

    private func normalizedRect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x), y: min(start.y, end.y),
            width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    private func center(of rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: rect.midY)
    }

    private func scale(at desktop: CGPoint) -> OCScale {
        OCScale(pixelsPerPoint: display(containing: desktop)?.scale ?? 1)
    }

    /// Snaps rect edges to screen and window edges within threshold.
    private func snap(_ rect: CGRect) -> CGRect {
        let threshold: CGFloat = 8
        var next = rect
        var snapped: Set<SnapEdge> = []
        let edges = snapEdges()
        for edge in edges.vertical {
            if abs(next.minX - edge) <= threshold {
                next.origin.x = edge
                snapped.insert(.minX)
            } else if abs(next.maxX - edge) <= threshold {
                next.size.width = edge - next.minX
                snapped.insert(.maxX)
            }
        }
        for edge in edges.horizontal {
            if abs(next.minY - edge) <= threshold {
                next.origin.y = edge
                snapped.insert(.minYEdge)
            } else if abs(next.maxY - edge) <= threshold {
                next.size.height = edge - next.minY
                snapped.insert(.maxYEdge)
            }
        }
        snappedEdges = snapped
        return next
    }

    private func snapEdges() -> (vertical: [CGFloat], horizontal: [CGFloat]) {
        var vertical: [CGFloat] = []
        var horizontal: [CGFloat] = []
        for display in displays {
            vertical.append(contentsOf: [display.frame.minX, display.frame.maxX])
            horizontal.append(contentsOf: [display.frame.minY, display.frame.maxY])
        }
        for window in windows where window.isOnScreen {
            let appKit = OCGeometry.quartzToAppKit(window.frameQuartzPoints, mainHeightPoints: mainHeightPoints)
            vertical.append(contentsOf: [appKit.minX, appKit.maxX])
            horizontal.append(contentsOf: [appKit.minY, appKit.maxY])
        }
        return (vertical, horizontal)
    }
}
