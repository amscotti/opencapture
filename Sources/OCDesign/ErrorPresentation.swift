import AppKit
import Foundation
import OCCore
import SwiftUI

/// A localized, presentable form of an `OCError`. Identity is the stable
/// error code, so the same failure maps to the same presentation every
/// time. See the `error.*` keys in this module's String Catalog.
public struct PresentedError: Identifiable, Equatable, Sendable {
    /// Stable error code (for example `OC-PLAT-001`).
    public let id: String
    public let title: String
    public let message: String
    public let recovery: OCError.Recovery?
    /// Safe diagnostics for the Copy-details affordance. Identifiers and
    /// counts only — never captured payload data.
    public let detailsSummary: String

    public init(id: String, title: String, message: String, recovery: OCError.Recovery?, detailsSummary: String) {
        self.id = id
        self.title = title
        self.message = message
        self.recovery = recovery
        self.detailsSummary = detailsSummary
    }
}

/// Maps stable error codes to localized alert content. Unknown codes fall
/// back to the generic entry rather than leaking raw identifiers into UI.
public enum ErrorPresentation {
    public static func present(_ error: OCError) -> PresentedError {
        let bundle = OCDesignBundle.bundle
        func text(_ key: String) -> String {
            let resolved = bundle.localizedString(forKey: key, value: nil, table: nil)
            return resolved == key ? fallbackText(key) : resolved
        }
        let code = error.code.rawValue
        return PresentedError(
            id: code,
            title: text("error.\(code).title"),
            message: text("error.\(code).message"),
            recovery: error.recovery,
            detailsSummary: ([code] + error.details.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" })
                .joined(separator: " ")
        )
    }

    /// Catalog keys every error presentation resolves. Tests pin this list
    /// against the shipped catalog so a missing entry fails fast.
    public static func catalogKeys(for code: OCError.Code) -> (title: String, message: String) {
        ("error.\(code.rawValue).title", "error.\(code.rawValue).message")
    }

    private static func fallbackText(_ key: String) -> String {
        if key.hasSuffix(".title") {
            return bundleFallback("error.generic.title", default: "Something went wrong")
        }
        return bundleFallback("error.generic.message", default: "The operation could not be completed.")
    }

    private static func bundleFallback(_ key: String, default value: String) -> String {
        let resolved = OCDesignBundle.bundle.localizedString(forKey: key, value: nil, table: nil)
        return resolved == key ? value : resolved
    }
}

extension View {
    /// Presents the bound error as an alert with what-happened copy, the
    /// recovery affordance, and Copy details. The binding clears on dismiss.
    /// Recovery buttons only render when a handler is provided: a
    /// visible button that does nothing is worse than no button.
    public func ocErrorAlert(
        item: Binding<PresentedError?>,
        onRecovery: ((OCError.Recovery) -> Void)? = nil
    )
        -> some View
    {
        ocErrorAlert(
            item: item,
            onErrorRecovery: onRecovery.map { handler in
                { _, recovery in handler(recovery) }
            })
    }

    /// Presents the bound error and passes both the `PresentedError` and
    /// chosen `OCError.Recovery` to the handler before clearing the item.
    public func ocErrorAlert(
        item: Binding<PresentedError?>,
        onErrorRecovery: ((PresentedError, OCError.Recovery) -> Void)?
    )
        -> some View
    {
        alert(item.wrappedValue?.title ?? "", isPresented: item.isPresented, presenting: item.wrappedValue) { error in
            Button(catalogText("common.ok")) {
                item.wrappedValue = nil
            }
            if let onErrorRecovery, let recovery = error.recovery {
                Button(recoveryLabel(recovery)) {
                    item.wrappedValue = nil
                    onErrorRecovery(error, recovery)
                }
            }
            Button(catalogText("common.copyDetails")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(error.detailsSummary, forType: .string)
                item.wrappedValue = nil
            }
        } message: { error in
            Text(error.message)
        }
    }

    private func catalogText(_ key: String) -> String {
        let bundle = OCDesignBundle.bundle
        let resolved = bundle.localizedString(forKey: key, value: nil, table: nil)
        return resolved == key ? key : resolved
    }

    private func recoveryLabel(_ recovery: OCError.Recovery) -> String {
        switch recovery {
        case .retry: return catalogText("common.retry")
        case .chooseDifferentLocation: return catalogText("common.chooseDifferentLocation")
        case .openSettings: return catalogText("common.openSettings")
        case .reportIssue: return catalogText("common.reportIssue")
        }
    }
}

extension Binding where Value == PresentedError? {
    fileprivate var isPresented: Binding<Bool> {
        Binding<Bool>(
            get: { wrappedValue != nil },
            set: { if !$0 { wrappedValue = nil } })
    }
}
