import OCDesign
import OCPlatform
import SwiftUI

/// First-launch onboarding: welcome copy plus permission cards with live
/// status chips, why-copy, and grant buttons. File import, editing, and
/// export stay usable without any grant; capture paths re-check at use
/// time. Status re-checks automatically — there is no manual re-check
/// button to go stale.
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
                .padding(.top, OCDesignTokens.Geometry.paddingS)
            }
            Divider()
            PermissionCardView(
                kind: .screenRecording,
                status: model.permissions?.status(.screenRecording) ?? .unknown,
                onGrant: { Task { await model.requestPermission(.screenRecording) } },
                onOpenSettings: { model.openSystemSettings(.screenRecording) })
            PermissionCardView(
                kind: .microphone,
                status: model.permissions?.status(.microphone) ?? .unknown,
                onGrant: { Task { await model.requestPermission(.microphone) } },
                onOpenSettings: { model.openSystemSettings(.microphone) })
            PermissionCardView(
                kind: .camera,
                status: model.permissions?.status(.camera) ?? .unknown,
                onGrant: { Task { await model.requestPermission(.camera) } },
                onOpenSettings: { model.openSystemSettings(.camera) })
            Text(OCUIStrings.optionalPermissionsNote)
                .font(OCDesignTokens.Font.caption)
                .foregroundStyle(.secondary)
            Text(OCUIStrings.onboardingPartialNote)
                .font(OCDesignTokens.Font.caption)
                .foregroundStyle(.secondary)
            Spacer()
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
        .frame(minWidth: 480, minHeight: 520)
        .ocToast(item: toastBinding)
        .ocErrorAlert(item: $model.presentedError) { error, recovery in
            if recovery == .openSettings {
                model.openSystemSettings(SettingsViewModel.systemSettingsPane(forErrorID: error.id))
            }
        }
        .task {
            await model.refreshAll()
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

/// One permission card: title, status chip, why-copy, and the grant path.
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
            HStack {
                Text(PermissionCardText.title(for: kind))
                    .font(OCDesignTokens.Font.headline)
                Spacer()
                statusChip
            }
            Text(PermissionCardText.why(for: kind))
                .font(OCDesignTokens.Font.callout)
                .foregroundStyle(.secondary)
            switch status {
            case .granted:
                EmptyView()
            case .denied, .unavailable:
                Button(OCUIStrings.openSystemSettings, action: onOpenSettings)
                    .buttonStyle(.link)
            case .requestNeeded, .unknown:
                HStack {
                    Button(OCUIStrings.grantAccess, action: onGrant)
                        .buttonStyle(.bordered)
                    Button(OCUIStrings.openSystemSettings, action: onOpenSettings)
                        .buttonStyle(.link)
                }
            }
        }
        .padding(OCDesignTokens.Geometry.paddingM)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM))
        .accessibilityElement(children: .contain)
    }

    private var statusChip: some View {
        Text(PermissionChipText.text(for: status))
            .font(OCDesignTokens.Font.caption)
            .padding(.horizontal, OCDesignTokens.Geometry.paddingS)
            .padding(.vertical, OCDesignTokens.Geometry.paddingXS)
            .background(chipColor.opacity(0.2), in: Capsule())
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
