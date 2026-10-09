import Foundation

/// After-capture rules, full image and recording sets (WF-05): the
/// settings behind the post-capture pipeline. Image flags execute at
/// image delivery; `recording` executes at recording delivery;
/// `futureActions` preserves any other unknown entries across
/// encode/decode.
public struct AfterCaptureRules: Sendable, Hashable, Equatable, Codable {
    public var autoSave: Bool
    public var autoCopyImage: Bool
    public var autoPin: Bool
    public var openInEditor: Bool
    public var recording: ReservedRecordingRules
    /// Reserved action flags keyed by action name. Unknown keys are
    /// preserved across encode/decode but never executed.
    public var futureActions: [String: Bool]

    public init(
        autoSave: Bool = true,
        autoCopyImage: Bool = false,
        autoPin: Bool = false,
        openInEditor: Bool = false,
        recording: ReservedRecordingRules = ReservedRecordingRules(),
        futureActions: [String: Bool] = [:]
    ) {
        self.autoSave = autoSave
        self.autoCopyImage = autoCopyImage
        self.autoPin = autoPin
        self.openInEditor = openInEditor
        self.recording = recording
        self.futureActions = futureActions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        autoSave = try container.decodeIfPresent(Bool.self, forKey: .autoSave) ?? true
        autoCopyImage = try container.decodeIfPresent(Bool.self, forKey: .autoCopyImage) ?? false
        autoPin = try container.decodeIfPresent(Bool.self, forKey: .autoPin) ?? false
        openInEditor = try container.decodeIfPresent(Bool.self, forKey: .openInEditor) ?? false
        recording =
            try container.decodeIfPresent(ReservedRecordingRules.self, forKey: .recording)
            ?? ReservedRecordingRules()
        futureActions = try container.decodeIfPresent([String: Bool].self, forKey: .futureActions) ?? [:]
    }

    /// Rule validation for the preferences UI. Destructive-without-save
    /// is unrepresentable (no stored flag can enable it), so no
    /// condition is reportable today.
    public func issues() -> [AfterCaptureIssue] {
        []
    }
}

/// Recording rule set (WF-05): auto-save and auto-copy-file for
/// finished recordings. The planner evaluates it at recording
/// delivery; unavailable actions (pin, annotate) cannot be enabled.
public struct ReservedRecordingRules: Sendable, Hashable, Equatable, Codable {
    public var autoSave: Bool
    public var autoCopy: Bool

    public init(autoSave: Bool = false, autoCopy: Bool = false) {
        self.autoSave = autoSave
        self.autoCopy = autoCopy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        autoSave = try container.decodeIfPresent(Bool.self, forKey: .autoSave) ?? false
        autoCopy = try container.decodeIfPresent(Bool.self, forKey: .autoCopy) ?? false
    }
}

/// A reportable rule condition. Stable IDs for tests and UI copy.
public enum AfterCaptureIssue: String, Sendable, Hashable, Equatable {
    /// Reserved for future reportable conditions.
    case none
}

/// The evaluated output plan for one capture: which side effects run.
/// Naming and Discard resolve before this plan executes; save and copy
/// each run at most once per capture.
public struct OutputPlan: Sendable, Equatable {
    public let save: Bool
    public let copyImage: Bool
    public let pin: Bool
    public let openEditor: Bool

    public init(save: Bool, copyImage: Bool, pin: Bool = false, openEditor: Bool = false) {
        self.save = save
        self.copyImage = copyImage
        self.pin = pin
        self.openEditor = openEditor
    }

    public static func plan(rules: AfterCaptureRules) -> OutputPlan {
        OutputPlan(
            save: rules.autoSave, copyImage: rules.autoCopyImage,
            pin: rules.autoPin, openEditor: rules.openInEditor)
    }
}

/// The evaluated output plan for one finished recording: which side
/// effects run. Naming and Discard resolve before this plan executes;
/// save and copy each run at most once per recording. Pin and editor
/// actions are unrepresentable for movies.
public struct RecordingOutputPlan: Sendable, Equatable {
    public let save: Bool
    public let copyFile: Bool

    public init(save: Bool, copyFile: Bool) {
        self.save = save
        self.copyFile = copyFile
    }

    public static func plan(rules: AfterCaptureRules) -> RecordingOutputPlan {
        RecordingOutputPlan(save: rules.recording.autoSave, copyFile: rules.recording.autoCopy)
    }
}
