import CoreGraphics
import OCCapture
import OCCore

extension SelectionModel {
    public func confirmKeyboard(controlHeld: Bool, shiftHeld: Bool = false) {
        controlHeldAtConfirm = controlHeld
        shiftHeldAtConfirm = shiftHeld
        if mode == .display {
            let display =
                displays.first { $0.displayID == hoverDisplayID }
                ?? displays.first(where: { $0.isMain }) ?? displays.first
            if let display {
                confirm(.display(displayID: display.displayID))
            }
            return
        }
        if mode == .window {
            if let hoverAppKit, let window = hoveredWindow(at: hoverAppKit) {
                confirm(.window(window))
            }
            return
        }
        if let selection = selectionAppKit, OCGeometry.isNonEmptyCaptureRect(selection) {
            confirm(.area(rectAppKit: selection))
        }
    }

    /// Front-to-back hovered-window hit test over AppKit-converted frames.
    public func hoveredWindow(at desktop: CGPoint) -> ShareableWindow? {
        WindowDiscovery.window(at: desktopToQuartz(desktop), in: windows)
    }

    /// Hovered window frame in AppKit desktop points, for highlight.
    public func hoveredWindowAppKit(at desktop: CGPoint) -> CGRect? {
        guard let window = hoveredWindow(at: desktop) else {
            return nil
        }
        return OCGeometry.quartzToAppKit(window.frameQuartzPoints, mainHeightPoints: mainHeightPoints)
    }
}
