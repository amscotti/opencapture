import AppKit
import Foundation
import OCCore
import UniformTypeIdentifiers

/// An immutable, flattened drag representation (QAO-03/REC-15/IO-02).
/// Movie files stay on disk; encoded images can transfer without staging.
public struct FileDragContent: Sendable {
    public enum Source: Sendable {
        case file(URL)
        case bytes(Data)
    }

    public let source: Source
    public let filename: String
    public let typeIdentifier: String

    public init(source: Source, filename: String, type: UTType) throws {
        guard type.conforms(to: .data), !filename.isEmpty, filename != ".", filename != "..",
            !filename.contains("/"), !filename.contains("\\"), !filename.contains("\0")
        else {
            throw OCError(code: .outputFailed, details: ["reason": "invalid-drag-content"])
        }
        if case .file(let url) = source, !url.isFileURL || !(url.host ?? "").isEmpty {
            throw OCError(code: .outputFailed, details: ["reason": "nonlocal-drag-file"])
        }
        self.source = source
        self.filename = filename
        typeIdentifier = type.identifier
    }

    fileprivate func write(to destination: URL) throws {
        guard destination.isFileURL, (destination.host ?? "").isEmpty else {
            throw OCError(code: .fileCommitFailed, details: ["reason": "nonlocal-drag-destination"])
        }
        switch source {
        case .file(let url): try FileManager.default.copyItem(at: url, to: destination)
        case .bytes(let data): try data.write(to: destination, options: .withoutOverwriting)
        }
    }
}

/// Separates the pointer session from delayed file-promise consumption.
/// Providers retain this delegate and its lease until delivery is finished;
/// `finishDragging` only resumes the source UI's timer (QAO-03/08).
@MainActor
public final class FileDragTransfer: NSObject, NSFilePromiseProviderDelegate {
    public nonisolated let content: FileDragContent
    private let onDragEnded: (() -> Void)?
    private let onRelease: (() -> Void)?
    private var dragEnded = false
    private static let writeQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.opencapture.drag-files"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    public init(content: FileDragContent, onDragEnded: (() -> Void)? = nil, onRelease: (() -> Void)? = nil) {
        self.content = content
        self.onDragEnded = onDragEnded
        self.onRelease = onRelease
        super.init()
    }

    /// Includes file promises plus exact bytes or a real movie-file URL.
    public func makePasteboardWriter() -> NSFilePromiseProvider { FileDragPromiseProvider(owner: self) }

    /// Called for a successful, cancelled, or interrupted pointer drag.
    public func finishDragging() {
        guard !dragEnded else { return }
        dragEnded = true
        onDragEnded?()
    }

    public func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String)
        -> String
    {
        content.filename
    }

    public nonisolated func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        do {
            try content.write(to: url)
            completionHandler(nil)
        } catch {
            completionHandler(OCError(code: .fileCommitFailed, recovery: .retry, details: ["operation": "drag-copy"]))
        }
    }

    public func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { Self.writeQueue }

    isolated deinit {
        if !dragEnded { onDragEnded?() }
        onRelease?()
    }
}

/// NSFilePromiseProvider.delegate is weak. Keep its immutable content and
/// resource owner alive even after the source card/window disappears.
@MainActor
private final class FileDragPromiseProvider: NSFilePromiseProvider {
    private let owner: FileDragTransfer

    init(owner: FileDragTransfer) {
        self.owner = owner
        super.init()
        fileType = owner.content.typeIdentifier
        delegate = owner
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        let extra: NSPasteboard.PasteboardType
        switch owner.content.source {
        case .file: extra = .fileURL
        case .bytes: extra = NSPasteboard.PasteboardType(owner.content.typeIdentifier)
        }
        let types = super.writableTypes(for: pasteboard)
        return types.contains(extra) ? types : types + [extra]
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        switch owner.content.source {
        case .file(let url) where type == .fileURL: return url.absoluteString
        case .bytes(let data) where type.rawValue == owner.content.typeIdentifier: return data
        default: return super.pasteboardPropertyList(forType: type)
        }
    }
}
