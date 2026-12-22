import CoreGraphics
import Foundation
import OCAnnotation
import OCBackground
import OCCore

/// Editor benchmarks: 4K open-to-interactive, annotated re-render,
/// long-image tiles, and background composition. Interactive 8K
/// pan/zoom needs a GUI session and is reported as gui-required.
enum EditorBenchmarkMeasure {
    static func measureEditor() -> [CaptureBenchmark.ScenarioResult] {
        measureOpen() + measureTiles() + measureCompose() + measureInteractive()
    }

    /// Open-to-interactive: document build plus first full render of a
    /// fixed 3840×2160 image carrying ten objects. Threshold: p95
    /// ≤400ms over 20 warm runs. Text-bounds priming runs on a
    /// background queue and is not part of the measured path.
    private static func measureOpen() -> [CaptureBenchmark.ScenarioResult] {
        let photo = CaptureBenchmark.require(
            CaptureBenchmark.renderFixture(width: 3840, height: 2160), what: "4k")
        let objects = fixtureObjects()
        let open = CaptureBenchmark.bench(
            name: "editor-open-4k", fixture: "3840x2160 + 10 objects, build + first render",
            runs: 20, warmup: 2
        ) {
            let document = AnnotationDocument(baseImage: photo, objects: objects)
            _ = AnnotationRenderer.render(document)
        }
        var document = AnnotationDocument(baseImage: photo, objects: objects)
        let rerender = CaptureBenchmark.bench(
            name: "editor-rerender", fixture: "3840x2160 mutate + re-render", runs: 20, warmup: 2
        ) {
            let command = AddObjectCommand(object: objects[0])
            _ = try? command.apply(to: &document)
            _ = AnnotationRenderer.render(document)
            _ = try? command.revert(to: &document)
        }
        return [open, rerender]
    }

    /// Long-image navigation: a 2000×20000 capture pages through
    /// canvas-space region tiles, so preview never holds the full
    /// raster. Measures one tile render; memory stays tile-bounded by
    /// construction (each render allocates one tile).
    private static func measureTiles() -> [CaptureBenchmark.ScenarioResult] {
        let long = CaptureBenchmark.require(
            CaptureBenchmark.renderFixture(width: 2000, height: 20000), what: "long")
        let document = AnnotationDocument(baseImage: long, objects: fixtureObjects())
        let tile = CaptureBenchmark.bench(
            name: "editor-tile-20k", fixture: "2000x20000, one 2000x2000 region tile",
            runs: 20, warmup: 2
        ) {
            _ = AnnotationRenderer.render(
                document, region: CGRect(x: 0, y: 9000, width: 2000, height: 2000))
        }
        return [tile]
    }

    private static func measureCompose() -> [CaptureBenchmark.ScenarioResult] {
        let content = CaptureBenchmark.require(
            CaptureBenchmark.renderFixture(width: 800, height: 600), what: "content")
        let waves = CaptureBenchmark.bench(
            name: "editor-background-compose", fixture: "800x600 content on waves design",
            runs: 20, warmup: 2
        ) {
            _ = BackgroundRenderer.compose(
                content: content,
                style: BackgroundStyle(fill: .library(designID: "linear-dusk"), padding: 48))
        }
        let shadowed = CaptureBenchmark.bench(
            name: "editor-bg-shadow-compose",
            fixture: "1280x720 + padding/corner/shadow",
            runs: 10, warmup: 1
        ) {
            _ = BackgroundRenderer.compose(
                content: CaptureBenchmark.require(
                    CaptureBenchmark.renderFixture(width: 1280, height: 720), what: "shadow-content"),
                style: BackgroundStyle(
                    fill: .library(designID: "linear-dusk"), padding: 48,
                    contentCornerRadius: 12, shadowRadius: 20, shadowOpacity: 0.4, shadowOffsetY: 8))
        }
        return [waves, shadowed]
    }

    private static func measureInteractive() -> [CaptureBenchmark.ScenarioResult] {
        [
            CaptureBenchmark.ScenarioResult(
                name: "editor-pan-zoom-8k", fixture: "8K document pan/zoom ≥60fps",
                stats: nil, status: "gui-required")
        ]
    }

    /// Ten deterministic objects spread over a large canvas.
    private static func fixtureObjects() -> [AnnotationObject] {
        (0..<10).map { index in
            let offset = Double(index) * 180
            return .arrow(
                id: UUID(),
                object: ArrowObject(
                    start: CodablePoint(x: 100 + offset, y: 100 + offset),
                    end: CodablePoint(x: 260 + offset, y: 220 + offset)))
        }
    }
}
