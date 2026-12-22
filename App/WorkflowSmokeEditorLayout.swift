#if DEBUG
    import AppKit
    import CoreGraphics
    import Foundation
    import OCAnnotation
    import OCCore
    import OCSettings
    import OCUIEditor
    import SwiftUI

    extension WorkflowSmoke {
        static func editorLayoutCase(image: CGImage, resultDir: URL) async throws -> CaseRecord {
            let project = LoadedProject(
                document: AnnotationDocument(baseImage: image),
                envelope: ProjectEnvelope(kind: .annotation, appVersion: "ui-layout", payload: [:]),
                compatibility: .compatible)
            let model = EditorModel(project: project, documentName: "Layout fixture", settings: .defaults)
            model.tool = .arrow
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: EditorRootView(model: model))
            window.makeKeyAndOrderFront(nil)
            defer { window.orderOut(nil) }
            var passed = true
            var measurements: [String] = []
            for (appearance, label) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
                window.appearance = NSAppearance(named: appearance)
                for requested in [NSSize(width: 960, height: 640), NSSize(width: 1400, height: 900)] {
                    let size = clampedContentSize(requested, for: window)
                    window.setContentSize(size)
                    await settle()
                    let state = try await editorSidebarStates(
                        window: window, size: size, label: label, resultDir: resultDir)
                    passed = passed && state.passed
                    let clampNote =
                        size == requested
                        ? ""
                        : " (clamped from \(Int(requested.width))x\(Int(requested.height)))"
                    measurements.append(state.details + clampNote)
                }
            }
            return CaseRecord(
                name: "ANN-01 canvas-first-editor-layout", passed: passed, details: measurements.joined(separator: "; ")
            )
        }

        private static func clampedContentSize(_ requested: NSSize, for window: NSWindow) -> NSSize {
            guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else {
                return requested
            }
            let maxContent = window.contentRect(forFrameRect: visible).size
            guard requested.width > maxContent.width || requested.height > maxContent.height else {
                return requested
            }
            return NSSize(
                width: min(requested.width, maxContent.width.rounded(.down)),
                height: min(requested.height, maxContent.height.rounded(.down)))
        }

        private static func editorSidebarStates(
            window: NSWindow, size: NSSize, label: String, resultDir: URL
        ) async throws -> (passed: Bool, details: String) {
            guard let root = window.contentView else {
                throw OCError(code: .internalInvariant, details: ["case": "editor-layout-root"])
            }
            let prefix = "editor-\(label)-\(Int(size.width))"
            let initial = try editorLayoutMeasurement(root: root, size: size, sidebarID: "editor.layout.inspector")
            let reachable = editorToolsAreReachable(in: root)
            try saveLayoutSnapshot(root, to: resultDir.appendingPathComponent("\(prefix).png"))

            try clickEditorControl("editor.toolbar.background", in: root, window: window)
            await settle()
            let background = try editorLayoutMeasurement(root: root, size: size, sidebarID: "editor.layout.background")
            let singleSidebar = layoutRegion("editor.layout.inspector", in: root) == nil
            try saveLayoutSnapshot(root, to: resultDir.appendingPathComponent("\(prefix)-background.png"))

            try clickEditorControl("editor.toolbar.tool.arrow", in: root, window: window)
            await settle()
            let restored =
                layoutRegion("editor.layout.inspector", in: root) != nil
                && layoutRegion("editor.layout.background", in: root) == nil
            try clickEditorControl("editor.toolbar.background", in: root, window: window)
            await settle()
            try clickEditorControl("editor.toolbar.inspector", in: root, window: window)
            await settle()
            let hidden = try editorLayoutMeasurement(root: root, size: size, sidebarID: nil)
            try saveLayoutSnapshot(root, to: resultDir.appendingPathComponent("\(prefix)-canvas-only.png"))
            try clickEditorControl("editor.toolbar.inspector", in: root, window: window)
            await settle()
            return (
                initial.passed && background.passed && hidden.passed && singleSidebar && restored && reachable,
                "\(label) \(Int(size.width))x\(Int(size.height)): \(initial.details); tools reachable=\(reachable), "
                    + "background replaces style=\(singleSidebar), tool restores style=\(restored), hidden \(hidden.details)"
            )
        }

        private static func editorLayoutMeasurement(
            root: NSView, size: NSSize, sidebarID: String?
        ) throws -> (passed: Bool, details: String) {
            guard let toolbar = layoutRegion("editor.layout.toolbar", in: root),
                let canvas = layoutRegion("editor.layout.canvas", in: root)
            else { throw OCError(code: .internalInvariant, details: ["case": "editor-layout-landmarks"]) }
            let width = canvas.frame.width
            let height = canvas.frame.height
            let fits =
                root.bounds.size == size && toolbar.frame.height > 0 && toolbar.frame.height <= 80
                && height >= size.height * 0.70
            if let sidebarID {
                guard let sidebar = layoutRegion(sidebarID, in: root) else {
                    throw OCError(code: .internalInvariant, details: ["case": sidebarID])
                }
                return (
                    fits && sidebar.frame.width >= 220 && sidebar.frame.width <= 280 && width >= size.width * 0.55,
                    "toolbar=\(Int(toolbar.frame.height)), sidebar=\(Int(sidebar.frame.width)), canvas=\(Int(width))x\(Int(height))"
                )
            }
            let noSidebar =
                layoutRegion("editor.layout.inspector", in: root) == nil
                && layoutRegion("editor.layout.background", in: root) == nil
            return (fits && noSidebar && width >= size.width * 0.95, "canvas=\(Int(width))x\(Int(height))")
        }

        private static func editorToolsAreReachable(in root: NSView) -> Bool {
            return EditorToolID.allCases.filter { $0 != .crop }.allSatisfy { tool in
                guard let button = layoutRegion("editor.toolbar.tool.\(tool.rawValue)", in: root) else { return false }
                let bounds = button.convert(button.bounds, to: root)
                return root.bounds.contains(bounds) && bounds.width >= 24 && bounds.height >= 24
            }
        }

        /// Window-local pointer events exercise the actual SwiftUI button
        /// gestures without an external Accessibility automation grant.
        private static func clickEditorControl(_ identifier: String, in root: NSView, window: NSWindow) throws {
            guard let button = layoutRegion(identifier, in: root) else {
                throw OCError(code: .internalInvariant, details: ["case": "editor-control", "identifier": identifier])
            }
            let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard
                    let event = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                        pressure: type == .leftMouseDown ? 1 : 0)
                else {
                    throw OCError(code: .internalInvariant, details: ["case": "editor-pointer-event"])
                }
                window.sendEvent(event)
            }
        }

        private static func layoutRegion(_ identifier: String, in view: NSView) -> NSView? {
            if view.accessibilityIdentifier() == identifier { return view }
            for child in view.subviews {
                if let region = layoutRegion(identifier, in: child) { return region }
            }
            return nil
        }

        private static func saveLayoutSnapshot(_ view: NSView, to url: URL) throws {
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw OCError(code: .internalInvariant, details: ["case": "editor-layout-bitmap"])
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let data = bitmap.representation(using: .png, properties: [:]) else {
                throw OCError(code: .internalInvariant, details: ["case": "editor-layout-png"])
            }
            try data.write(to: url)
        }
    }
#endif
