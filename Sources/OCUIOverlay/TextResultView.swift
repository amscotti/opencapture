import Foundation
import OCDesign
import SwiftUI

/// One link offered from recognized text.
public struct TextResultLink: Sendable, Hashable, Equatable {
    public var title: String
    public var url: URL

    public init(title: String, url: URL) {
        self.title = title
        self.url = url
    }
}

/// OCR result panel: recognized text with Copy, detected links with
/// Open, and QR payloads with Copy. Opening a link is always an
/// explicit button press — recognition never navigates on its own.
@Observable @MainActor
public final class TextResultModel {
    public var text: String
    public var links: [TextResultLink]
    public var qrPayloads: [String]
    /// True while recognition runs: the panel shows an indeterminate
    /// progress row (Vision reports no fractional progress).
    public var isRecognizing: Bool

    public init(
        text: String, links: [TextResultLink] = [], qrPayloads: [String] = [],
        isRecognizing: Bool = false
    ) {
        self.text = text
        self.links = links
        self.qrPayloads = qrPayloads
        self.isRecognizing = isRecognizing
    }

    public var hasFindings: Bool {
        !text.isEmpty || !links.isEmpty || !qrPayloads.isEmpty
    }
}

public struct TextResultView: View {
    @Bindable var model: TextResultModel
    public var onCopyText: (String) -> Void
    public var onOpenLink: (URL) -> Void
    public var onClose: () -> Void

    public init(
        model: TextResultModel,
        onCopyText: @escaping (String) -> Void,
        onOpenLink: @escaping (URL) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.model = model
        self.onCopyText = onCopyText
        self.onOpenLink = onOpenLink
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            Text(OCOverlayStrings.textResultTitle)
                .font(OCDesignTokens.Font.headline)
            if model.isRecognizing {
                HStack {
                    ProgressView()
                        .controlSize(.small)
                    Text(OCOverlayStrings.textResultRecognizing)
                        .foregroundStyle(.secondary)
                }
            } else if model.text.isEmpty {
                Text(OCOverlayStrings.textResultEmpty)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    Text(model.text)
                        .font(OCDesignTokens.Font.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
                Button {
                    onCopyText(model.text)
                } label: {
                    Label(OCOverlayStrings.textResultCopy, systemImage: "doc.on.doc")
                }
            }
            if !model.qrPayloads.isEmpty {
                Text(OCOverlayStrings.textResultCodes)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
                ForEach(Array(model.qrPayloads.enumerated()), id: \.offset) { _, payload in
                    HStack {
                        Text(payload)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button(OCOverlayStrings.textResultCopy) {
                            onCopyText(payload)
                        }
                    }
                }
            }
            if !model.links.isEmpty {
                Text(OCOverlayStrings.textResultLinks)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
                ForEach(Array(model.links.enumerated()), id: \.offset) { _, link in
                    Button {
                        onOpenLink(link.url)
                    } label: {
                        Label(link.title, systemImage: "link")
                    }
                    .buttonStyle(.link)
                }
            }
            HStack {
                Spacer()
                Button(OCOverlayStrings.textResultClose, action: onClose)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(OCDesignTokens.Geometry.paddingL)
        .frame(width: 380)
    }
}
