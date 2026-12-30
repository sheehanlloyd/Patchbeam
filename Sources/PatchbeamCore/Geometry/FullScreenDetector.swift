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
    /// Finder's desktop, and just above it the window server's strip behind the menu bar.
    static let desktopLayers = Int(CGWindowLevelForKey(.desktopIconWindow))...Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
    static let edgeSlack: CGFloat = 2
    /// Sample points per side when checking how much of the display is filled.
    static let samples = 24

    /// True when `display` shows no desktop and normal windows of other apps fill it below the
    /// camera housing (`safeAreaTop`).
    ///
    /// The missing desktop is what tells full screen apart from a zoomed window of the same size.
    /// The menu bar can't: macOS keeps its window on the list in full screen. An app may also use
    /// several windows (a toolbar above its content, or two apps in Split View), so they count together.
    public static func isCovered(display: CGRect, safeAreaTop: CGFloat, windows: [WindowSnapshot], ownPID: Int32) -> Bool {
        let others = windows.filter { $0.ownerPID != ownPID && $0.alpha > 0 }
        let showsDesktop = others.contains {
            desktopLayers.contains($0.layer) && abs($0.bounds.minY - display.minY) <= edgeSlack
                && $0.bounds.intersection(display).width >= display.width * 0.9
        }
        if showsDesktop { return false }

        let filling = others.filter { $0.layer == normalLayer }.map(\.bounds)
        let area = CGRect(x: display.minX, y: display.minY + safeAreaTop, width: display.width, height: display.height - safeAreaTop)
        var covered = 0
        for row in 0..<samples {
            for column in 0..<samples {
                let point = CGPoint(x: area.minX + (CGFloat(column) + 0.5) * area.width / CGFloat(samples),
                                    y: area.minY + (CGFloat(row) + 0.5) * area.height / CGFloat(samples))
                if filling.contains(where: { $0.contains(point) }) { covered += 1 }
            }
        }
        // Leaves room for the divider between two apps in Split View.
        return covered * 100 >= samples * samples * 95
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
