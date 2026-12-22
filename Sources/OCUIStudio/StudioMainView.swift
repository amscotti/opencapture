import OCDesign
import SwiftUI

/// Studio editor window content: narrow icon rail, contextual
/// inspector, preview canvas, full-width timeline, and the Export
/// primary action top-right (§3.4). Dark-first with full light
/// support through tokens.
public struct StudioMainView: View {
    @Bindable var model: StudioDocumentModel

    public init(model: StudioDocumentModel) {
        self.model = model
    }

    /// Host callbacks (wired by the window controller).
    public var onSave: (() -> Bool)?
    public var onClose: (() -> Void)?

    public var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HSplitView {
                rail
                    .frame(minWidth: 56, idealWidth: 64, maxWidth: 72)
                StudioPreviewView(
                    image: model.previewImage, isStale: model.previewIsStale, showGuides: model.showGuides
                )
                .frame(minWidth: 320, minHeight: 240)
                .padding(OCDesignTokens.Geometry.paddingM)
                StudioInspectorView(model: model)
                    .frame(minWidth: 220, idealWidth: 260, maxWidth: 320)
            }
            Divider()
            StudioTimelineView(model: model)
                .padding(OCDesignTokens.Geometry.paddingS)
        }
        .background(OCDesignTokens.Color.windowBackground)
        .ocErrorAlert(item: $model.presentedError)
        .confirmationDialog(
            StudioStrings.unsavedTitle,
            isPresented: $model.closeConfirmPresented,
            titleVisibility: .visible
        ) {
            Button(StudioStrings.save) {
                if onSave?() == true {
                    onClose?()
                }
            }
            Button(StudioStrings.closeWithoutSaving, role: .destructive) {
                onClose?()
            }
            Button(StudioStrings.cancel, role: .cancel) {}
        } message: {
            Text(StudioStrings.unsavedMessage)
        }
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingS) {
            HStack(spacing: OCDesignTokens.Geometry.paddingXS) {
                Button(StudioStrings.save) { _ = onSave?() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut("s", modifiers: .command)
                    .help("\(StudioStrings.save) (⌘S)")
                    .disabled(!model.isDirty)
                if model.isDirty {
                    Circle()
                        .fill(OCDesignTokens.Color.accentPrimary)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
            }
            Spacer()
            Button {
                model.showGuides.toggle()
            } label: {
                Image(systemName: "grid")
            }
            .buttonStyle(.bordered)
            .tint(model.showGuides ? OCDesignTokens.Color.accentPrimary : nil)
            .accessibilityLabel(StudioStrings.guides)
            .accessibilityAddTraits(model.showGuides ? .isSelected : [])
            .help(StudioStrings.guides)
            Button(StudioStrings.export) {
                model.requestExport()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("e", modifiers: .command)
            .help("\(StudioStrings.export) (⌘E)")
        }
        .padding(OCDesignTokens.Geometry.paddingS)
    }

    // MARK: - Rail

    private var rail: some View {
        VStack(spacing: OCDesignTokens.Geometry.paddingXS) {
            ForEach(StudioInspectorSection.allCases) { section in
                railButton(section)
            }
            Spacer()
        }
        .padding(.vertical, OCDesignTokens.Geometry.paddingS)
        .background(.thinMaterial)
        .accessibilityLabel(StudioStrings.a11yRail)
    }

    private func railButton(_ section: StudioInspectorSection) -> some View {
        let active = model.section == section
        return Button {
            model.section = section
        } label: {
            VStack(spacing: 2) {
                Image(systemName: section.symbol)
                    .font(OCDesignTokens.Font.editorTool)
                    .frame(
                        width: OCDesignTokens.Geometry.hitTarget,
                        height: OCDesignTokens.Geometry.hitTarget)
                Text(section.title)
                    .font(OCDesignTokens.Font.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, OCDesignTokens.Geometry.paddingXS)
            .background(active ? OCDesignTokens.Color.accentMuted : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS))
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? OCDesignTokens.Color.accentPrimary : .primary)
        .accessibilityLabel(section.title)
        // Selected state is never color alone (§3.7).
        .accessibilityAddTraits(active ? .isSelected : [])
    }

}
