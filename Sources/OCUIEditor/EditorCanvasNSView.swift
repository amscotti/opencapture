import AppKit
import CoreGraphics
import Foundation
import OCDesign

/// Pointer events from the canvas surface, in canvas coordinates with
/// the press-time modifier flags. The Quartz screen point backs the
/// eyedropper's off-canvas screen sampling.
struct CanvasPointerEvent {
    var point: CGPoint
    var screenQuartzPoint: CGPoint
    var shiftHeld: Bool
    var commandHeld: Bool
    var optionHeld: Bool
    var clickCount: Int
}

/// One canvas object exposed to assistive tech: its stable ID, the
/// localized label (kind plus selection state), and its canvas-space
/// bounds. Frames resolve lazily so scrolling and zoom never stale
/// the exposed geometry.
struct CanvasAccessibilityObject: Equatable {
    var id: UUID
    var label: String
    var canvasRect: CGRect
}

/// One exposed object element. VoiceOver navigates these as the
/// canvas's children; pressing one selects it on the canvas. Frames
/// are cached screen rects refreshed by the surface, so element
/// queries never touch view geometry off the main thread.
final class CanvasObjectElement: NSAccessibilityElement {
    var objectID = UUID()
    var objectLabel = ""
    /// Canvas-space bounds (plain data); the surface resolves these
    /// to screen frames on refresh.
    var canvasRect = CGRect.zero
    var screenFrame = CGRect.zero
    weak var parentView: NSView?
    var onPress: ((UUID) -> Void)?

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .image
    }

    override func accessibilityLabel() -> String? {
        objectLabel
    }

    override func accessibilityIdentifier() -> String? {
        objectID.uuidString
    }

    override func accessibilityFrame() -> CGRect {
        screenFrame
    }

    override func accessibilityParent() -> Any? {
        parentView
    }

    override func accessibilityActionNames() -> [NSAccessibility.Action] {
        [.press]
    }

    override func accessibilityPerformPress() -> Bool {
        // Selection runs on the main thread; off-thread presses fail
        // closed rather than hopping executors.
        guard Thread.isMainThread else {
            return false
        }
        onPress?(objectID)
        return true
    }
}

/// AppKit canvas surface: draws the checkerboard and the rendered
/// image, forwards pointer events in canvas coordinates, and shows the
/// per-tool cursor. Selection rings, handles, guides, and text editing
/// are SwiftUI overlays positioned in the same space. The surface is
/// also the canvas accessibility container: it exposes every object as
/// a child element and announces selection changes.
final class EditorCanvasNSView: NSView, NSUserInterfaceValidations {
    var image: CGImage? {
        didSet {
            guard image !== oldValue else {
                return
            }
            cachedNSImage = image.map {
                NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
            }
            needsDisplay = true
        }
    }

    private var cachedNSImage: NSImage?

    var geometryProvider: () -> CanvasGeometry?
    var onPress: (CanvasPointerEvent) -> Void
    var onDrag: (CanvasPointerEvent) -> Void
    var onRelease: (CanvasPointerEvent) -> Void
    var cursorProvider: () -> NSCursor
    /// Standard Edit actions, so ⌘C/⌘X/⌘V/⌘A/Delete work through the
    /// main menu on the object selection. Undo/redo route through the
    /// window's UndoManager, which the model keeps in lockstep.
    var onCopy: () -> Void = {}
    var onPaste: () -> Void = {}
    var onCut: () -> Void = {}
    var onSelectAll: () -> Void = {}
    var onDelete: () -> Void = {}
    var canCopyOrCut: () -> Bool = { false }
    var canPaste: () -> Bool = { false }
    /// Objects exposed as accessibility children, in render order.
    /// Rebuilt by the representable on every update; element identity
    /// is stable while the snapshot is unchanged.
    var accessibilityObjects: [CanvasAccessibilityObject] = [] {
        didSet {
            guard accessibilityObjects != oldValue else {
                return
            }
            rebuildAccessibilityElements()
        }
    }
    /// Summary exposed as the canvas value ("N objects, M selected").
    var accessibilitySummary = ""
    /// VoiceOver press on a child selects that object on the canvas.
    var onAccessibilitySelect: ((UUID) -> Void)?

    private var pressed = false
    private var objectElements: [CanvasObjectElement] = []
    private var lastAnnouncedSelection: Set<UUID> = []

    init(
        geometryProvider: @escaping () -> CanvasGeometry?,
        onPress: @escaping (CanvasPointerEvent) -> Void,
        onDrag: @escaping (CanvasPointerEvent) -> Void,
        onRelease: @escaping (CanvasPointerEvent) -> Void,
        cursorProvider: @escaping () -> NSCursor
    ) {
        self.geometryProvider = geometryProvider
        self.onPress = onPress
        self.onDrag = onDrag
        self.onRelease = onRelease
        self.cursorProvider = cursorProvider
        super.init(frame: .zero)
        // macOS 14+ leaves clipsToBounds off by default; keep the
        // checkerboard inside the canvas bounds when AppKit widens
        // dirtyRect to an enclosing container.
        clipsToBounds = true
        // Scrolling moves this view inside the clip view; frame-change
        // posts keep the cached accessibility frames honest.
        postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(accessibilityGeometryDidChange(_:)),
            name: NSView.frameDidChangeNotification, object: self)
        NotificationCenter.default.addObserver(
            self, selector: #selector(accessibilityGeometryDidChange(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(
            self, name: NSWindow.didMoveNotification, object: nil)
        NotificationCenter.default.removeObserver(
            self, name: NSWindow.didResizeNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(
                self, selector: #selector(accessibilityGeometryDidChange(_:)),
                name: NSWindow.didMoveNotification, object: window)
            NotificationCenter.default.addObserver(
                self, selector: #selector(accessibilityGeometryDidChange(_:)),
                name: NSWindow.didResizeNotification, object: window)
        }
        refreshAccessibilityFrames()
    }

    @objc private func accessibilityGeometryDidChange(_ note: Notification) {
        refreshAccessibilityFrames()
    }

    override var isFlipped: Bool {
        true
    }

    override var acceptsFirstResponder: Bool {
        true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: cursorProvider())
    }

    private static let checkerPatternColor: NSColor = {
        let cell = CGFloat(OCDesignTokens.Editor.checkerCell)
        let tile = NSImage(size: NSSize(width: cell * 2, height: cell * 2), flipped: true) { _ in
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: cell * 2, height: cell * 2).fill()
            NSColor(calibratedRed: 0.788, green: 0.8, blue: 0.82, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: cell, height: cell).fill()
            NSRect(x: cell, y: cell, width: cell, height: cell).fill()
            return true
        }
        return NSColor(patternImage: tile)
    }()

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let clipped = dirtyRect.intersection(bounds)
        guard !clipped.isNull, !clipped.isEmpty else {
            return
        }
        drawChecker(in: clipped)
        if let cachedNSImage {
            NSGraphicsContext.current?.imageInterpolation = .high
            let rect = CGRect(origin: .zero, size: bounds.size)
            cachedNSImage.draw(in: rect)
        }
    }

    private func drawChecker(in rect: NSRect) {
        NSGraphicsContext.current?.patternPhase = .zero
        Self.checkerPatternColor.setFill()
        rect.fill()
    }

    private func canvasPoint(for event: NSEvent) -> CGPoint? {
        guard let geometry = geometryProvider() else {
            return nil
        }
        let location = convert(event.locationInWindow, from: nil)
        // The surface frame is exactly the displayed image: the image
        // origin in surface space is zero.
        return geometry.viewToCanvas(location)
    }

    private func pointerEvent(for event: NSEvent, at point: CGPoint) -> CanvasPointerEvent {
        let flags = event.modifierFlags
        // convertToScreen already yields bottom-left-origin screen
        // coordinates, which match Quartz display space.
        let screenPoint =
            window?.convertToScreen(NSRect(origin: event.locationInWindow, size: .zero)).origin
            ?? .zero
        return CanvasPointerEvent(
            point: point,
            screenQuartzPoint: screenPoint,
            shiftHeld: flags.contains(.shift),
            commandHeld: flags.contains(.command),
            optionHeld: flags.contains(.option),
            clickCount: event.clickCount)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let point = canvasPoint(for: event) else {
            return
        }
        pressed = true
        onPress(pointerEvent(for: event, at: point))
    }

    override func mouseDragged(with event: NSEvent) {
        guard pressed, let point = canvasPoint(for: event) else {
            return
        }
        onDrag(pointerEvent(for: event, at: point))
    }

    override func mouseUp(with event: NSEvent) {
        guard pressed else {
            return
        }
        pressed = false
        guard let point = canvasPoint(for: event) else {
            return
        }
        onRelease(pointerEvent(for: event, at: point))
    }

    // Only selectAll is declared on NSResponder; the rest are plain
    // actions the menu bar still reaches through the responder chain.
    @IBAction func copy(_ sender: Any?) {
        onCopy()
    }

    @IBAction func paste(_ sender: Any?) {
        onPaste()
    }

    @IBAction func cut(_ sender: Any?) {
        onCut()
    }

    override func selectAll(_ sender: Any?) {
        onSelectAll()
    }

    @IBAction func delete(_ sender: Any?) {
        onDelete()
    }

    func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(copy(_:)), #selector(cut(_:)), #selector(delete(_:)):
            return canCopyOrCut()
        case #selector(paste(_:)):
            return canPaste()
        default:
            return true
        }
    }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .group
    }

    override func accessibilityLabel() -> String? {
        EditorStrings.canvasLabel
    }

    override func accessibilityHelp() -> String? {
        EditorStrings.canvasHint
    }

    override func accessibilityValue() -> Any? {
        accessibilitySummary
    }

    override func accessibilityChildren() -> [Any]? {
        objectElements.isEmpty ? nil : objectElements
    }

    /// Refreshes the exposed summary and announces selection changes.
    /// Called by the representable with the live model state; kinds
    /// maps object IDs to their localized kind names. Frames refresh
    /// here too, so zoom and re-render never stale them.
    func updateAccessibility(summary: String, selection: Set<UUID>, kinds: [UUID: String]) {
        accessibilitySummary = summary
        refreshAccessibilityFrames()
        guard selection != lastAnnouncedSelection else {
            return
        }
        lastAnnouncedSelection = selection
        let message: String
        if selection.isEmpty {
            message = EditorStrings.canvasSelectionCleared
        } else if selection.count == 1, let id = selection.first, let kind = kinds[id] {
            message = String(format: EditorStrings.canvasSelected, kind)
        } else {
            message = String(format: EditorStrings.canvasMultiSelected, selection.count)
        }
        NSAccessibility.post(
            element: self, notification: .announcementRequested,
            userInfo: [.announcement: message])
    }

    private func rebuildAccessibilityElements() {
        objectElements = accessibilityObjects.map { object in
            let element = CanvasObjectElement()
            element.objectID = object.id
            element.objectLabel = object.label
            element.canvasRect = object.canvasRect
            element.parentView = self
            element.onPress = { [weak self] id in self?.onAccessibilitySelect?(id) }
            return element
        }
        refreshAccessibilityFrames()
    }

    /// Resolves cached screen frames from the live geometry. Runs on
    /// rebuild, on every representable update, and when scrolling,
    /// window moves, or screen changes move the surface.
    private func refreshAccessibilityFrames() {
        guard let geometry = geometryProvider() else {
            for element in objectElements {
                element.screenFrame = .zero
            }
            return
        }
        for element in objectElements {
            let viewRect = geometry.canvasRectToView(element.canvasRect)
            let windowRect = convert(viewRect, to: nil)
            element.screenFrame = window?.convertToScreen(windowRect) ?? .zero
        }
    }
}
