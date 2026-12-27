import Observation
import ServiceManagement

/// Start at login, through the system's own login-item list. Off until the user turns it on;
/// macOS keeps the state, so it's read back rather than remembered here.
@MainActor
@Observable
final class LoginItem {
    private(set) var isOn = false
    private(set) var note: String?

    func refresh() {
        let status = SMAppService.mainApp.status
        isOn = status == .enabled || status == .requiresApproval
        note = status == .requiresApproval ? "Allow Patchbeam in System Settings → General → Login Items." : nil
    }

    func set(_ on: Bool) {
        var failure: String?
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            failure = "macOS didn't change the login item: \(error.localizedDescription)"
        }
        refresh()
        if note == nil { note = failure }
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}
