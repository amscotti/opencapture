import OCAnnotation

extension EditorModel {
    /// Keeps the text frame and backdrop in layout while its native field
    /// draws the draft, avoiding old glyphs underneath newly typed text.
    var displayDocument: AnnotationDocument {
        var copy = document
        if let id = editingTextID, let index = copy.indexOfObject(id: id),
            case .text(_, var payload) = copy.objects[index]
        {
            payload.text = ""
            copy.objects[index] = .text(id: id, object: payload)
        }
        return copy
    }

    func finishTextEditing() {
        if let id = editingTextID { commitText(id: id, text: editingText) }
    }

    /// Coalesces pointer-event rendering while preserving a synchronous
    /// final revision for document output (ANN-01/20).
    func scheduleRender() {
        if !gestureActive {
            render()
            renderScheduled = false
            return
        }
        guard !renderScheduled else {
            return
        }
        renderScheduled = true
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            self.renderScheduled = false
            self.render()
        }
    }
}
