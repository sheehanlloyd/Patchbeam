import AppKit
import PatchbeamCore
import SwiftUI

/// Borderless, non-activating panel. It only becomes key when the user explicitly opens the
/// cockpit or intake (click/hotkey), never because of a passive status change (PB-001).
final class NotchPanel: NSPanel {
    var allowsKey = false

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        // Documented, compatible flags: visible on every Space and beside full-screen apps,
        // not part of window cycling. (canJoinAllSpaces and moveToActiveSpace are exclusive.)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        setAccessibilityLabel("Patchbeam")
        setAccessibilityRole(.popover)
    }

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class NotchPanelController {
    let model: AppModel
    let panel = NotchPanel()
    let engine = NotchGeometryEngine()
    private(set) var geometry: NotchGeometry?
    private(set) var screen: ScreenDescriptor?
    private var shrinkWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    let layout = PanelLayoutState()
    private(set) var recorder: EvidenceRecorder?

    static let contentHeights: [PanelPresentation: CGFloat] = [.dormant: 0, .glance: 0, .expanded: 470, .intake: 500]

    init(model: AppModel) {
        self.model = model
        let root = NotchRootView(model: model, layout: layout)
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        panel.contentView = hosting
        recorder = EvidenceRecorder(view: hosting)
        recorder?.stateProvider = { [weak self] in
            guard let self else { return "" }
            let c = self.model.selected
            let last = c.flatMap { self.model.events[$0.id]?.last?.summary } ?? ""
            let clean = { (s: String) in s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") }
            return [self.model.presentation.rawValue, c?.status.rawValue ?? "", clean(c?.status.label ?? ""), clean(last),
                    self.model.tab.rawValue, self.model.pendingConfirmation == nil ? "" : "confirm"].joined(separator: "\t")
        }
        model.onPresentationChange = { [weak self] p in self?.present(p) }
        model.onRequestKeyFocus = { [weak self] in self?.focus() }
        observe()
        relayout(animated: false)
        syncFullScreenSetting()
    }

    // MARK: Visibility

    private var visibility = PanelVisibility()
    private var activationObserver: NSObjectProtocol?
    private var fullScreenChecks: [DispatchWorkItem] = []
    /// Evidence runs record the panel, so full-screen apps never hide it then.
    private let isEvidenceRun = ProcessInfo.processInfo.arguments.contains { $0 == "--autodemo" || $0 == "--autodemo-live" }

    /// The user's own Hide item. Hiding only orders the window out; repairs keep running.
    var hidden: Bool {
        get { visibility.manuallyHidden }
        set { updateVisibility { $0.setManuallyHidden(newValue) } }
    }

    private func updateVisibility(_ change: (inout PanelVisibility) -> Void) {
        let was = visibility.isHidden
        change(&visibility)
        guard visibility.isHidden != was else { return }
        if visibility.isHidden {
            panel.orderOut(nil)
            // Collapse too, so the next shortcut press opens the panel instead of closing it unseen.
            model.collapse()
        } else {
            panel.orderFrontRegardless()
        }
    }

    /// Follows the setting. While it is off, nothing is observed or queried.
    private func syncFullScreenSetting() {
        let on = !isEvidenceRun && UserDefaults.standard.bool(forKey: "hideInFullScreen")
        let wnc = NSWorkspace.shared.notificationCenter
        if on, activationObserver == nil {
            activationObserver = wnc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleFullScreenCheck() }
            }
            scheduleFullScreenCheck()
        } else if !on, let observer = activationObserver {
            wnc.removeObserver(observer)
            activationObserver = nil
            fullScreenChecks.forEach { $0.cancel() }
            updateVisibility { $0.setAutomaticallyHidden(false) }
        }
    }

    /// Debounced. The second check catches windows still animating when the first one runs.
    private func scheduleFullScreenCheck() {
        guard activationObserver != nil else { return }
        fullScreenChecks.forEach { $0.cancel() }
        fullScreenChecks = [0.25, 1.2].map { delay in
            let work = DispatchWorkItem { [weak self] in self?.checkFullScreen() }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }

    private func checkFullScreen() {
        guard activationObserver != nil, let id = screen?.id, let s = NSScreen.screens.first(where: { String($0.displayID) == id }) else { return }
        let covered = FullScreenDetector.isCovered(
            display: CGDisplayBounds(s.displayID), safeAreaTop: s.safeAreaInsets.top,
            windows: WindowSnapshot.onScreen(), ownPID: ProcessInfo.processInfo.processIdentifier)
        updateVisibility { $0.setAutomaticallyHidden(covered) }
    }

    private func observe() {
        let nc = NotificationCenter.default
        let wnc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.relayout(animated: false) }
        })
        observers.append(wnc.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateContrast() }
        })
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append(wnc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.relayout(animated: false) }
            })
        }
        observers.append(nc.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateContrast()
                self.syncFullScreenSetting()
                let pref = UserDefaults.standard.string(forKey: "preferredScreenID")
                if pref != self.screen?.id, NSScreen.screens.contains(where: { String($0.displayID) == pref }) { self.relayout(animated: false) }
            }
        })
    }

    private func updateContrast() {
        if layout.highContrast != Theme.highContrast { layout.highContrast = Theme.highContrast }
    }

    /// Recompute geometry for the chosen display. If the preferred display was unplugged, the
    /// engine re-homes to the notched/built-in/first screen.
    func relayout(animated: Bool) {
        let screens = NSScreen.screens.map(\.descriptor)
        guard let s = engine.selectScreen(screens, preferredID: UserDefaults.standard.string(forKey: "preferredScreenID")) else { return }
        screen = s
        let g = engine.geometry(for: s)
        geometry = g
        layout.geometry = g
        layout.shapeSize = engine.shapeSize(for: model.presentation, geometry: g, contentHeight: Self.contentHeights[model.presentation] ?? 0)
        layout.presentation = model.presentation
        panel.setFrame(engine.panelFrame(for: model.presentation, geometry: g, contentHeight: Self.contentHeights[model.presentation] ?? 0), display: true)
        if !visibility.isHidden { panel.orderFrontRegardless() }
        scheduleFullScreenCheck()
    }

    func present(_ p: PanelPresentation) {
        guard let g = geometry else { return }
        let target = engine.panelFrame(for: p, geometry: g, contentHeight: Self.contentHeights[p] ?? 0)
        let shape = engine.shapeSize(for: p, geometry: g, contentHeight: Self.contentHeights[p] ?? 0)
        shrinkWork?.cancel()
        let current = panel.frame
        let grows = target.width >= current.width || target.height >= current.height
        if grows {
            // Grow the window first (top-anchored), then let SwiftUI spring the shape outward.
            panel.setFrame(target.union(current).intersection(g.screenFrame), display: true)
        }
        layout.presentation = p
        withAnimation(layout.animation) { layout.shapeSize = shape }
        let finalize = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.panel.setFrame(target, display: true)
        }
        shrinkWork = finalize
        DispatchQueue.main.asyncAfter(deadline: .now() + (layout.reduceMotion ? 0.2 : 0.38), execute: finalize)

        panel.allowsKey = p == .expanded || p == .intake
        if !panel.allowsKey, panel.isKeyWindow { panel.resignKey() }
        if !panel.allowsKey { updateVisibility { $0.collapse() } }
    }

    /// Live placement evidence: OS-reported notch vs. the panel's actual frame.
    func geometryReport() -> String {
        guard let s = screen, let g = geometry else { return "no screen" }
        let f = panel.frame
        return "screen=\(s.localizedName) id=\(s.id) builtIn=\(s.isBuiltIn) frame=\(s.frame) safeTop=\(s.safeAreaTop) "
            + "auxL=\(s.auxiliaryTopLeft.map { "\($0)" } ?? "nil") auxR=\(s.auxiliaryTopRight.map { "\($0)" } ?? "nil") "
            + "mode=\(g.layoutMode.rawValue) notch=\(g.notchRect) presentation=\(model.presentation.rawValue) panel=\(f) "
            + "panelTop==screenTop:\(f.maxY == s.frame.maxY) panelMidX-notchMidX=\(f.midX - g.notchRect.midX) onScreen=\(s.frame.contains(f))"
    }

    func focus() {
        if model.presentation == .expanded || model.presentation == .intake { updateVisibility { $0.summon() } }
        panel.allowsKey = true
        panel.makeKeyAndOrderFront(nil)
    }

    func resetLayout() {
        UserDefaults.standard.removeObject(forKey: "preferredScreenID")
        relayout(animated: false)
    }
}

/// Animated layout values shared with SwiftUI.
@MainActor
@Observable
final class PanelLayoutState {
    var geometry: NotchGeometry?
    var shapeSize: CGSize = .zero
    var presentation: PanelPresentation = .dormant
    var highContrast = Theme.highContrast

    var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || UserDefaults.standard.bool(forKey: "reduceMotionOverride")
    }

    /// Spring ≈ 280 ms; reduced motion becomes a short crossfade-like ease (PRD §7.3).
    var animation: Animation {
        reduceMotion ? .easeInOut(duration: 0.16) : .spring(response: 0.32, dampingFraction: 0.84)
    }
}
