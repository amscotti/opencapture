import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCBackground
import OCCore
import OCDesign
import OCExport
import OCPlatform
import OCSettings
import OCText
import Observation

/// Screen-wide color sampling for the eyedropper. The app injects a
/// capture-backed implementation; the editor only samples its own canvas
/// without one.
public protocol ScreenColorSampling: Sendable {
    func sample(atScreenPoint point: CGPoint) async throws -> AnnotationColor
}

/// Window-level exits wired by the document controller. Copy is
/// implemented in the model (no panels needed); everything else routes
/// through these closures so the model never owns panels, toasts, or
/// the settings store.
public struct EditorExits: Sendable {
    public var onExportImage: @Sendable () -> Void
    public var dragFileURL: @Sendable () -> URL?
    public var onPinRequest: (@Sendable () -> Void)?
    /// History entry point, injected when history ships. Nil until then;
    /// no history UI reads it yet.
    public var onHistoryRequest: (@Sendable () -> Void)?
    public var onShare: (@Sendable () -> Void)?
    public var onPrint: (@Sendable () -> Void)?
    public var onSaveProject: @Sendable () -> Void
    public var onSaveProjectAs: @Sendable () -> Void
    /// Saves and closes only after the document controller confirms a
    /// successful commit. Cancel/failure leaves the document open.
    public var onSaveProjectAndClose: (@Sendable () -> Void)?
    public var requestClose: @Sendable () -> Void
    public var updateSettings: (@Sendable (@escaping @Sendable (inout OCSettingsSnapshot) -> Void) -> Void)?

    public init(
        onExportImage: @escaping @Sendable () -> Void = {},
        dragFileURL: @escaping @Sendable () -> URL? = { nil },
        onPinRequest: (@Sendable () -> Void)? = nil,
        onHistoryRequest: (@Sendable () -> Void)? = nil,
        onShare: (@Sendable () -> Void)? = nil,
        onPrint: (@Sendable () -> Void)? = nil,
        onSaveProject: @escaping @Sendable () -> Void = {},
        onSaveProjectAs: @escaping @Sendable () -> Void = {},
        onSaveProjectAndClose: (@Sendable () -> Void)? = nil,
        requestClose: @escaping @Sendable () -> Void = {},
        updateSettings: (@Sendable (@escaping @Sendable (inout OCSettingsSnapshot) -> Void) -> Void)? = nil
    ) {
        self.onExportImage = onExportImage
        self.dragFileURL = dragFileURL
        self.onPinRequest = onPinRequest
        self.onHistoryRequest = onHistoryRequest
        self.onShare = onShare
        self.onPrint = onPrint
        self.onSaveProject = onSaveProject
        self.onSaveProjectAs = onSaveProjectAs
        self.onSaveProjectAndClose = onSaveProjectAndClose
        self.requestClose = requestClose
        self.updateSettings = updateSettings
    }
}

/// The annotation editor's document view model: tool/style state,
/// selection, view state, undo, rendering, and exit paths. Canvas
/// geometry input arrives in canvas coordinates (top-left-origin base
/// pixels); the view translates pointer positions.
@Observable
@MainActor
public final class EditorModel {
    // MARK: - Document

    public internal(set) var project: LoadedProject
    public internal(set) var stack = CommandStack()
    public var documentName: String

    // MARK: - Tool and style state

    public var tool: EditorToolID
    public var strokeColor: AnnotationColor
    public var lineWidth: Double
    public var fontSize: Double
    public var arrowStyle: ArrowStyleID
    public var arrowHeadOverride: ArrowHead?
    public var textStyle: TextStyleID
    /// Settings-configured default Background Tool design, applied by
    /// `applyDefaultBackgroundDesign` (BGT-01).
    public let defaultBackgroundDesignID: String
    public var counterStyle: CounterStyleID
    public var obscureIntensity: Double
    public var spotlightDim: Double
    public var highlighterSnapEnabled: Bool
    public var manualBrushHeight: Double
    public var counterStartNumber: Int
    public var closeAfterExport: Bool
    public var palette: [StoredColor]
    /// Saved style presets decoded at open; `saveStylePreset` appends
    /// so the inspector picker stays live within the session.
    public var stylePresetRows: [StylePresetRow]

    // MARK: - Selection and view state

    public var selection: Set<UUID> = [] {
        didSet {
            if selection != oldValue {
                stack.breakCoalescing()
            }
        }
    }
    public var zoom: Double = 1
    public var editingTextID: UUID? {
        didSet {
            if editingTextID != oldValue {
                stack.breakCoalescing()
                render()
            }
        }
    }
    /// Live inline-editing draft, bound to the text view.
    public var editingText = ""
    public var gestureActive = false {
        didSet {
            if gestureActive != oldValue {
                stack.breakCoalescing()
                movementGestureID = gestureActive ? UUID() : nil
            }
        }
    }
    var movementGestureID: UUID?
    /// Guards the one-per-runloop coalesced render during gestures.
    var renderScheduled = false
    public var eyedropperActive = false
    public var cropSession: CropSession?
    public var guides: [AlignmentGuides.Guide] = []
    public var presentedError: PresentedError?
    public let toastCenter = ToastCenter()
    public var alwaysOnTop = false {
        didSet { onAlwaysOnTopChange?(alwaysOnTop) }
    }
    /// Wired by the window controller to float the window.
    public var onAlwaysOnTopChange: ((Bool) -> Void)?

    // MARK: - Render cache

    public private(set) var renderedImage: CGImage?
    public internal(set) var renderedRevision: UInt64 = .max
    var renderedEditingTextID: UUID?
    public private(set) var proxyPolicy = DisplayProxy.Policy(scale: 1)

    // MARK: - Collaboration

    public var exits = EditorExits()
    public weak var undoManager: UndoManager? {
        didSet { undoManager?.levelsOfUndo = stack.depthLimit }
    }
    public var screenSampler: (any ScreenColorSampling)?
    /// Pasteboard for object copy/paste. Tests inject a unique named
    /// board; production uses the general pasteboard.
    public var objectPasteboard: NSPasteboard = .general

    let textBounds: CachedTextBoundsProvider
    private var textBoundsTask: Task<Void, Never>?
    private let clipboard = ClipboardService()

    public init(
        project: LoadedProject,
        documentName: String,
        settings: OCSettingsSnapshot,
        textBoundsProvider: any TextBoundsProvider = VisionTextBoundsProvider()
    ) {
        self.project = project
        self.documentName = documentName
        self.tool = settings.defaultTool
        let first = settings.paletteColors.first ?? StoredColor.factoryPalette[0]
        self.strokeColor = AnnotationColor(red: first.red, green: first.green, blue: first.blue, alpha: first.alpha)
        self.lineWidth = 4
        self.fontSize = 24
        self.arrowStyle = ArrowStyleID(rawValue: settings.defaultArrowStyle) ?? .straight
        self.textStyle = TextStyleID(rawValue: settings.defaultTextStyle) ?? .body
        self.counterStyle = CounterStyleID(rawValue: settings.defaultCounterStyle) ?? .filledCircle
        self.defaultBackgroundDesignID = settings.defaultBackgroundDesignID
        self.obscureIntensity = 12
        self.spotlightDim = AnnotationDefaults.spotlightDimAlpha
        self.highlighterSnapEnabled = settings.highlighterSnapEnabled
        self.manualBrushHeight = settings.highlighterBrushHeight
        self.counterStartNumber = settings.counterStartNumber
        self.closeAfterExport = settings.closeAfterExport
        self.palette = settings.paletteColors
        self.stylePresetRows = StylePresetRow.rows(from: settings.annotationPresets)
        self.textBounds = CachedTextBoundsProvider(inner: textBoundsProvider)
        render()
        textBoundsTask = Task {
            await primeTextBounds()
        }
    }

    // MARK: - Document access

    public var document: AnnotationDocument {
        project.document
    }

    public var isDirty: Bool {
        document.isDirty
    }

    public var canUndo: Bool {
        stack.canUndo
    }

    public var canRedo: Bool {
        stack.canRedo
    }

    public var escapeState: EscapeState {
        EscapeState(
            isComposing: false,
            gestureActive: gestureActive,
            editingTextID: editingTextID,
            tool: tool)
    }

    // MARK: - Commands

    /// Performs one undoable command, re-renders, refreshes dependent
    /// state, and registers the inverse with the window's UndoManager
    /// so the standard Edit menu stays in lockstep with the stack.
    public func perform(_ command: any AnnotationCommand, undoLabel: String? = nil) {
        let isNewUndoStep: Bool
        do {
            isNewUndoStep = try stack.perform(command, on: &project.document)
        } catch let error as OCError {
            presentedError = ErrorPresentation.present(error)
            return
        } catch {
            presentedError = ErrorPresentation.present(OCError(code: .annotationInvalid))
            return
        }
        afterMutation(registerUndo: isNewUndoStep, undoLabel: undoLabel ?? command.label)
    }

    public func undo() {
        if let manager = undoManager, !manager.isUndoing {
            if manager.canUndo {
                manager.undo()
            }
            return
        }
        do {
            try stack.undo(on: &project.document)
        } catch {
            return
        }
        selection.formIntersection(document.objects.map { $0.id })
        afterMutation(registerUndo: false)
        registerForRedo()
        undoManager?.setActionName(stack.redoLabel ?? "Redo")
    }

    public func redo() {
        if let manager = undoManager, !manager.isRedoing {
            if manager.canRedo {
                manager.redo()
            }
            return
        }
        do {
            try stack.redo(on: &project.document)
        } catch {
            return
        }
        afterMutation(registerUndo: false)
        registerForUndo()
        undoManager?.setActionName(stack.undoLabel ?? "Undo")
    }

    private func afterMutation(registerUndo: Bool, undoLabel: String? = nil) {
        scheduleRender()
        refreshTextBoundsIfNeeded()
        if registerUndo {
            registerForUndo()
            if let undoLabel {
                undoManager?.setActionName(undoLabel)
            }
        }
    }

    // The window owns this manager on MainActor. Its callback must run
    // synchronously while isUndoing/isRedoing is true; deferring to a
    // Task registers the inverse in the wrong native history.
    private func registerForUndo() {
        undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.undo() }
        }
    }

    private func registerForRedo() {
        undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.redo() }
        }
    }

    // MARK: - Rendering

    /// Re-renders the cached canvas image when the document changed.
    public func render() {
        guard document.revision != renderedRevision || editingTextID != renderedEditingTextID || renderedImage == nil
        else {
            return
        }
        renderedImage = AnnotationRenderer.render(displayDocument)
        renderedRevision = document.revision
        renderedEditingTextID = editingTextID
        if let renderedImage {
            proxyPolicy = DisplayProxy.policy(
                imageSize: CGSize(
                    width: renderedImage.width, height: renderedImage.height))
        }
    }

    /// The display image, downscaled per the proxy policy for very
    /// large documents. Export always uses the full render.
    public func displayImage() -> NSImage? {
        render()
        guard let renderedImage else {
            return nil
        }
        if !proxyPolicy.isScaled {
            return NSImage(
                cgImage: renderedImage,
                size: NSSize(
                    width: renderedImage.width, height: renderedImage.height))
        }
        let size = CGSize(
            width: CGFloat(renderedImage.width) * proxyPolicy.scale,
            height: CGFloat(renderedImage.height) * proxyPolicy.scale)
        guard let scaled = AnnotationRaster.resample(renderedImage, to: size) else {
            return nil
        }
        return NSImage(cgImage: scaled, size: NSSize(width: size.width, height: size.height))
    }

    /// Flattens the exact revision on screen for copy/export/drag. All
    /// three exit paths share this one preparation.
    public func flattenedImage() -> CGImage? {
        finishTextEditing()
        render()
        return renderedImage
    }

    // MARK: - Copy (no panels; implemented here)

    /// Copies the flattened image to the clipboard and keeps the editor
    /// open. Returns false when nothing could be copied.
    @discardableResult
    public func copyImage() -> Bool {
        guard let flattened = flattenedImage() else {
            return false
        }
        do {
            let encoded = try OCExportShim.encodePNG(flattened)
            return clipboard.copyImage(pngData: encoded)
        } catch {
            presentedError = ErrorPresentation.present(OCError(code: .clipboardFailed, recovery: .retry))
            return false
        }
    }

    // MARK: - Text bounds

    var lastBoundsRevision: UInt64 = 0

    private func refreshTextBoundsIfNeeded() {
        let revision = document.sourceRevision
        guard revision != lastBoundsRevision else {
            return
        }
        lastBoundsRevision = revision
        textBoundsTask?.cancel()
        let base = document.baseImage
        textBoundsTask = Task {
            await textBounds.prune(keeping: revision)
            _ = await textBounds.bounds(for: base, sourceRevision: revision)
        }
    }

}

/// PNG encoding through the shared export path. The model encodes only;
/// staging, naming, and destinations belong to the controller.
private enum OCExportShim {
    static func encodePNG(_ image: CGImage) throws -> Data {
        try ImageEncoder.encode(image, format: .png, quality: 1).data
    }
}
