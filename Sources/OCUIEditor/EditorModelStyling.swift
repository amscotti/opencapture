import Foundation
import OCAnnotation
import OCSettings

extension EditorModel {
    /// Select mode inspects the selected object instead of a creation
    /// template; active drawing tools still expose their own defaults.
    public var inspectedTool: EditorToolID {
        guard tool == .select, let object = inspectedObject else { return tool }
        switch object {
        case .arrow: return .arrow
        case .line: return .line
        case .pencil: return .pencil
        case .highlighter: return .highlighter
        case .text: return .text
        case .counter: return .counter
        case .spotlight: return .spotlight
        case .shape(_, let payload):
            switch payload.kind {
            case .rectangle: return .rectangle
            case .filledRectangle: return .filledRectangle
            case .ellipse: return .ellipse
            }
        case .obscure(_, let payload):
            if payload.effect == .opaqueFill { return .opaqueFill }
            return payload.effect == .pixelate ? .pixelate : .blur
        default: return .select
        }
    }

    var inspectedObject: AnnotationObject? { document.objects.first { selection.contains($0.id) } }

    public func applyStyleChange(_ change: AnnotationStyleChange) {
        applyStyleChanges([change])
    }

    public func restyleSelection(color: AnnotationColor? = nil, lineWidth: Double? = nil, fontSize: Double? = nil) {
        var changes: [AnnotationStyleChange] = []
        if let color { changes.append(.color(color)) }
        if let lineWidth { changes.append(.strokeWidth(lineWidth)) }
        if let fontSize { changes.append(.fontSize(fontSize)) }
        applyStyleChanges(changes)
    }

    func applyStyleChanges(_ changes: [AnnotationStyleChange], explicitCoalesceKey: String? = nil) {
        for change in changes { updateCreationStyle(change) }
        if let draftID = draftTextID, selection.contains(draftID),
            let draftIndex = project.document.indexOfObject(id: draftID)
        {
            let beforeDraft = project.document.objects[draftIndex]
            let afterDraft = changes.reduce(beforeDraft) { AnnotationRestyling.apply($1, to: $0) }
            if afterDraft != beforeDraft {
                project.document.objects[draftIndex] = afterDraft
                render()
            }
        }
        let before = document.objects.filter { selection.contains($0.id) && $0.id != draftTextID }
        let after = before.map { object in
            changes.reduce(object) { AnnotationRestyling.apply($1, to: $0) }
        }
        guard before != after else { return }
        let key =
            explicitCoalesceKey ?? (gestureActive ? "style-" + changes.map(\.fieldKey).joined(separator: ",") : nil)
        perform(
            UpdateObjectsCommand(
                before: before, after: after, label: EditorStrings.inspectorStyle,
                coalesceKey: key))
    }

    private func updateCreationStyle(_ change: AnnotationStyleChange) {
        switch change {
        case .color(let color): strokeColor = color
        case .strokeWidth(let width): lineWidth = positive(width, fallback: lineWidth)
        case .fontSize(let size): fontSize = positive(size, fallback: fontSize)
        case .arrowStyle(let style):
            arrowStyle = style
            arrowHeadOverride = nil
        case .arrowHead(let head): arrowHeadOverride = head
        case .arrowCurve: break
        case .textStyle(let style): applyTextCreationStyle(style)
        case .counterStyle(let style): counterStyle = style
        case .spotlightDim(let value): spotlightDim = value.isFinite ? min(max(value, 0), 1) : spotlightDim
        case .obscureIntensity(let value): obscureIntensity = value.isFinite ? max(value, 0) : obscureIntensity
        case .imageCornerRadius, .imageOpacity, .imageLockAspectRatio: break
        }
    }

    private func applyTextCreationStyle(_ style: TextStyleID) {
        let previousStyle = textStyle
        textStyle = style
        fontSize = AnnotationDefaults.textSpec(style).fontSize
        if style == .marker {
            strokeColor = .white
        } else if previousStyle == .marker, strokeColor == .white {
            strokeColor = AnnotationDefaults.textSpec(style).color
        }
    }

    private func positive(_ value: Double, fallback: Double) -> Double {
        value.isFinite && value > 0 ? value : fallback
    }

    /// Number keys size the inspected family, including existing objects
    /// selected with V; they never mutate unrelated creation defaults.
    public func applySizeShortcut(_ characters: String) -> Bool {
        let inspected = inspectedTool
        guard let value = EditorShortcuts.sizePreset(tool: inspected, key: characters) else { return false }
        switch inspected {
        case .text, .counter: applyStyleChange(.fontSize(value))
        case .pixelate, .blur: applyStyleChange(.obscureIntensity(value))
        default: applyStyleChange(.strokeWidth(value))
        }
        return true
    }
}
