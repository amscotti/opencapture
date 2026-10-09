import CoreGraphics
import CoreVideo
import Foundation
import Testing

@testable import OCRecording

/// The preview tap passes every frame downstream untouched while
/// forwarding throttled CGImage previews to its sink.
@Suite struct CameraPreviewTapTests {
    @Test func passesEveryFrameDownstream() async {
        let inner = RecordingFakes.Camera()
        let tap = CameraPreviewTap(wrapping: inner)
        let collected = FrameCollector()
        let draining = Task {
            for await frame in tap.frames {
                await collected.append(frame.hostTime)
            }
        }
        inner.emit(count: 5, firstHost: 100, step: 0.05)
        await inner.stop()
        await draining.value
        let hosts = await collected.hosts
        #expect(hosts.count == 5)
        #expect(hosts.first == 100)
        #expect(hosts == hosts.sorted())
    }

    @Test func throttlesPreviewsByHostInterval() async {
        let inner = RecordingFakes.Camera()
        let tap = CameraPreviewTap(wrapping: inner, minInterval: 0.1)
        let previews = PreviewCollector()
        tap.onPreview = { image in
            Task { await previews.append(width: image.width, height: image.height) }
        }
        let draining = Task {
            for await _ in tap.frames {}
        }
        // Hosts 0, 0.05, …, 0.45: previews at 0, 0.1, …, 0.4.
        inner.emit(count: 10, firstHost: 0, step: 0.05)
        await inner.stop()
        await draining.value
        // The sink hops through Tasks; drain until the count lands.
        var sizes: [(Int, Int)] = []
        for _ in 0..<100 {
            sizes = await previews.sizes
            if sizes.count == 5 {
                break
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(sizes.count == 5)
        #expect(sizes.allSatisfy { $0 == (160, 120) })
    }

    @Test func noSinkStillPassesFrames() async {
        let inner = RecordingFakes.Camera()
        let tap = CameraPreviewTap(wrapping: inner)
        let collected = FrameCollector()
        let draining = Task {
            for await frame in tap.frames {
                await collected.append(frame.hostTime)
            }
        }
        inner.emit(count: 3, firstHost: 7, step: 1)
        await inner.stop()
        await draining.value
        let hosts = await collected.hosts
        #expect(hosts.count == 3)
        #expect(hosts.first == 7)
    }
}

private actor FrameCollector {
    var hosts: [Double] = []

    func append(_ host: Double) {
        hosts.append(host)
    }
}

private actor PreviewCollector {
    var sizes: [(Int, Int)] = []

    func append(width: Int, height: Int) {
        sizes.append((width, height))
    }
}
