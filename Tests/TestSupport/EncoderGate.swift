/// Process-wide serialization for tests that open real encoder,
/// probe, or export sessions (AVAssetWriter, VideoToolbox encodes,
/// AVAssetExportSession). Concurrent sessions starve each other on
/// shared media resources and flake with writer failures, pump
/// overruns, and timing drift; the shipping app only ever runs one
/// session, so serializing here matches production. Suite-level
/// `.serialized` traits cannot express this: suites still overlap.
public enum EncoderGate {
    private static let gate = Gate()

    public static func run<T: Sendable>(
        _ body: @Sendable () async throws -> T
    ) async throws -> T {
        try await gate.run(body)
    }

    public static func run<T: Sendable>(
        _ body: @Sendable () async -> T
    ) async -> T {
        await gate.run(body)
    }

    private actor Gate {
        func run<T: Sendable>(
            _ body: @Sendable () async throws -> T
        ) async throws -> T {
            try await body()
        }

        func run<T: Sendable>(
            _ body: @Sendable () async -> T
        ) async -> T {
            await body()
        }
    }
}
