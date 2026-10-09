import Foundation

/// Public access to this module's resource bundle (String Catalogs).
public enum OCUIOverlayBundle {
    public static var bundle: Bundle {
        Bundle.module
    }
}

/// Localized overlay strings. Views resolve through this table; tests
/// pin the key list against the shipped catalog.
public enum OCOverlayStrings {
    public static func text(_ key: String) -> String {
        OCUIOverlayBundle.bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    public static var frozenBadge: String { text("overlay.frozenBadge") }
    public static var toolbarArea: String { text("overlay.toolbar.area") }
    public static var toolbarWindow: String { text("overlay.toolbar.window") }
    public static var toolbarDisplay: String { text("overlay.toolbar.display") }
    public static var toolbarScroll: String { text("overlay.toolbar.scroll") }
    public static var toolbarRecord: String { text("overlay.toolbar.record") }
    public static var toolbarText: String { text("overlay.toolbar.text") }
    public static var toolbarRefine: String { text("overlay.toolbar.refine") }
    public static var toolbarClose: String { text("overlay.toolbar.close") }
    public static var loupeCoordinates: String { text("overlay.loupe.coordinates") }
    public static var confirmCopyHint: String { text("overlay.confirm.copyHint") }
    public static var sizeLabel: String { text("overlay.size.label") }
    public static var sizeUnconstrained: String { text("overlay.size.unconstrained") }
    public static var sizeCustomRatio: String { text("overlay.size.customRatio") }
    public static var sizeExactSize: String { text("overlay.size.exactSize") }
    public static var sizeExactTitle: String { text("overlay.size.exactTitle") }
    public static var sizeWidth: String { text("overlay.size.width") }
    public static var sizeHeight: String { text("overlay.size.height") }
    public static var sizeApply: String { text("overlay.size.apply") }
    public static var sizeRatioTitle: String { text("overlay.size.ratioTitle") }
    public static var sizeBySeparator: String { text("overlay.size.bySeparator") }
    public static var sizeRatioSeparator: String { text("overlay.size.ratioSeparator") }
    public static var shortcutEscape: String { text("overlay.shortcut.escape") }
    public static var magnifier: String { text("overlay.magnifier") }
    public static var handleTopLeft: String { text("overlay.handle.topLeft") }
    public static var handleTop: String { text("overlay.handle.top") }
    public static var handleTopRight: String { text("overlay.handle.topRight") }
    public static var handleRight: String { text("overlay.handle.right") }
    public static var handleBottomRight: String { text("overlay.handle.bottomRight") }
    public static var handleBottom: String { text("overlay.handle.bottom") }
    public static var handleBottomLeft: String { text("overlay.handle.bottomLeft") }
    public static var handleLeft: String { text("overlay.handle.left") }
    public static var copy: String { text("qao.copy") }
    public static var copyFile: String { text("qao.copyFile") }
    public static var save: String { text("qao.save") }
    public static var saveAs: String { text("qao.saveAs") }
    public static var saveAll: String { text("qao.saveAll") }
    public static var close: String { text("qao.close") }
    public static var closeAll: String { text("qao.closeAll") }
    public static var trash: String { text("qao.trash") }
    public static var reveal: String { text("qao.reveal") }
    public static var rename: String { text("qao.rename") }
    public static var scale1x: String { text("qao.scale1x") }
    public static var preview: String { text("qao.preview") }
    public static var showAll: String { text("qao.showAll") }
    public static var dimensions: String { text("qao.dimensions") }
    public static var sizeBytes: String { text("qao.size.bytes") }
    public static var sizeKB: String { text("qao.size.kb") }
    public static var sizeMB: String { text("qao.size.mb") }
    public static var newest: String { text("qao.newest") }
    public static var announcedCapture: String { text("qao.announced") }
    public static var more: String { text("qao.more") }
    public static var copied: String { text("qao.copied") }
    public static var saved: String { text("qao.saved") }
    public static var tipWithShortcut: String { text("qao.tip.withShortcut") }
    public static var shortcutSpace: String { text("qao.shortcut.space") }
    public static var annotate: String { text("qao.annotate") }
    public static var pin: String { text("qao.pin") }
    public static var share: String { text("qao.share") }
    public static var print: String { text("qao.print") }
    public static var play: String { text("qao.play") }
    public static var trim: String { text("qao.trim") }
    public static var openInStudio: String { text("qao.openInStudio") }
    public static var pinClose: String { text("pin.close") }
    public static var pinLock: String { text("pin.lock") }
    public static var pinUnlock: String { text("pin.unlock") }
    public static var pinCopy: String { text("pin.copy") }
    public static var pinSaveAs: String { text("pin.saveAs") }
    public static var pinAnnotate: String { text("pin.annotate") }
    public static var pinOCR: String { text("pin.ocr") }
    public static var pinLockedBadge: String { text("pin.lockedBadge") }
    public static var rotateLeft: String { text("qao.rotateLeft") }
    public static var rotateRight: String { text("qao.rotateRight") }
    public static var flipHorizontal: String { text("qao.flipHorizontal") }
    public static var flipVertical: String { text("qao.flipVertical") }
    public static var namingTitle: String { text("naming.title") }
    public static var namingField: String { text("naming.field") }
    public static var namingSave: String { text("naming.save") }
    public static var namingRename: String { text("naming.rename") }
    public static var namingCancel: String { text("naming.cancel") }
    public static var namingDiscard: String { text("naming.discard") }
    public static var namingCounterNote: String { text("naming.counterNote") }
    public static var scrollSetupTitle: String { text("scroll.setup.title") }
    public static var scrollDirection: String { text("scroll.setup.direction") }
    public static var scrollVertical: String { text("scroll.setup.vertical") }
    public static var scrollHorizontal: String { text("scroll.setup.horizontal") }
    public static var scrollMode: String { text("scroll.setup.mode") }
    public static var scrollManual: String { text("scroll.setup.manual") }
    public static var scrollAutomatic: String { text("scroll.setup.automatic") }
    public static var scrollSpeed: String { text("scroll.setup.speed") }
    public static var scrollSetupHint: String { text("scroll.setup.hint") }
    public static var scrollStart: String { text("scroll.setup.start") }
    public static var scrollCancel: String { text("scroll.setup.cancel") }
    public static var scrollProgressTitle: String { text("scroll.progress.title") }
    public static var scrollProgressDetail: String { text("scroll.progress.detail") }
    public static var scrollStop: String { text("scroll.progress.stop") }
    public static var scrollFinish: String { text("scroll.progress.finish") }
    public static var scrollCaptureFrame: String { text("scroll.progress.capture") }
    public static var scrollNoProgress: String { text("scroll.progress.noProgress") }
    public static var scrollLengthWarning: String { text("scroll.progress.lengthWarning") }
    public static var scrollPartialNotice: String { text("scroll.progress.partialNotice") }
    public static var scrollManualFallback: String { text("scroll.progress.manualFallback") }
    public static var countdownLabel: String { text("countdown.label") }
    public static var countdownCancel: String { text("countdown.cancel") }
    public static var textResultTitle: String { text("text.result.title") }
    public static var textResultRecognizing: String { text("text.result.recognizing") }
    public static var textResultEmpty: String { text("text.result.empty") }
    public static var textResultCopy: String { text("text.result.copy") }
    public static var textResultCodes: String { text("text.result.codes") }
    public static var textResultLinks: String { text("text.result.links") }
    public static var textResultClose: String { text("text.result.close") }

    /// Every key the UI resolves. Tests assert each exists in the catalog.
    public static var allKeys: [String] {
        [
            "overlay.frozenBadge", "overlay.toolbar.area", "overlay.toolbar.window",
            "overlay.toolbar.display", "overlay.toolbar.scroll", "overlay.toolbar.record",
            "overlay.toolbar.text", "overlay.toolbar.refine", "overlay.toolbar.close",
            "overlay.loupe.coordinates", "overlay.confirm.copyHint",
            "overlay.size.label", "overlay.size.unconstrained", "overlay.size.customRatio",
            "overlay.size.exactSize", "overlay.size.exactTitle", "overlay.size.width",
            "overlay.size.height", "overlay.size.apply", "overlay.size.ratioTitle",
            "overlay.size.bySeparator", "overlay.size.ratioSeparator", "overlay.shortcut.escape",
            "overlay.magnifier", "overlay.handle.topLeft", "overlay.handle.top",
            "overlay.handle.topRight", "overlay.handle.right", "overlay.handle.bottomRight",
            "overlay.handle.bottom", "overlay.handle.bottomLeft", "overlay.handle.left",
            "qao.copy", "qao.copyFile", "qao.save", "qao.saveAs", "qao.saveAll",
            "qao.close", "qao.closeAll", "qao.trash", "qao.reveal", "qao.rename",
            "qao.scale1x", "qao.preview", "qao.showAll", "qao.dimensions",
            "qao.size.bytes", "qao.size.kb", "qao.size.mb", "qao.newest",
            "qao.announced",
            "qao.more", "qao.copied", "qao.saved",
            "qao.tip.withShortcut", "qao.shortcut.space",
            "qao.annotate", "qao.rotateLeft", "qao.rotateRight",
            "qao.flipHorizontal", "qao.flipVertical",
            "qao.pin", "qao.share", "qao.print", "qao.play",
            "qao.trim", "qao.openInStudio",
            "pin.close", "pin.lock", "pin.unlock", "pin.copy", "pin.saveAs",
            "pin.annotate", "pin.ocr", "pin.lockedBadge",
            "naming.title", "naming.field", "naming.save", "naming.rename",
            "naming.cancel", "naming.discard", "naming.counterNote",
            "scroll.setup.title", "scroll.setup.direction", "scroll.setup.vertical",
            "scroll.setup.horizontal", "scroll.setup.mode", "scroll.setup.manual",
            "scroll.setup.automatic", "scroll.setup.speed", "scroll.setup.hint",
            "scroll.setup.start", "scroll.setup.cancel",
            "scroll.progress.title", "scroll.progress.detail",
            "scroll.progress.stop", "scroll.progress.finish",
            "scroll.progress.capture", "scroll.progress.noProgress",
            "scroll.progress.lengthWarning", "scroll.progress.partialNotice", "scroll.progress.manualFallback",
            "countdown.label", "countdown.cancel",
            "text.result.title", "text.result.recognizing", "text.result.empty", "text.result.copy",
            "text.result.codes", "text.result.links", "text.result.close",
        ]
    }
}
