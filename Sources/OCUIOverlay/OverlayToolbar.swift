import AppKit
import OCCore
import OCDesign
import SwiftUI

/// Persisted toolbar drag offset (view chrome state, not a documented
/// setting). Shared by every display's toolbar in a session.
public enum OverlayToolbarPosition {
    private static let key = "OCOverlayToolbarOffset"

    public static func load() -> CGSize {
        guard
            let dict = UserDefaults.standard.dictionary(forKey: key),
            let width = dict["w"] as? Double, let height = dict["h"] as? Double
        else {
            return .zero
        }
        return CGSize(width: width, height: height)
    }

    public static func save(_ offset: CGSize) {
        UserDefaults.standard.set(["w": offset.width, "h": offset.height], forKey: key)
    }

    /// Clamps a toolbar drag offset so the toolbar remains inside `containerSize`
    /// with a margin on every edge.
    public static func clamped(_ offset: CGSize, toolbarSize: CGSize, containerSize: CGSize?) -> CGSize {
        guard let containerSize, containerSize.width > 0, containerSize.height > 0,
            toolbarSize.width > 0, toolbarSize.height > 0
        else {
            return offset
        }
        let margin = OCDesignTokens.Geometry.paddingS
        let bottomPadding = OCDesignTokens.Geometry.paddingL * 2
        let maxHorizontal = max(0, (containerSize.width - toolbarSize.width) / 2 - margin)
        let minVertical = min(0, margin + toolbarSize.height + bottomPadding - containerSize.height)
        let maxVertical = max(0, bottomPadding - margin)
        return CGSize(
            width: min(max(offset.width, -maxHorizontal), maxHorizontal),
            height: min(max(offset.height, minVertical), maxVertical))
    }
}

/// HUD-material background for floating overlay chrome. The HUD surface
/// stays classic in every era; Reduce Transparency renders it opaque.
public struct HUDBackground: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> OCOpaqueFallbackEffectView {
        OCOpaqueFallbackEffectView(material: .hudWindow)
    }

    public func updateNSView(_ view: OCOpaqueFallbackEffectView, context: Context) {
        // SwiftUI hosts representables on the main thread.
        MainActor.assumeIsolated {
            view.refresh()
        }
    }
}

/// Capture toolbar: mode chips, size presets, refine toggle, close.
public struct OverlayToolbar: View {
    @Bindable var model: SelectionModel
    let containerSize: CGSize?
    @State private var dragOffset = OverlayToolbarPosition.load()
    @State private var dragBase: CGSize?
    @State private var toolbarSize = CGSize(width: 420, height: 48)
    @State private var showingExactSize = false
    @State private var exactWidth = "800"
    @State private var exactHeight = "600"
    @State private var showingCustomRatio = false
    @State private var ratioWidth = "16"
    @State private var ratioHeight = "9"

    public init(model: SelectionModel, containerSize: CGSize? = nil) {
        self.model = model
        self.containerSize = containerSize
    }

    public var body: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingS) {
            modeChip(.area, label: OCOverlayStrings.toolbarArea, symbol: "rectangle.dashed")
            modeChip(.window, label: OCOverlayStrings.toolbarWindow, symbol: "macwindow")
            modeChip(.display, label: OCOverlayStrings.toolbarDisplay, symbol: "display")
            modeChip(.scroll, label: OCOverlayStrings.toolbarScroll, symbol: "arrow.up.and.down")
            modeChip(.text, label: OCOverlayStrings.toolbarText, symbol: "textformat")
            modeChip(.record, label: OCOverlayStrings.toolbarRecord, symbol: "record.circle")
            Divider().frame(height: 20)
            sizeMenu
            refineToggle
            closeButton
        }
        .padding(OCDesignTokens.Geometry.paddingS)
        .background(HUDBackground())
        .clipShape(RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusL))
        .ocShadow(OCDesignTokens.Shadow.toolbar)
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear {
                        toolbarSize = proxy.size
                        dragOffset = clampedOffset(dragOffset)
                    }
                    .onChange(of: proxy.size) { _, next in
                        toolbarSize = next
                        dragOffset = clampedOffset(dragOffset)
                    }
            }
        )
        .offset(dragOffset)
        .gesture(toolbarDrag)
        .accessibilityElement(children: .contain)
    }

    /// Mode chips pair name + digit shortcut (1–5), like Close/Esc.
    private func modeChip(_ mode: OverlayMode, label: String, symbol: String) -> some View {
        Button {
            model.switchMode(to: mode)
        } label: {
            Label(label, systemImage: symbol)
        }
        .buttonStyle(.plain)
        .foregroundStyle(model.mode == mode ? OCDesignTokens.Color.accentPrimary : .primary)
        .frame(minWidth: OCDesignTokens.Geometry.hitTarget, minHeight: OCDesignTokens.Geometry.hitTarget)
        .help(String(format: OCOverlayStrings.tipWithShortcut, label, mode.shortcutDigit))
        .accessibilityLabel(label)
        // Selected state is never color alone (§3.7): the trait also
        // exposes it to VoiceOver.
        .accessibilityAddTraits(model.mode == mode ? .isSelected : [])
    }

    private var sizeMenu: some View {
        Menu {
            Button(OCOverlayStrings.sizeUnconstrained) {
                model.aspect = .unconstrained
            }
            ForEach(AspectPreset.standardRatios, id: \.label) { entry in
                Button(entry.label) {
                    model.aspect = entry.preset
                }
            }
            Button(OCOverlayStrings.sizeCustomRatio) {
                showingCustomRatio = true
            }
            Button(OCOverlayStrings.sizeExactSize) {
                showingExactSize = true
            }
        } label: {
            Label(OCOverlayStrings.sizeLabel, systemImage: "ruler")
        }
        .buttonStyle(.plain)
        .frame(minWidth: OCDesignTokens.Geometry.hitTarget, minHeight: OCDesignTokens.Geometry.hitTarget)
        .popover(isPresented: $showingExactSize) {
            exactSizeForm
        }
        .popover(isPresented: $showingCustomRatio) {
            customRatioForm
        }
    }

    private var exactSizeForm: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
            Text(OCOverlayStrings.sizeExactTitle)
                .font(OCDesignTokens.Font.headline)
            HStack {
                TextField(OCOverlayStrings.sizeWidth, text: $exactWidth)
                    .frame(width: 80)
                Text(OCOverlayStrings.sizeBySeparator)
                TextField(OCOverlayStrings.sizeHeight, text: $exactHeight)
                    .frame(width: 80)
            }
            Button(OCOverlayStrings.sizeApply) {
                if let width = Int(exactWidth), let height = Int(exactHeight) {
                    model.applyExactPixels(width: width, height: height)
                }
                showingExactSize = false
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(OCDesignTokens.Geometry.paddingM)
        .frame(width: 240)
    }

    private var customRatioForm: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
            Text(OCOverlayStrings.sizeRatioTitle)
                .font(OCDesignTokens.Font.headline)
            HStack {
                TextField(OCOverlayStrings.sizeWidth, text: $ratioWidth)
                    .frame(width: 60)
                Text(OCOverlayStrings.sizeRatioSeparator)
                TextField(OCOverlayStrings.sizeHeight, text: $ratioHeight)
                    .frame(width: 60)
            }
            Button(OCOverlayStrings.sizeApply) {
                if let width = Double(ratioWidth), let height = Double(ratioHeight), width > 0, height > 0 {
                    model.aspect = .ratio(width: width, height: height)
                }
                showingCustomRatio = false
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(OCDesignTokens.Geometry.paddingM)
        .frame(width: 220)
    }

    private var refineToggle: some View {
        Toggle(OCOverlayStrings.toolbarRefine, isOn: refineBinding)
            .toggleStyle(.button)
            .buttonStyle(.plain)
            .frame(minWidth: OCDesignTokens.Geometry.hitTarget, minHeight: OCDesignTokens.Geometry.hitTarget)
    }

    private var refineBinding: Binding<Bool> {
        Binding(
            get: { model.refineAfterRelease },
            set: { model.refineAfterRelease = $0 })
    }

    private var closeButton: some View {
        Button {
            model.cancel()
        } label: {
            Label(OCOverlayStrings.toolbarClose, systemImage: "xmark")
        }
        .buttonStyle(.plain)
        .frame(minWidth: OCDesignTokens.Geometry.hitTarget, minHeight: OCDesignTokens.Geometry.hitTarget)
        .help(
            String(
                format: OCOverlayStrings.tipWithShortcut, OCOverlayStrings.toolbarClose,
                OCOverlayStrings.shortcutEscape)
        )
        .keyboardShortcut(.cancelAction)
    }

    private var resolvedContainerSize: CGSize? {
        if let containerSize {
            return containerSize
        }
        let activeDisplay =
            model.displays.first { $0.displayID == model.hoverDisplayID }
            ?? model.displays.first { $0.isMain }
            ?? model.displays.first
        return activeDisplay?.frame.size
    }

    private func clampedOffset(_ offset: CGSize) -> CGSize {
        OverlayToolbarPosition.clamped(
            offset, toolbarSize: toolbarSize, containerSize: resolvedContainerSize)
    }

    private var toolbarDrag: some Gesture {
        DragGesture()
            .onChanged { value in
                // The persisted offset is the gesture base: load it once
                // per drag, not on every change event.
                if dragBase == nil {
                    dragBase = clampedOffset(OverlayToolbarPosition.load())
                }
                let base = dragBase ?? .zero
                dragOffset = clampedOffset(
                    CGSize(
                        width: base.width + value.translation.width,
                        height: base.height + value.translation.height))
            }
            .onEnded { _ in
                let clamped = clampedOffset(dragOffset)
                dragOffset = clamped
                OverlayToolbarPosition.save(clamped)
                dragBase = nil
            }
    }
}
