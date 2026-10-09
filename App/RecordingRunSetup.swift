import AppKit
import CoreGraphics
import Foundation
import OCCore
import OCExport
import OCPlatform
import OCRecording
import OCSettings
import OCUIRecording

/// Resolved engine inputs for one recording run: target, geometry,
/// config, the exclusion list (with the HUD window), and the shown
/// HUD. Built before any source starts.
struct RecordingRunInputs {
    var target: RecordingTarget
    var geometry: OutputGeometry
    var mainHeight: CGFloat
    var config: RecordingConfig
    var excluding: [UInt32]
    var hud: RecordingHUDController
    var hudModel: RecordingHUDModel
    var bubble: CameraBubbleController?
    var bubbleModel: CameraBubbleModel?
    /// The recorded target in AppKit screen points. The camera
    /// monitor's on-screen frame maps into this to derive the export
    /// bubble placement (REC-06 position/size follow the monitor).
    var targetFrameAppKit: CGRect?
}

/// QAO card inputs for a delivered movie.
struct MovieQAOCard {
    var prepared: PreparedImage
    var filename: String
    var savedURL: URL?
    var autoSaved: Bool
}

/// Live sources and appliers for one recording run.
struct RecordingRunSources {
    var screen: LiveScreenRecorder
    var mic: LiveMicRecorder?
    var camera: (any CameraSource)?
    var bridge: RecordingInputBridge
    var applier: LiveEnvironmentApplier
    var cameraOutputWidth: Int
    var cameraOutputHeight: Int
    var decision: CameraEditDecision
}
