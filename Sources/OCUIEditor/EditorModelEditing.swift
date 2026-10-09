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
        objectPasteboard.data(forType: AnnotationPasteboard.objectsType) != nil
    }

    public func pasteObjectsFromPasteboard() -> Bool {
        guard let data = objectPasteboard.data(forType: AnnotationPasteboard.objectsType) else {
            return false
        }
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
        for object in payload.objects {
            let shifted = reidentified(ObjectTransforms.shift(object, by: CGVector(dx: 16, dy: 16)))
            guard let copy = resolvePastedAssets(for: shifted, carried: payload.assets) else {
                continue
            }
            newIDs.append(copy.id)
            perform(AddObjectCommand(object: copy))
        }
        if !newIDs.isEmpty {
            selection = Set(newIDs)
        }
        return !newIDs.isEmpty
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
}
