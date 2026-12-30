import CoreGraphics
import Foundation

/// One on-screen window, reduced to what `CGWindowListCopyWindowInfo` reports without any
/// permission. Window titles need Screen Recording, so they are never read.
public struct WindowSnapshot: Sendable, Equatable {
    public var bounds: CGRect
    public var layer: Int
    public var ownerPID: Int32
    public var alpha: Double

    public init(bounds: CGRect, layer: Int, ownerPID: Int32, alpha: Double = 1) {
        self.bounds = bounds
        self.layer = layer
        self.ownerPID = ownerPID
        self.alpha = alpha
    }
}

/// Decides whether another app is full screen on a display.
/// All rects use Core Graphics global coordinates (origin top-left of the primary display, y down).
public enum FullScreenDetector {
    static let normalLayer = Int(CGWindowLevelForKey(.normalWindow))
    static let menuBarLayer = Int(CGWindowLevelForKey(.mainMenuWindow))
    /// Rounding slack at the top and bottom edges.
    static let edgeSlack: CGFloat = 2
    /// Widest divider allowed between two apps in Split View.
    static let splitGap: CGFloat = 16

    /// True when there is no menu bar on `display` and normal windows of other apps fill it,
    /// either all of it or everything below the camera housing (`safeAreaTop`).
    ///
    /// The menu bar test is what tells full screen apart from a zoomed window: with the Dock
    /// hidden, the two are nearly the same size on a notched display.
    public static func isCovered(display: CGRect, safeAreaTop: CGFloat, windows: [WindowSnapshot], ownPID: Int32) -> Bool {
        let others = windows.filter { $0.ownerPID != ownPID && $0.alpha > 0 }
        let hasMenuBar = others.contains {
            $0.layer == menuBarLayer && abs($0.bounds.minY - display.minY) <= edgeSlack
                && $0.bounds.intersection(display).width >= display.width * 0.9
        }
        if hasMenuBar { return false }

        let columns = others
            .filter { $0.layer == normalLayer }
            .map { $0.bounds.intersection(display) }
            .filter { !$0.isNull && $0.minY <= display.minY + safeAreaTop + edgeSlack && $0.maxY >= display.maxY - edgeSlack }
            .sorted { $0.minX < $1.minX }
        var reached = display.minX
        for column in columns {
            if column.minX > reached + (reached == display.minX ? edgeSlack : splitGap) { return false }
            reached = max(reached, column.maxX)
        }
        return reached >= display.maxX - edgeSlack
    }
}

/// Combines the user's manual Hide with hiding for full-screen apps, so neither undoes the other.
public struct PanelVisibility: Sendable, Equatable {
    public private(set) var manuallyHidden = false
    public private(set) var automaticallyHidden = false
    /// Opened on purpose while hidden; shown until it is collapsed again.
    public private(set) var summoned = false

    public init() {}

    public var isHidden: Bool { !summoned && (manuallyHidden || automaticallyHidden) }

    public mutating func setManuallyHidden(_ hidden: Bool) {
        if hidden { summoned = false }
        manuallyHidden = hidden
    }

    public mutating func setAutomaticallyHidden(_ hidden: Bool) {
        if hidden, !automaticallyHidden { summoned = false }
        automaticallyHidden = hidden
    }

    /// The user opened the cockpit or intake (shortcut, menu or click).
    public mutating func summon() { summoned = true }

    public mutating func collapse() { summoned = false }
}
