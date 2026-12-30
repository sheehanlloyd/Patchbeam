import AppKit
import PatchbeamCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static private(set) weak var shared: AppDelegate?

    let model = AppModel()
    private var panel: NotchPanelController?
    private var statusItem: NSStatusItem?
    private let hotKey = GlobalHotKey()
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var comparisonWindow: NSWindow?
    private var hideItem: NSMenuItem?
    private var approvalItem: NSMenuItem?
    private var helperServer: IPCServer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        NSApp.setActivationPolicy(.accessory)
        panel = NotchPanelController(model: model)
        if ProcessInfo.processInfo.environment["PATCHBEAM_TIMING"] == "1" {
            // Measured after the panel is ordered front on screen; dyld/runtime setup before main is not included.
            FileHandle.standardError.write(Data(String(format: "timing: panel-visible %.0f ms after main\n", Date().timeIntervalSince(processStart) * 1000).utf8))
        }
        installStatusItem()
        resumeShortcut()
        Task {
            await model.bootstrap()
            helperServer = model.startTerminalHelper { [weak self] in self?.panel?.hidden ?? false }
            if !UserDefaults.standard.bool(forKey: "hasCompletedOnboarding") || ProcessInfo.processInfo.arguments.contains("--onboarding") {
                showOnboarding()
            }
            // Developer/demo affordance: `--open intake|expanded|demo` (documented in README).
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--autodemo") || args.contains("--autodemo-live") {
                UserDefaults.standard.set(true, forKey: "hasCompletedOnboarding")
                onboardingWindow?.close()
                await AutoDemo.run(model: model, recorder: panel?.recorder, live: args.contains("--autodemo-live"), geometry: { [weak self] in self?.panel?.geometryReport() ?? "" }) { line in
                    FileHandle.standardError.write(Data((line + "\n").utf8))
                }
                if args.contains("--quit-after") { NSApp.terminate(nil) }
                return
            }
            if let i = args.firstIndex(of: "--open"), i + 1 < args.count {
                switch args[i + 1] {
                case "intake": model.beginIntake()
                case "expanded": model.open(.expanded)
                case "demo": await model.prepareDemo()
                default: break
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKey.unregister()
        helperServer?.stop()
    }

    // MARK: Global shortcut

    /// Released while Settings records a new one, so pressing the current keys doesn't open the panel.
    func pauseShortcut() { hotKey.unregister() }

    func resumeShortcut() {
        hotKey.register(model.shortcut) { [weak self] in self?.model.toggleFromHotKey() }
        model.hotKeyStatus = hotKey.lastError
    }

    /// Switches to `combo`. If it's taken, the previous shortcut stays in place and the reason is shown.
    func changeShortcut(to combo: ShortcutCombo) {
        if let problem = combo.problem {
            resumeShortcut()
            model.hotKeyStatus = problem
            return
        }
        if hotKey.register(combo, action: { [weak self] in self?.model.toggleFromHotKey() }) {
            model.shortcut = combo
            model.hotKeyStatus = nil
            combo.save(to: .standard)
        } else {
            let reason = hotKey.lastError
            resumeShortcut()
            model.hotKeyStatus = reason
        }
    }

    // MARK: Status item

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = PatchbeamGlyph.menuBarImage()
        item.button?.setAccessibilityLabel("Patchbeam")
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "New Repair…", action: #selector(newRepair), keyEquivalent: "")
        menu.addItem(withTitle: "Open Cockpit", action: #selector(openCockpit), keyEquivalent: "")
        // Only shown while a repair waits, so it can be found even with the panel hidden.
        let approval = NSMenuItem(title: "Review Approval Request…", action: #selector(reviewApproval), keyEquivalent: "")
        menu.addItem(approval)
        approvalItem = approval
        menu.addItem(withTitle: "Try the Demo Repair (no model)", action: #selector(runDemo), keyEquivalent: "")
        menu.addItem(.separator())
        let hide = NSMenuItem(title: "Hide Notch Panel (privacy)", action: #selector(toggleHidden), keyEquivalent: "")
        menu.addItem(hide)
        hideItem = hide
        menu.addItem(withTitle: "Reset Panel Layout", action: #selector(resetLayout), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettingsAction), keyEquivalent: ",")
        menu.addItem(withTitle: "Welcome Guide…", action: #selector(showOnboardingAction), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Patchbeam", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for i in menu.items where i.action != #selector(NSApplication.terminate(_:)) { i.target = self }
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        hideItem?.state = (panel?.hidden ?? false) ? .on : .off
        approvalItem?.isHidden = model.attentionCapsule == nil
        approvalItem?.title = model.attentionCapsule?.status == .awaitingApproval ? "Review Approval Request…" : "Review Finished Repair…"
        menu.items.first?.title = model.hotKeyStatus == nil ? "New Repair… (\(model.shortcut.display))" : "New Repair…"
    }

    @objc private func newRepair() { panel?.hidden = false; model.beginIntake() }
    @objc private func openCockpit() { panel?.hidden = false; model.open(.expanded) }
    @objc private func reviewApproval() {
        guard let id = model.attentionCapsule?.id else { return }
        panel?.hidden = false
        model.select(id)
        model.open(.expanded)
    }
    @objc private func runDemo() { panel?.hidden = false; Task { await model.prepareDemo() } }
    @objc private func toggleHidden() { panel?.hidden.toggle() }
    @objc private func resetLayout() { panel?.resetLayout() }
    @objc private func showSettingsAction() { showSettings() }
    @objc private func showOnboardingAction() { showOnboarding() }

    // MARK: Windows

    func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model, resetLayout: { [weak self] in self?.panel?.resetLayout() })))
            w.title = "Patchbeam Settings"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Only ever opened by the user's click or shortcut.
    func showComparison(_ comparisonID: UUID) {
        let window: NSWindow
        if let existing = comparisonWindow {
            window = existing
        } else {
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 620),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "Compare Two Attempts"
            window.isReleasedWhenClosed = false
            window.center()
            comparisonWindow = window
        }
        let size = window.contentRect(forFrameRect: window.frame).size
        window.contentViewController = NSHostingController(rootView: ComparisonWindowView(model: model, comparisonID: comparisonID) { [weak window] in window?.close() })
        window.setContentSize(size)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func showOnboarding() {
        if onboardingWindow == nil {
            let view = OnboardingView(model: model) { [weak self] in
                UserDefaults.standard.set(true, forKey: "hasCompletedOnboarding")
                self?.onboardingWindow?.close()
            }
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Welcome to Patchbeam"
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.center()
            onboardingWindow = w
        }
        NSApp.activate()
        onboardingWindow?.makeKeyAndOrderFront(nil)
    }
}
