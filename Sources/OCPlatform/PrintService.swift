import AppKit
import CoreGraphics
import Foundation
import OCCore

/// Print page policy (IO-04): US Letter default geometry, half-inch
/// margins, page overlap for long captures. Images fit the content
/// width; tall images paginate vertically.
public struct PrintPageSpec: Sendable, Equatable {
    public var pageWidthPoints: Double
    public var pageHeightPoints: Double
    public var marginPoints: Double
    public var overlapPoints: Double

    public init(
        pageWidthPoints: Double = 612,
        pageHeightPoints: Double = 792,
        marginPoints: Double = 36,
        overlapPoints: Double = 24
    ) {
        self.pageWidthPoints = pageWidthPoints
        self.pageHeightPoints = pageHeightPoints
        self.marginPoints = marginPoints
        self.overlapPoints = overlapPoints
    }

    public var contentWidth: Double { pageWidthPoints - 2 * marginPoints }
    public var contentHeight: Double { pageHeightPoints - 2 * marginPoints }

    public static let `default` = PrintPageSpec()
}

/// One printable page: the source pixel rect it covers and the rect it
/// fills on the page. Pixel rects tile the source with the spec overlap;
/// each page renders only its own crop, so long captures never force a
/// giant full-image allocation at print time.
public struct PrintPage: Sendable, Equatable {
    /// Source pixels (Quartz space, origin top-left in pixel rows).
    public let sourceRect: CGRect
    /// Destination on the page in points.
    public let destRect: CGRect

    public init(sourceRect: CGRect, destRect: CGRect) {
        self.sourceRect = sourceRect
        self.destRect = destRect
    }
}

public enum PrintPagePlan {
    /// Plans pages for an image of `pixelWidth`×`pixelHeight`. Throws
    /// `printFailed` for empty images or unusable specs.
    public static func plan(
        pixelWidth: Int, pixelHeight: Int, spec: PrintPageSpec = .default
    ) throws -> [PrintPage] {
        guard pixelWidth > 0, pixelHeight > 0 else {
            throw OCError(code: .printFailed, details: ["reason": "empty-image"])
        }
        guard spec.contentWidth > 0, spec.contentHeight > 0,
            spec.overlapPoints >= 0, spec.overlapPoints < spec.contentHeight
        else {
            throw OCError(code: .printFailed, details: ["reason": "bad-spec"])
        }
        let scale = spec.contentWidth / Double(pixelWidth)
        let scaledHeight = Double(pixelHeight) * scale
        let stride = spec.contentHeight - spec.overlapPoints
        let pageCount = max(1, Int(ceil((scaledHeight - spec.overlapPoints) / stride)))
        var pages: [PrintPage] = []
        pages.reserveCapacity(pageCount)
        for index in 0..<pageCount {
            let topPoints = Double(index) * stride
            let bottomPoints = min(scaledHeight, topPoints + spec.contentHeight)
            let topPixels = Int((topPoints / scale).rounded(.down))
            let bottomPixels = min(pixelHeight, Int((bottomPoints / scale).rounded(.up)))
            let source = CGRect(
                x: 0, y: topPixels, width: pixelWidth, height: max(1, bottomPixels - topPixels))
            let dest = CGRect(
                x: spec.marginPoints, y: spec.marginPoints,
                width: spec.contentWidth, height: bottomPoints - topPoints)
            pages.append(PrintPage(sourceRect: source, destRect: dest))
        }
        return pages
    }
}

/// Prints flattened render output (IO-04). Callers pass the flattened
/// image — including opaque redactions — never a document or source
/// layer, so masked pixels cannot leak onto paper or PDF.
public enum PrintService {
    /// Runs the print panel for one flattened image. Long captures
    /// paginate per `PrintPagePlan`; every page draws only its crop.
    @MainActor
    public static func print(image: CGImage, title: String, spec: PrintPageSpec = .default) throws {
        let pages = try PrintPagePlan.plan(
            pixelWidth: image.width, pixelHeight: image.height, spec: spec)
        let printInfo = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
        printInfo.jobDisposition = .spool
        let view = PrintImageView(image: image, pages: pages, spec: spec)
        view.frame = CGRect(
            x: 0, y: 0, width: spec.pageWidthPoints, height: spec.pageHeightPoints)
        let operation = NSPrintOperation(view: view, printInfo: printInfo)
        operation.jobTitle = title
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        guard operation.run() else {
            throw OCError(code: .printFailed, details: ["reason": "cancelled-or-failed"])
        }
    }
}

/// NSView that paginates a flattened image: one planned page per sheet,
/// each drawing only its cropped tile.
final class PrintImageView: NSView {
    private let image: CGImage
    private let pages: [PrintPage]
    private let spec: PrintPageSpec

    init(image: CGImage, pages: [PrintPage], spec: PrintPageSpec) {
        self.image = image
        self.pages = pages
        self.spec = spec
        super.init(frame: CGRect(x: 0, y: 0, width: spec.pageWidthPoints, height: spec.pageHeightPoints))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee.location = 1
        range.pointee.length = pages.count
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        bounds
    }

    /// Top-aligns `page.destRect` inside the unflipped page view.
    static func drawnRect(for page: PrintPage, spec: PrintPageSpec) -> CGRect {
        CGRect(
            x: page.destRect.origin.x,
            y: spec.pageHeightPoints - spec.marginPoints - page.destRect.height,
            width: page.destRect.width,
            height: page.destRect.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let pageIndex = max(0, min(NSPrintOperation.current?.currentPage ?? 1, pages.count) - 1)
        let page = pages[pageIndex]
        guard let tile = image.cropping(to: page.sourceRect.integralPixelRect) else {
            return
        }
        NSColor.white.setFill()
        bounds.fill()
        NSGraphicsContext.current?.imageInterpolation = .high
        let targetRect = Self.drawnRect(for: page, spec: spec)
        NSImage(cgImage: tile, size: targetRect.size)
            .draw(in: targetRect, from: .zero, operation: .sourceOver, fraction: 1)
    }
}

extension CGRect {
    /// Integral pixel rect clamped to sane bounds for `cropping(to:)`.
    fileprivate var integralPixelRect: CGRect {
        CGRect(
            x: max(0, origin.x.rounded(.down)),
            y: max(0, origin.y.rounded(.down)),
            width: max(1, width.rounded(.up)),
            height: max(1, height.rounded(.up)))
    }
}
