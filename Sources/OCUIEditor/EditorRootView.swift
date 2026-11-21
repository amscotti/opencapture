import AppKit
import OCDesign
import OCPlatform
import SwiftUI

/// The editor window content: toolbar, canvas, inspector/background
/// panel, and bottom bar. Title, dirty dot, and close confirmation live
/// in the window controller; toasts and errors surface here.
public struct EditorRootView: View {
    @Bindable var model: EditorModel
    @State private var inspectorVisible = true
    @State private var backgroundVisible = false
    @State private var showingResize = false
    @State private var containerSize: CGSize = .zero
    var backgroundPresets: [BackgroundPresetRow] = []
    var onApplyBackgroundPreset: (BackgroundPresetRow) -> Void = { _ in }
    var onCombine: () -> Void = {}
    var onBackgroundCustomImage: () -> Void = {}

    public init(
        model: EditorModel,
        backgroundPresets: [BackgroundPresetRow] = [],
        onApplyBackgroundPreset: @escaping (BackgroundPresetRow) -> Void = { _ in },
        onCombine: @escaping () -> Void = {},
        onBackgroundCustomImage: @escaping () -> Void = {}
    ) {
        self.model = model
        self.backgroundPresets = backgroundPresets
        self.onApplyBackgroundPreset = onApplyBackgroundPreset
        self.onCombine = onCombine
        self.onBackgroundCustomImage = onBackgroundCustomImage
    }

    public var body: some View {
        VStack(spacing: 0) {
            EditorToolbarView(
                model: model,
                inspectorVisible: $inspectorVisible,
                backgroundVisible: $backgroundVisible,
                onBackground: { backgroundVisible.toggle() },
                onCombine: onCombine,
                onResize: { showingResize = true }
            )
            .editorLayoutRegion("editor.layout.toolbar")
            Divider()
            if model.cropSession != nil {
                CropBarView(model: model)
                Divider()
            }
            HStack(spacing: 0) {
                EditorCanvasView(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .editorLayoutRegion("editor.layout.canvas")
                    .background(
                        GeometryReader { proxy in
                            Color.clear.onAppear {
                                containerSize = proxy.size
                                model.zoomToFit(viewSize: proxy.size)
                            }
                            .onChange(of: proxy.size) { _, size in
                                containerSize = size
                            }
                        })
                if backgroundVisible {
                    Divider()
                    BackgroundPanelView(
                        model: model,
                        presets: backgroundPresets,
                        onApplyPreset: onApplyBackgroundPreset,
                        onCustomImage: onBackgroundCustomImage
                    )
                    .editorLayoutRegion("editor.layout.background")
                } else if inspectorVisible {
                    Divider()
                    EditorInspectorView(model: model)
                        .editorLayoutRegion("editor.layout.inspector")
                }
            }
            Divider()
            EditorBottomBarView(
                model: model,
                onFit: { model.zoomToFit(viewSize: containerSize) })
        }
        .background(OCDesignTokens.Color.windowBackground)
        .tint(OCDesignTokens.Color.accentPrimary)
        .focusable()
        .onKeyPress { press in handleKey(press) }
        .onChange(of: model.tool) { _, _ in
            if backgroundVisible {
                backgroundVisible = false
                inspectorVisible = true
            }
        }
        .sheet(isPresented: $showingResize) {
            ResizeSheetView(model: model, isPresented: $showingResize)
        }
        .ocToast(item: toastBinding)
        .ocErrorAlert(item: $model.presentedError) { recovery in
            if recovery == .openSettings {
                SystemSettingsLinks.open(.screenRecording)
            }
        }
    }

    private var toastBinding: Binding<ToastItem?> {
        Binding(
            get: { model.toastCenter.current },
            set: { if $0 == nil { model.toastCenter.dismiss() } })
    }

    // MARK: - Root shortcuts (WF-11)

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard model.editingTextID == nil, !isEditingTextResponder else {
            return .ignored
        }
        let flags = press.modifiers
        let command = flags.contains(.command)
        let control = flags.contains(.control)
        if command, press.characters.lowercased() == "d" {
            model.duplicateSelection()
            return .handled
        }
        guard
            EditorShortcuts.mayHandleKey(
                isEditingText: false, isComposing: false, hasCommandOrControl: command || control
            )
        else {
            return .ignored
        }
        if handleNavigationKey(press) {
            return .handled
        }
        return handleCharacterKey(press)
    }

    private var isEditingTextResponder: Bool {
        guard let responder = NSApp?.keyWindow?.firstResponder else {
            return false
        }
        if responder is NSText {
            return true
        }
        if let textView = responder as? NSTextView, textView.hasMarkedText() {
            return true
        }
        return false
    }

    private func handleNavigationKey(_ press: KeyPress) -> Bool {
        if press.key == .delete || press.key == .deleteForward {
            model.deleteSelection()
            return true
        }
        let step = press.modifiers.contains(.shift) ? 10.0 : 1.0
        if press.key == .leftArrow {
            model.nudgeSelection(deltaX: -step, deltaY: 0)
            return true
        }
        if press.key == .rightArrow {
            model.nudgeSelection(deltaX: step, deltaY: 0)
            return true
        }
        if press.key == .upArrow {
            model.nudgeSelection(deltaX: 0, deltaY: -step)
            return true
        }
        if press.key == .downArrow {
            model.nudgeSelection(deltaX: 0, deltaY: step)
            return true
        }
        if press.key == .return, model.cropSession != nil {
            model.commitCrop()
            return true
        }
        if press.key == .tab {
            model.cycleSelection(reverse: press.modifiers.contains(.shift))
            return true
        }
        return false
    }

    private func handleCharacterKey(_ press: KeyPress) -> KeyPress.Result {
        let characters = press.characters
        guard characters.count == 1 else {
            return .ignored
        }
        if let tool = EditorShortcuts.tool(for: characters) {
            if tool == .crop {
                model.beginCrop()
            } else {
                model.tool = tool
            }
            return .handled
        }
        if model.applySizeShortcut(characters) {
            return .handled
        }
        if characters == "[" {
            model.cycleSelection(reverse: true)
            return .handled
        }
        if characters == "]" {
            model.cycleSelection(reverse: false)
            return .handled
        }
        return .ignored
    }
}
