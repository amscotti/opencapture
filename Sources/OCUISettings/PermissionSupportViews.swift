import AppKit
import OCDesign
import OCPlatform
import SwiftUI

/// Status chip pairing a symbol with localized text and semantic color.
public struct PermissionStatusChip: View {
    private let status: PermissionStatus

    public init(status: PermissionStatus) {
        self.status = status
    }

    public var body: some View {
        Label(PermissionChipText.text(for: status), systemImage: PermissionChipText.symbol(for: status))
            .font(OCDesignTokens.Font.caption)
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, OCDesignTokens.Geometry.paddingS)
            .padding(.vertical, OCDesignTokens.Geometry.paddingXS)
            .background(chipColor.opacity(0.16), in: Capsule())
            .foregroundStyle(chipColor)
            .accessibilityLabel(PermissionChipText.text(for: status))
    }

    private var chipColor: Color {
        switch status {
        case .granted: return OCDesignTokens.Color.successGreen
        case .denied: return OCDesignTokens.Color.errorRed
        case .requestNeeded: return OCDesignTokens.Color.warningOrange
        case .unknown, .unavailable: return .secondary
        }
    }
}

/// Draggable app-bundle tile for macOS Privacy & Security lists, paired
/// with Reveal in Finder and Copy Path fallbacks.
public struct AppDragTileView: View {
    private let bundleURL: URL
    private let onRevealInFinder: () -> Void
    private let onCopyPath: () -> Void

    public init(
        bundleURL: URL,
        onRevealInFinder: @escaping () -> Void,
        onCopyPath: @escaping () -> Void
    ) {
        self.bundleURL = bundleURL
        self.onRevealInFinder = onRevealInFinder
        self.onCopyPath = onCopyPath
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
            HStack(spacing: OCDesignTokens.Geometry.paddingM) {
                draggableBadge
                VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingXS) {
                    Text(OCUIStrings.dragAppTitle)
                        .font(OCDesignTokens.Font.headline)
                    Text(OCUIStrings.dragAppHelp)
                        .font(OCDesignTokens.Font.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: OCDesignTokens.Geometry.paddingS) {
                Button(action: onRevealInFinder) {
                    Label(OCUIStrings.revealAppInFinder, systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button(action: onCopyPath) {
                    Label(OCUIStrings.copyAppPath, systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer(minLength: 0)
            }
        }
        .padding(OCDesignTokens.Geometry.paddingM)
        .background(
            RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM)
                .fill(OCDesignTokens.Color.accentPrimary.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM)
                        .strokeBorder(
                            OCDesignTokens.Color.accentPrimary.opacity(0.35),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        )
        .accessibilityElement(children: .contain)
    }

    private var draggableBadge: some View {
        let icon = NSWorkspace.shared.icon(forFile: bundleURL.path)
        let appName = bundleURL.deletingPathExtension().lastPathComponent
        return HStack(spacing: OCDesignTokens.Geometry.paddingS) {
            Image(systemName: "line.3.horizontal")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            Text(appName)
                .font(OCDesignTokens.Font.callout.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, OCDesignTokens.Geometry.paddingS)
        .padding(.vertical, 6)
        .background(
            Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                .strokeBorder(.separator, lineWidth: 1)
        )
        .onDrag {
            PermissionDragPayload.itemProvider(for: bundleURL)
        } preview: {
            HStack(spacing: OCDesignTokens.Geometry.paddingXS) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 32, height: 32)
                Text(appName)
                    .font(OCDesignTokens.Font.callout.weight(.medium))
            }
            .padding(OCDesignTokens.Geometry.paddingXS)
        }
        .help(OCUIStrings.dragAppHelp)
        .accessibilityLabel("\(OCUIStrings.dragAppTitle): \(appName)")
    }
}

/// Permissions section embedded in Settings → General, showing every
/// `PermissionKind`, live status, System Settings deep links, refresh,
/// and the draggable app tile.
public struct PermissionsSectionView: View {
    @Bindable private var model: SettingsViewModel

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        Section {
            ForEach(PermissionKind.allCases, id: \.self) { kind in
                permissionRow(for: kind)
            }
            if model.permissions?.status(.screenRecording) != .granted {
                Label(OCUIStrings.relaunchNote, systemImage: "arrow.triangle.2.circlepath")
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            AppDragTileView(
                bundleURL: model.appBundleURL,
                onRevealInFinder: { model.revealAppInFinder() },
                onCopyPath: { model.copyAppPathToPasteboard() })
        } header: {
            HStack {
                Text(OCUIStrings.permissionsSection)
                Spacer()
                Button {
                    Task {
                        await model.refreshPermissions()
                    }
                } label: {
                    Label(OCUIStrings.refreshPermissions, systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .font(OCDesignTokens.Font.caption)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                await model.refreshPermissions()
            }
        }
    }

    private func permissionRow(for kind: PermissionKind) -> some View {
        let status = model.permissions?.status(kind) ?? .unknown
        let pane = PermissionCardText.settingsPane(for: kind)
        return VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingXS) {
            HStack(spacing: OCDesignTokens.Geometry.paddingS) {
                Image(systemName: PermissionCardText.symbol(for: kind))
                    .foregroundStyle(OCDesignTokens.Color.accentPrimary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: OCDesignTokens.Geometry.paddingXS) {
                        Text(PermissionCardText.title(for: kind))
                            .font(OCDesignTokens.Font.callout.weight(.medium))
                        Text(PermissionCardText.requirementLabel(for: kind))
                            .font(OCDesignTokens.Font.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(PermissionCardText.why(for: kind))
                        .font(OCDesignTokens.Font.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: OCDesignTokens.Geometry.paddingS)
                PermissionStatusChip(status: status)
            }
            if status != .granted {
                HStack(spacing: OCDesignTokens.Geometry.paddingS) {
                    if status == .requestNeeded || status == .unknown {
                        GrantAccessButton(
                            isPrimary: PermissionCardText.isRequired(for: kind),
                            action: {
                                Task {
                                    await model.requestPermission(kind)
                                }
                            })
                    }
                    Button(OCUIStrings.openSystemSettings) {
                        model.openSystemSettings(pane)
                    }
                    .buttonStyle(.link)
                    .controlSize(.small)
                }
                .padding(.leading, 28)
            }
        }
        .padding(.vertical, OCDesignTokens.Geometry.paddingXS)
    }
}

/// Crisp button chrome for permission grant actions: prominent for
/// required Screen Recording, bordered with clear contrast for optional
/// grants across both light and dark appearances.
struct GrantAccessButton: View {
    let isPrimary: Bool
    let action: () -> Void

    var body: some View {
        if isPrimary {
            Button(OCUIStrings.grantAccess, action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        } else {
            Button(OCUIStrings.grantAccess, action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.primary)
        }
    }
}
