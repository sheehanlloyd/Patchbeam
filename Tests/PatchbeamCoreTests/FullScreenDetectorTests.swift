import CoreGraphics
import Testing
@testable import PatchbeamCore

@Suite struct FullScreenDetectorTests {
    let notched = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let external = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
    let me: Int32 = 100

    private func window(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, layer: Int = 0, pid: Int32 = 200, alpha: Double = 1) -> WindowSnapshot {
        WindowSnapshot(bounds: CGRect(x: x, y: y, width: w, height: h), layer: layer, ownerPID: pid, alpha: alpha)
    }

    private func menuBar(_ display: CGRect, height: CGFloat) -> WindowSnapshot {
        window(display.minX, display.minY, display.width, height, layer: 24, pid: 1)
    }

    private func covered(_ windows: [WindowSnapshot], on display: CGRect, safeTop: CGFloat = 0) -> Bool {
        FullScreenDetector.isCovered(display: display, safeAreaTop: safeTop, windows: windows, ownPID: me)
    }

    @Test func emptyListIsNotCovered() {
        #expect(!covered([], on: notched, safeTop: 32))
    }

    @Test func notchedFullScreenStartsBelowTheCamera() {
        #expect(covered([window(0, 32, 1512, 950)], on: notched, safeTop: 32))
        #expect(covered([window(0, 0, 1512, 982)], on: notched, safeTop: 32))
    }

    @Test func nonNotchedFullScreenNeedsTheWholeDisplay() {
        #expect(covered([window(1512, 0, 1920, 1080)], on: external))
        #expect(!covered([window(1512, 25, 1920, 1055)], on: external))
    }

    @Test func zoomedWindowIsNotFullScreen() {
        // Dock showing: stops above the Dock.
        #expect(!covered([menuBar(notched, height: 33), window(0, 33, 1512, 866)], on: notched, safeTop: 32))
        // Dock hidden: almost full-screen size, but the menu bar is still there.
        #expect(!covered([menuBar(notched, height: 33), window(0, 33, 1512, 949)], on: notched, safeTop: 32))
    }

    @Test func onlyTheAskedDisplayCounts() {
        let windows = [menuBar(notched, height: 33), window(200, 100, 800, 600), window(1512, 0, 1920, 1080)]
        #expect(covered(windows, on: external))
        #expect(!covered(windows, on: notched, safeTop: 32))
    }

    @Test func ourOwnPanelAndInvisibleWindowsDoNotCount() {
        #expect(!covered([window(0, 0, 1512, 982, pid: me)], on: notched, safeTop: 32))
        #expect(!covered([window(0, 0, 1512, 982, alpha: 0)], on: notched, safeTop: 32))
    }

    @Test func dockMenuBarAndWallpaperLayersDoNotCount() {
        let system = [20, 24, 25, -2147483603, -2147483624].map { window(0, 0, 1512, 982, layer: $0, pid: 1) }
        #expect(!covered(system, on: notched, safeTop: 32))
    }

    @Test func splitViewWithTwoAppsCovers() {
        let left = window(0, 32, 752, 950), right = window(760, 32, 752, 950, pid: 300)
        #expect(covered([right, left], on: notched, safeTop: 32))
        #expect(!covered([left], on: notched, safeTop: 32))
        #expect(!covered([right], on: notched, safeTop: 32))
    }
}

@Suite struct PanelVisibilityTests {
    @Test func manualHideSurvivesLeavingFullScreen() {
        var v = PanelVisibility()
        v.setManuallyHidden(true)
        v.setAutomaticallyHidden(true)
        v.setAutomaticallyHidden(false)
        #expect(v.isHidden)
    }

    @Test func turningManualHideOffKeepsAutomaticHide() {
        var v = PanelVisibility()
        v.setAutomaticallyHidden(true)
        v.setManuallyHidden(true)
        v.setManuallyHidden(false)
        #expect(v.isHidden)
    }

    @Test func openingWhileHiddenLastsUntilCollapsed() {
        var v = PanelVisibility()
        v.setAutomaticallyHidden(true)
        v.summon()
        #expect(!v.isHidden)
        v.setAutomaticallyHidden(true)  // another check while still full screen
        #expect(!v.isHidden)
        v.collapse()
        #expect(v.isHidden)
    }

    @Test func enteringFullScreenHidesAnOpenPanel() {
        var v = PanelVisibility()
        v.summon()
        v.setAutomaticallyHidden(true)
        #expect(v.isHidden)
    }
}
