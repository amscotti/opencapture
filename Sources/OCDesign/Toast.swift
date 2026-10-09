import Foundation
import Observation
import SwiftUI

/// Toast emphasis. State is never color-alone: every style pairs its tint
/// with a distinct symbol.
public enum ToastStyle: Sendable, Equatable {
    case confirmation
    case warning
    case error

    var symbol: String {
        switch self {
        case .confirmation: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }
}

/// Toast announcement formats. The message stays caller-localized;
/// only the style prefix lives in this module's catalog.
public enum OCToastStrings {
    public static func text(_ key: String) -> String {
        OCDesignBundle.bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    public static var confirmed: String { text("toast.confirmed") }
    public static var warning: String { text("toast.warning") }
    public static var error: String { text("toast.error") }
}

/// One toast message. The message is caller-localized text; the toast is a
/// dumb view so feature strings stay in their owning module's catalog.
public struct ToastItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let message: String
    public let style: ToastStyle

    public init(id: UUID = UUID(), message: String, style: ToastStyle = .confirmation) {
        self.id = id
        self.message = message
        self.style = style
    }
}

/// Presents toasts with timed auto-dismiss. Only the newest toast shows;
/// showing another replaces the current one and restarts the timer.
@Observable
@MainActor
public final class ToastCenter {
    public private(set) var current: ToastItem?
    private var generation = 0

    public init() {}

    public func show(_ message: String, style: ToastStyle = .confirmation) {
        generation += 1
        let shown = generation
        current = ToastItem(message: message, style: style)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self else {
                return
            }
            if self.generation == shown {
                self.current = nil
            }
        }
    }

    public func dismiss() {
        generation += 1
        current = nil
    }
}

/// Floating confirmation pill. Appears near the surface that completed the
/// operation; tap dismisses early.
public struct ToastView: View {
    private let item: ToastItem
    private let onDismiss: () -> Void

    public init(item: ToastItem, onDismiss: @escaping () -> Void = {}) {
        self.item = item
        self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingS) {
            Image(systemName: item.style.symbol)
                .font(.callout)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(item.message)
                .font(OCDesignTokens.Font.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .padding(.horizontal, OCDesignTokens.Geometry.paddingM)
        .padding(.vertical, OCDesignTokens.Geometry.paddingS)
        .background(
            OCGlassBackground(shape: RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusM))
        )
        .ocShadow(OCDesignTokens.Shadow.soft)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .onTapGesture(perform: onDismiss)
    }

    private var tint: Color {
        switch item.style {
        case .confirmation: return OCDesignTokens.Color.successGreen
        case .warning: return OCDesignTokens.Color.warningOrange
        case .error: return OCDesignTokens.Color.errorRed
        }
    }

    private var accessibilityLabel: String {
        switch item.style {
        case .confirmation: return String(format: OCToastStrings.confirmed, item.message)
        case .warning: return String(format: OCToastStrings.warning, item.message)
        case .error: return String(format: OCToastStrings.error, item.message)
        }
    }
}

/// Toast presenter: drops the slide under Reduce Motion so the toast
/// crossfades instead.
private struct OCToastPresenter: View {
    @Binding var item: ToastItem?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let current = item {
            ToastView(item: current) {
                item = nil
            }
            .padding(.top, OCDesignTokens.Geometry.paddingM)
            .transition(OCDesignTokens.Motion.slideTransition(edge: .top, reduceMotion: reduceMotion))
        }
    }
}

extension View {
    /// Overlays the bound toast above the view's content with the standard
    /// card motion. Clearing the binding dismisses.
    public func ocToast(item: Binding<ToastItem?>) -> some View {
        overlay(alignment: .top) {
            OCToastPresenter(item: item)
        }
        .animation(.easeOut(duration: OCDesignTokens.Motion.card), value: item.wrappedValue)
    }
}
