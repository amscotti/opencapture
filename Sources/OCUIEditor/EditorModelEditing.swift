import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCBackground
import OCCore
import OCDesign
import OCSettings

/// Object editing and object-pasteboard operations.
extension EditorModel {
    // MARK: - Object editing

    public func setObjectRect(id: UUID, rect: CGRect) {
        guard let object = document.object(id: id) else {
            return
        }
        let standard = rect.standardized
        let updated: AnnotationObject?
        switch object {
        case .shape(_, var payload):
            payload.rect = CodableRect(standard)
            updated = .shape(id: id, object: payload)
        case .highlighter(_, var payload):
            payload.rect = CodableRect(standard)
            updated = .highlighter(id: id, object: payload)
        case .text(_, var payload):
            payload.frame = CodableRect(standard)
            updated = .text(id: id, object: payload)
        case .spotlight(_, var payload):
            payload.rect = CodableRect(standard)
            updated = .spotlight(id: id, object: payload)
        case .obscure(_, var payload):
            payload.rect = CodableRect(standard)
            updated = .obscure(id: id, object: payload)
        case .image(_, var payload):
            payload.rect = CodableRect(standard)
            updated = .image(id: id, object: payload)
        case .arrow, .line, .pencil, .counter, .unknown:
            updated = nil
        }
        if let updated {
            perform(UpdateObjectCommand(before: object, after: updated))
        }
    }

    public func moveLineEndpoint(id: UUID, end: Bool, to point: CGPoint) {
        guard let object = document.object(id: id) else {
            return
        }
        switch object {
        case .arrow(_, var payload):
            if end {
                payload.end = CodablePoint(point)
            } else {
                payload.start = CodablePoint(point)
            }
            perform(UpdateObjectCommand(before: object, after: .arrow(id: id, object: payload)))
        case .line(_, var payload):
            if end {
                payload.end = CodablePoint(point)
            } else {
                payload.start = CodablePoint(point)
            }
            perform(UpdateObjectCommand(before: object, after: .line(id: id, object: payload)))
        default:
            return
        }
    }

    public func setCounterNumber(id: UUID, number: Int) {
        guard
            let object = document.object(id: id),
            case .counter(_, var payload) = object
        else {
            return
        }
        payload.number = number
        perform(UpdateObjectCommand(before: object, after: .counter(id: id, object: payload)))
    }

    // MARK: - Copy/paste objects

    /// Pasteboard payload for object copy: the objects plus the pixels
    /// of every image asset they reference. Cross-document paste
    /// remaps asset names, so a same-named asset in the destination can
    /// never substitute its pixels for the pasted ones (ANN-15).
    struct AnnotationObjectPayload: Codable {
        var objects: [AnnotationObject]
        var assets: [String: Data]
    }

    public func copySelectionToPasteboard() -> Bool {
        let objects = selection.compactMap { document.object(id: $0) }
        guard !objects.isEmpty else {
            return false
        }
        var assets: [String: Data] = [:]
        for object in objects {
            guard case .image(_, let payload) = object,
                let image = document.imageAssets[payload.assetName],
                let png = AnnotationRaster.pngData(image)
            else {
                continue
            }
            assets[payload.assetName] = png
        }
        guard
            let data = try? JSONEncoder().encode(
                AnnotationObjectPayload(objects: objects, assets: assets))
        else {
            return false
        }
        let pasteboard = objectPasteboard
        pasteboard.clearContents()
        return pasteboard.setData(data, forType: AnnotationPasteboard.objectsType)
    }

    /// Smart copy: the object selection when anything is selected,
    /// otherwise the flattened image.
    @discardableResult
    public func copySmart() -> Bool {
        if !selection.isEmpty {
            return copySelectionToPasteboard()
        }
        return copyImage()
    }

    public func cutSelection() -> Bool {
        guard copySelectionToPasteboard() else {
            return false
        }
        deleteSelection()
        return true
    }

    public var canPasteObjects: Bool {
        if objectPasteboard.data(forType: AnnotationPasteboard.objectsType) != nil {
            return true
        }
        return pasteboardClipboardImage() != nil
    }

    public func pasteObjectsFromPasteboard() -> Bool {
        if let data = objectPasteboard.data(forType: AnnotationPasteboard.objectsType) {
            // Current payload carries objects plus asset pixels; the legacy
            // bare-array form pastes without cross-document assets.
            let payload: AnnotationObjectPayload
            if let current = try? JSONDecoder().decode(AnnotationObjectPayload.self, from: data) {
                payload = current
            } else if let legacy = try? JSONDecoder().decode([AnnotationObject].self, from: data) {
                payload = AnnotationObjectPayload(objects: legacy, assets: [:])
            } else {
                return false
            }
            guard !payload.objects.isEmpty else {
                return false
            }
            var newIDs: [UUID] = []
            var commands: [AddObjectCommand] = []
            for object in payload.objects {
                let shifted = reidentified(ObjectTransforms.shift(object, by: CGVector(dx: 16, dy: 16)))
                guard let copy = resolvePastedAssets(for: shifted, carried: payload.assets) else {
                    continue
                }
                newIDs.append(copy.id)
                commands.append(AddObjectCommand(object: copy))
            }
            guard !commands.isEmpty else {
                return false
            }
            if commands.count == 1 {
                perform(commands[0])
            } else {
                perform(BatchAnnotationCommand(label: "Paste", commands: commands))
            }
            selection = Set(newIDs)
            return true
        }
        if let image = pasteboardClipboardImage() {
            dropImage(image)
            return true
        }
        return false
    }

    private func pasteboardClipboardImage() -> CGImage? {
        if let tiff = objectPasteboard.data(forType: .tiff),
            let nsImage = NSImage(data: tiff),
            let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil)
        {
            return cgImage
        }
        if let png = objectPasteboard.data(forType: .png),
            let decoded = AnnotationRaster.image(from: png)
        {
            return decoded
        }
        if let images = objectPasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
            let nsImage = images.first,
            let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil)
        {
            return cgImage
        }
        return nil
    }

    /// Gives a pasted image object its own asset in this document:
    /// carried pixels under a fresh name when available, otherwise the
    /// same-named local asset, otherwise the object is skipped (no
    /// broken placeholders).
    private func resolvePastedAssets(
        for object: AnnotationObject, carried: [String: Data]
    ) -> AnnotationObject? {
        guard case .image(let id, var payload) = object else {
            return object
        }
        if let png = carried[payload.assetName],
            let image = AnnotationRaster.image(from: png)
        {
            var counter = document.imageAssets.count + 1
            var name = "assets/image-\(counter).png"
            while document.imageAssets[name] != nil {
                counter += 1
                name = "assets/image-\(counter).png"
            }
            registerAsset(name: name, image: image)
            payload.assetName = name
            return .image(id: id, object: payload)
        }
        guard document.imageAssets[payload.assetName] != nil else {
            return nil
        }
        return object
    }

    // MARK: - Move, delete, duplicate, z-order

    public func moveSelection(by delta: CGVector, axisLock: Bool) {
        let adjusted: CGVector
        if axisLock {
            if abs(delta.dx) >= abs(delta.dy) {
                adjusted = CGVector(dx: delta.dx, dy: 0)
            } else {
                adjusted = CGVector(dx: 0, dy: delta.dy)
            }
        } else {
            adjusted = delta
        }
        guard adjusted.dx != 0 || adjusted.dy != 0 else {
            return
        }
        var moves: [MoveSelectionCommand.Move] = []
        for id in selection {
            guard let object = document.object(id: id) else {
                continue
            }
            moves.append(
                MoveSelectionCommand.Move(
                    before: object, after: ObjectTransforms.shift(object, by: adjusted)))
        }
        guard !moves.isEmpty else {
            return
        }
        perform(MoveSelectionCommand(moves: moves, gestureID: movementGestureID, label: EditorStrings.moveObjects))
    }

    public func nudgeSelection(deltaX: Double, deltaY: Double) {
        moveSelection(by: CGVector(dx: deltaX, dy: deltaY), axisLock: false)
    }

    public func deleteSelection() {
        guard !selection.isEmpty else {
            return
        }
        perform(RemoveObjectsCommand(ids: Array(selection), from: document))
        selection.removeAll()
    }

    public func duplicateSelection() {
        guard !selection.isEmpty else {
            return
        }
        var commands: [AddObjectCommand] = []
        var newIDs: [UUID] = []
        for id in selection {
            guard let object = document.object(id: id) else {
                continue
            }
            let copy = reidentified(ObjectTransforms.shift(object, by: CGVector(dx: 16, dy: 16)))
            newIDs.append(copy.id)
            commands.append(AddObjectCommand(object: copy))
        }
        guard !commands.isEmpty else {
            return
        }
        if commands.count == 1 {
            perform(commands[0])
        } else {
            perform(BatchAnnotationCommand(label: "Duplicate", commands: commands))
        }
        selection = Set(newIDs)
    }

    func reidentified(_ object: AnnotationObject) -> AnnotationObject {
        let id = UUID()
        switch object {
        case .arrow, .line, .shape, .pencil, .highlighter:
            return reidentifiedStroke(object, id: id)
        case .text, .counter, .spotlight, .obscure, .image, .unknown:
            return reidentifiedPlaced(object, id: id)
        }
    }

    func reidentifiedStroke(_ object: AnnotationObject, id: UUID) -> AnnotationObject {
        switch object {
        case .arrow(_, let payload): return .arrow(id: id, object: payload)
        case .line(_, let payload): return .line(id: id, object: payload)
        case .shape(_, let payload): return .shape(id: id, object: payload)
        case .pencil(_, let payload): return .pencil(id: id, object: payload)
        case .highlighter(_, let payload): return .highlighter(id: id, object: payload)
        default: fatalError("unreachable: duplicate routes only stroke objects here")
        }
    }

    func reidentifiedPlaced(_ object: AnnotationObject, id: UUID) -> AnnotationObject {
        switch object {
        case .text(_, let payload): return .text(id: id, object: payload)
        case .counter(_, let payload): return .counter(id: id, object: payload)
        case .spotlight(_, let payload): return .spotlight(id: id, object: payload)
        case .obscure(_, let payload): return .obscure(id: id, object: payload)
        case .image(_, let payload): return .image(id: id, object: payload)
        case .unknown(_, let type, let raw): return .unknown(id: id, type: type, raw: raw)
        default: fatalError("unreachable: duplicate routes only placed objects here")
        }
    }

    public func moveSelectionZ(_ move: DocumentEdits.ZMove) {
        for id in selection {
            if let command = DocumentEdits.move(document, id: id, move) {
                perform(command)
            }
        }
    }
}
