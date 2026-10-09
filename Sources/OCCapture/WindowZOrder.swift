import Foundation

/// Reorders shareable windows into true front-to-back desktop order.
///
/// `SCShareableContent.windows` carries no z-ordering guarantee, so a
/// first-match hit test can pick a buried window under an overlap. The
/// Compositing window list (`CGWindowListCopyWindowInfo`) is front-to-back
/// by definition; this pure mapping applies that order to the mapped
/// shareable windows. Windows absent from the desktop order keep their
/// relative order at the back.
public enum WindowZOrder {
    public static func frontToBack(windows: [ShareableWindow], desktopOrder: [UInt32]) -> [ShareableWindow] {
        guard !windows.isEmpty else {
            return windows
        }
        var rank: [UInt32: Int] = [:]
        for (index, id) in desktopOrder.enumerated() where rank[id] == nil {
            rank[id] = index
        }
        let unrankedBaseline = desktopOrder.count
        return windows.enumerated().sorted { lhs, rhs in
            let lhsRank = rank[lhs.element.windowID] ?? (unrankedBaseline + lhs.offset)
            let rhsRank = rank[rhs.element.windowID] ?? (unrankedBaseline + rhs.offset)
            return lhsRank < rhsRank
        }.map(\.element)
    }
}
