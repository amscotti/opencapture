import AppKit
import Foundation
import OCDesign
import SwiftUI

/// About preferences pane: version, license, credits, and the local-only
/// networking note.
public struct AboutPaneView: View {
    /// Icon size tracks the user's text-size setting.
    @ScaledMetric private var iconSize: CGFloat = 64

    public init() {}

    public var body: some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: OCDesignTokens.Geometry.paddingM) {
                    Image(nsImage: appIcon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: iconSize, height: iconSize)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
                        Text(OCUIStrings.aboutTitle)
                            .font(OCDesignTokens.Font.title)
                        Text(OCUIStrings.aboutTagline)
                            .font(OCDesignTokens.Font.body)
                        Text(versionText)
                            .font(OCDesignTokens.Font.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .padding(.vertical, OCDesignTokens.Geometry.paddingS)
            }
            Section {
                Label(OCUIStrings.aboutNoNetwork, systemImage: "wifi.slash")
                    .font(OCDesignTokens.Font.callout)
            }
            Section {
                Text(OCUIStrings.aboutLicense)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
                Text(OCUIStrings.aboutCredits)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(OCUIStrings.aboutTab)
    }

    private var appIcon: NSImage {
        let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundleURL.path)
        if Bundle.main.bundleURL.pathExtension == "app" {
            return icon
        }
        return NSApplication.shared.applicationIconImage ?? icon
    }

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        switch (version, build) {
        case (let version?, let build?):
            return String(format: OCUIStrings.aboutVersion, version, build)
        case (let version?, nil):
            return String(format: OCUIStrings.aboutVersion, version, "?")
        default:
            return String(format: OCUIStrings.aboutVersion, "0.0", "?")
        }
    }
}
