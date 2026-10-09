import Foundation
import OCCore
import VideoToolbox

/// Hardware-encoding evidence for Studio exports. AVAssetWriter
/// selects the encoder internally; this probe records whether a
/// hardware path exists for the export codec so gate evidence names
/// the backend instead of assuming it.
public enum StudioHardware {
    public enum Backend: String, Sendable, Equatable {
        case hardware
        case software
        case unknown
    }

    public struct EncoderReport: Sendable, Equatable {
        public var codec: RecordingVideoCodec
        public var backend: Backend
        public var encoderID: String?

        public init(codec: RecordingVideoCodec, backend: Backend, encoderID: String? = nil) {
            self.codec = codec
            self.backend = backend
            self.encoderID = encoderID
        }
    }

    /// Probes the VideoToolbox encoder list for `codec`. The verdict
    /// comes from the encoder list's `IsHardwareAccelerated` flag —
    /// never a substring guess, so a host whose default encoder is
    /// Apple-branded software cannot be misreported as hardware.
    public static func probe(codec: RecordingVideoCodec) -> EncoderReport {
        let codecType: CMVideoCodecType = codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
        var encoderID: CFString?
        var supported: CFDictionary?
        let status = VTCopySupportedPropertyDictionaryForEncoder(
            width: 1920, height: 1080,
            codecType: codecType,
            encoderSpecification: nil,
            encoderIDOut: &encoderID,
            supportedPropertiesOut: &supported)
        guard status == noErr else {
            return EncoderReport(codec: codec, backend: .unknown)
        }
        let id = (encoderID as String?) ?? ""
        // kVTVideoEncoderList_IsHardwareAccelerated in the property
        // dictionary: the documented per-encoder hardware flag.
        let hardwareFlag =
            (supported as? [String: Any])?[
                kVTVideoEncoderList_IsHardwareAccelerated as String
            ] as? Bool
        if let hardware = hardwareFlag {
            return EncoderReport(
                codec: codec, backend: hardware ? .hardware : .software, encoderID: id.isEmpty ? nil : id)
        }
        if id.isEmpty {
            return EncoderReport(codec: codec, backend: .unknown)
        }
        return EncoderReport(codec: codec, backend: .unknown, encoderID: id)
    }
}
