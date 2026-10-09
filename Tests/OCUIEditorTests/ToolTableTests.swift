import AppKit
import OCAnnotation
import OCBackground
import OCSettings
import Testing

@testable import OCUIEditor

/// The icon/title/shortcut tables are dictionaries, not switches: these
/// tests pin total coverage of every tool so a missing row fails fast.
@Suite struct ToolTableTests {
    @Test @MainActor func everyToolHasAnIcon() {
        for tool in EditorToolID.allCases {
            #expect(ToolIcons.names[tool] != nil, "missing icon for \(tool)")
            #expect(!ToolIcons.name(for: tool).isEmpty)
            #expect(
                NSImage(systemSymbolName: ToolIcons.name(for: tool), accessibilityDescription: nil) != nil,
                "ANN-03 unavailable system symbol for \(tool)")
        }
    }

    @Test func everyToolHasATitle() {
        for tool in EditorToolID.allCases {
            let title = ToolTitles.title(for: tool)
            #expect(!title.isEmpty, "missing title for \(tool)")
            #expect(title != tool.rawValue, "title fallback hit for \(tool)")
        }
    }

    @Test func shortcutTablesRoundTripEveryTool() {
        for tool in EditorToolID.allCases {
            let key = EditorShortcuts.key(for: tool)
            #expect(key != "?", "key fallback hit for \(tool)")
            #expect(EditorShortcuts.tool(for: key) == tool)
            #expect(EditorShortcuts.tool(for: key.lowercased()) == tool)
        }
    }
}

/// Style/alignment/design titles are switches and catalog lookups, not
/// raw IDs: these tests pin total coverage so a missing row fails fast.
@Suite struct StyleTableTests {
    @Test func everyStyleHasANonRawTitle() {
        for style in ArrowStyleID.allCases {
            let title = ArrowStyleTitles.title(for: style)
            #expect(!title.isEmpty, "missing title for \(style)")
            #expect(title != style.rawValue, "raw ID leaked for \(style)")
        }
        for style in TextStyleID.allCases {
            let title = TextStyleTitles.title(for: style)
            #expect(!title.isEmpty, "missing title for \(style)")
            #expect(title != style.rawValue, "raw ID leaked for \(style)")
        }
        for style in CounterStyleID.allCases {
            let title = CounterStyleTitles.title(for: style)
            #expect(!title.isEmpty, "missing title for \(style)")
            #expect(title != style.rawValue, "raw ID leaked for \(style)")
        }
    }

    @Test func everyAlignmentHasANonRawTitle() {
        for alignment in BackgroundAlignment.allCases {
            let title = AlignmentTitles.title(for: alignment)
            #expect(!title.isEmpty, "missing title for \(alignment)")
            #expect(title != alignment.rawValue, "raw value leaked for \(alignment)")
        }
    }

    @Test func everyLibraryDesignHasANonEmptyTitle() {
        #expect(!BackgroundLibrary.allDesigns.isEmpty)
        for design in BackgroundLibrary.allDesigns {
            #expect(!DesignTitles.title(for: design).isEmpty, "missing title for \(design.id)")
        }
        #expect(DesignTitles.title(id: "no-such-design", fallback: "Custom") == "Custom")
    }
}
