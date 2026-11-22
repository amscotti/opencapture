import Foundation
import OCSettings

/// Keyboard-first editor map (WF-11): every tool has a single-key
/// shortcut, object sizing uses number keys, and tool keys never fire
/// inside text editing or IME composition.
public enum EditorShortcuts {
    /// Lowercase key → tool. Tests pin coverage of every tool plus the
    /// reverse map, so the table stays total without a 15-way switch.
    private static let toolKeys: [String: EditorToolID] = [
        "v": .select, "a": .arrow, "l": .line, "r": .rectangle,
        "f": .filledRectangle, "o": .ellipse, "p": .pencil,
        "h": .highlighter, "t": .text, "n": .counter,
        "s": .spotlight, "x": .pixelate, "b": .blur,
        "k": .opaqueFill, "c": .crop,
    ]

    /// Tool → display key. Same coverage guarantee as `toolKeys`.
    private static let keyNames: [EditorToolID: String] = [
        .select: "V", .arrow: "A", .line: "L", .rectangle: "R",
        .filledRectangle: "F", .ellipse: "O", .pencil: "P",
        .highlighter: "H", .text: "T", .counter: "N",
        .spotlight: "S", .pixelate: "X", .blur: "B",
        .opaqueFill: "K", .crop: "C",
    ]

    /// Single-key tool selection. Nil when the key selects no tool.
    public static func tool(for characters: String) -> EditorToolID? {
        toolKeys[characters.lowercased()]
    }

    /// The shortcut key for a tool, for tooltips and the reference.
    public static func key(for tool: EditorToolID) -> String {
        keyNames[tool] ?? "?"
    }

    /// Number-key size presets per tool (1–6). Nil for tools and keys
    /// without a size step.
    public static func sizePreset(tool: EditorToolID, key: String) -> Double? {
        guard key.count == 1, let scalar = key.unicodeScalars.first else {
            return nil
        }
        let index = Int(scalar.value) - 49  // "1"
        guard (0..<6).contains(index) else {
            return nil
        }
        switch tool {
        case .arrow, .line, .rectangle, .filledRectangle, .ellipse, .pencil:
            return [2, 4, 6, 8, 12, 16][index]
        case .text, .counter:
            return [14, 18, 24, 32, 44, 64][index]
        case .pixelate, .blur:
            return [4, 8, 12, 16, 24, 32][index]
        case .select, .highlighter, .spotlight, .opaqueFill, .crop:
            return nil
        }
    }

    /// True when single-key tool/size shortcuts may fire: no command or
    /// control held, and neither a text field nor IME composition owns
    /// input.
    public static func mayHandleKey(isEditingText: Bool, isComposing: Bool, hasCommandOrControl: Bool) -> Bool {
        !isEditingText && !isComposing && !hasCommandOrControl
    }
}

/// Esc layering: cancel the innermost layer only — text composition,
/// then the active gesture, then inline text editing, then the active
/// tool (back to Select), and only then the window through its normal
/// dirty-state prompt.
public enum EscapeLayer: Sendable, Equatable {
    case textComposition
    case activeGesture
    case inlineTextEditing
    case activeTool
    case windowClose
}

public struct EscapeState: Sendable, Equatable {
    public var isComposing: Bool
    public var gestureActive: Bool
    public var editingTextID: UUID?
    public var tool: EditorToolID
    public var cropActive: Bool

    public init(
        isComposing: Bool = false, gestureActive: Bool = false, editingTextID: UUID? = nil,
        tool: EditorToolID = .select, cropActive: Bool = false
    ) {
        self.isComposing = isComposing
        self.gestureActive = gestureActive
        self.editingTextID = editingTextID
        self.tool = tool
        self.cropActive = cropActive
    }

    /// The innermost layer Esc should cancel from this state.
    public var innermost: EscapeLayer {
        if isComposing {
            return .textComposition
        }
        if gestureActive {
            return .activeGesture
        }
        if editingTextID != nil {
            return .inlineTextEditing
        }
        if tool != .select || cropActive {
            return .activeTool
        }
        return .windowClose
    }
}
