import Foundation
import OCSettings
import Testing

@Suite struct SettingsImportFuzzTests {
    @Test func mutatedSettingsBlobsFailCleanlyNeverTrap() throws {
        // Deterministic byte-mutation fuzz over an encoded snapshot:
        // every mutant migrates or throws SettingsError — never traps,
        // and never surfaces a raw DecodingError to callers.
        let pristine = try SettingsMigration.encode(OCSettingsSnapshot.defaults)
        var rng = SettingsFuzzRNG(seed: 0x5E77_1EF0)
        for iteration in 0..<256 {
            let mutant = mutate(pristine, rng: &rng)
            do {
                _ = try SettingsMigration.migrate(mutant)
            } catch is SettingsError {
                // Expected: corrupt or newer-schema mutants refuse cleanly.
            } catch {
                Issue.record("non-SettingsError from mutant \(iteration): \(error)")
            }
        }
    }

    @Test func truncatedAndEmptyBlobsFailCleanly() throws {
        let pristine = try SettingsMigration.encode(OCSettingsSnapshot.defaults)
        #expect(throws: SettingsError.self) { try SettingsMigration.migrate(Data()) }
        for length in [1, 2, 7, pristine.count / 2, pristine.count - 1] {
            let prefix = pristine.prefix(length)
            do {
                _ = try SettingsMigration.migrate(Data(prefix))
            } catch is SettingsError {
                // Expected.
            } catch {
                Issue.record("non-SettingsError from \(length)-byte prefix: \(error)")
            }
        }
        // nil stays first-launch; it is not corruption.
        #expect(try SettingsMigration.migrate(nil) == OCSettingsSnapshot.defaults)
    }

    private func mutate(_ data: Data, rng: inout SettingsFuzzRNG) -> Data {
        var mutant = data
        switch rng.next() % 4 {
        case 0:
            // Byte flips.
            let hits = 1 + Int(rng.next() % 4)
            for _ in 0..<hits {
                let index = Int(rng.next() % UInt64(mutant.count))
                mutant[index] = UInt8(rng.next() % 256)
            }
        case 1:
            // Splice: overwrite a run with bytes from elsewhere.
            let length = 1 + Int(rng.next() % 16)
            let source = Int(rng.next() % UInt64(mutant.count))
            let target = Int(rng.next() % UInt64(mutant.count))
            for offset in 0..<length {
                mutant[(target + offset) % mutant.count] = mutant[(source + offset) % mutant.count]
            }
        case 2:
            // Truncate at a random point (never empty: covered separately).
            let length = 1 + Int(rng.next() % UInt64(mutant.count))
            mutant = mutant.prefix(length)
        default:
            // Insert random bytes at a random point.
            let count = 1 + Int(rng.next() % 8)
            var insertion = Data()
            for _ in 0..<count {
                insertion.append(UInt8(rng.next() % 256))
            }
            let index = Int(rng.next() % UInt64(mutant.count + 1))
            mutant.insert(contentsOf: insertion, at: index)
        }
        return mutant
    }
}

/// SplitMix64: deterministic PRNG for the settings fuzz. Fixed seed,
/// no entropy, stable across runs and machines.
private struct SettingsFuzzRNG {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixer = state
        mixer = (mixer ^ (mixer >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixer = (mixer ^ (mixer >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixer ^ (mixer >> 31)
    }
}
