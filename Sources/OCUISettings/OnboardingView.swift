import AppKit
import OCDesign
import OCPlatform
import SwiftUI

/// First-launch onboarding: welcome copy plus live permission cards for
/// every `PermissionKind`, a draggable app tile for System Settings, and
/// grant/open links. File import, editing, and export stay usable without
/// any grant; capture paths re-check at use time. Status refreshes
/// automatically on activation and via the explicit refresh action.
public struct OnboardingView: View {
    @Bindable private var model: SettingsViewModel
    private let onOpenSettings: () -> Void

    public init(model: SettingsViewModel, onOpenSettings: @escaping () -> Void = {}) {
        self.model = model
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
                Text(OCUIStrings.onboardingTitle)
                    .font(OCDesignTokens.Font.title)
                Text(OCUIStrings.onboardingSubtitle)
                    .font(OCDesignTokens.Font.body)
                    .foregroundStyle(.secondary)
                HStack(spacing: OCDesignTokens.Geometry.paddingM) {
                    promise(text: OCUIStrings.onboardingFast, symbol: "bolt.fill")
                    promise(text: OCUIStrings.onboardingLocal, symbol: "macbook")
                    promise(text: OCUIStrings.onboardingFree, symbol: "gift")
                }
                .padding(.top, OCDesignTokens.Geometry.paddingXS)
            }
            Divider()
            HStack {
                Text(OCUIStrings.permissionsHeader)
                    .font(OCDesignTokens.Font.headline)
                Spacer()
                Button {
                    Task {
                        await model.refreshPermissions()
                    }
                } label: {
                    Label(OCUIStrings.refreshPermissions, systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
                    AppDragTileView(
                        bundleURL: model.appBundleURL,
                        onRevealInFinder: { model.revealAppInFinder() },
                        onCopyPath: { model.copyAppPathToPasteboard() })
                    ForEach(PermissionKind.allCases, id: \.self) { kind in
                        PermissionCardView(
                            kind: kind,
                            status: model.permissions?.status(kind) ?? .unknown,
                            onGrant: { Task { await model.requestPermission(kind) } },
                            onOpenSettings: {
                                model.openSystemSettings(PermissionCardText.settingsPane(for: kind))
                            })
                    }
                    Text(OCUIStrings.onboardingPartialNote)
                        .font(OCDesignTokens.Font.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, OCDesignTokens.Geometry.paddingXS)
                }
                .padding(.trailing, OCDesignTokens.Geometry.paddingXS)
            }
            Divider()
            HStack {
                Button(OCUIStrings.onboardingOpenSettings, action: onOpenSettings)
                    .buttonStyle(.link)
                Spacer()
                Button(OCUIStrings.onboardingContinue) {
                    Task {
                        await model.completeOnboarding()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(OCDesignTokens.Geometry.paddingL)
        .frame(minWidth: 500, minHeight: 540)
        .ocToast(item: toastBinding)
        .ocErrorAlert(item: $model.presentedError) { error, recovery in
            if recovery == .openSettings {
                model.openSystemSettings(SettingsViewModel.systemSettingsPane(forErrorID: error.id))
            }
        }
        .task {
            await model.refreshAll()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                await model.refreshPermissions()
            }
        }
    }

    private func promise(text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(OCDesignTokens.Font.callout)
            .foregroundStyle(.secondary)
    }

    private var toastBinding: Binding<ToastItem?> {
        Binding(
            get: { model.toastCenter.current },
            set: { if $0 == nil { model.toastCenter.dismiss() } })
    }
}

/// One permission card: icon, title, requirement badge, status chip,
/// why-copy, relaunch guidance for Screen Recording, and grant path.
/// Granted cards show no button; denied cards link to System Settings
/// because the OS will not prompt again in-app.
public struct PermissionCardView: View {
    private let kind: PermissionKind
    private let status: PermissionStatus
    private let onGrant: () -> Void
    private let onOpenSettings: () -> Void

    public init(
        kind: PermissionKind, status: PermissionStatus, onGrant: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.kind = kind
        self.status = status
        self.onGrant = onGrant
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
            HStack(spacing: OCDesignTokens.Geometry.paddingS) {
                Image(systemName: PermissionCardText.symbol(for: kind))
                    .foregroundStyle(OCDesignTokens.Color.accentPrimary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(PermissionCardText.title(for: kind))
                    .font(OCDesignTokens.Font.headline)
                Text(PermissionCardText.requirementLabel(for: kind))
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: OCDesignTokens.Geometry.paddingS)
                PermissionStatusChip(status: status)
            }
            Text(PermissionCardText.why(for: kind))
                .font(OCDesignTokens.Font.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if kind == .screenRecording && status != .granted {
                Label(OCUIStrings.relaunchNote, systemImage: "arrow.triangle.2.circlepath")
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            switch status {
            case .granted:
                EmptyView()
            case .denied, .unavailable:
                Button(OCUIStrings.openSystemSettings, action: onOpenSettings)
                    .buttonStyle(.link)
            case .requestNeeded, .unknown:
                HStack(spacing: OCDesignTokens.Geometry.paddingS) {
                    GrantAccessButton(isPrimary: PermissionCardText.isRequired(for: kind), action: onGrant)
                    Button(OCUIStrings.openSystemSettings, action: onOpenSettings)
                        .buttonStyle(.link)
                        .controlSize(.small)
                }
            }
        }
        .padding(OCDesignTokens.Geometry.paddingM)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM)
                .strokeBorder(.separator.opacity(0.65), lineWidth: 0.75)
        )
        .accessibilityElement(children: .contain)
    }
}
