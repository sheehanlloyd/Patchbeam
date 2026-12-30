import AppKit
import PatchbeamCore
import UniformTypeIdentifiers

extension AppModel {
    func exportEvidence(_ capsule: Capsule) {
        let types = [UTType(filenameExtension: "md") ?? .plainText, .json]
        let url = pickExportDestination(name: "patchbeam-evidence-\(capsule.shortID).md", types: types)
        onRequestKeyFocus?()
        guard let url else { return }
        Task {
            do {
                // Read again: the capsule may have moved on while the panel was open.
                guard let o = orchestrator, let current = capsules.first(where: { $0.id == capsule.id }) else {
                    throw PatchbeamError(.notFound, "That repair is no longer available.")
                }
                let records = try await o.verifications(current.id)
                try await Task.detached {
                    var diff = ""
                    if let patch = current.patch {
                        let data = try Data(contentsOf: URL(fileURLWithPath: patch.diffPath))
                        guard DiffService.fingerprint(data) == patch.fingerprint else {
                            throw PatchbeamError(.fingerprintMismatch, "The saved patch file has changed, so nothing was exported.")
                        }
                        diff = String(decoding: data, as: UTF8.self)
                    }
                    let output = url.pathExtension.lowercased() == "json"
                        ? try EvidenceExport.json(capsule: current, records: records, diff: diff)
                        : Data(EvidenceExport.markdown(capsule: current, records: records, diff: diff).utf8)
                    try output.write(to: url, options: .atomic)
                }.value
                show("Evidence exported", url.lastPathComponent, error: false)
            } catch let e as PatchbeamError {
                show(e.message, e.recovery, error: true)
            } catch {
                show("Couldn't export the evidence.", error.localizedDescription, error: true)
            }
        }
    }

    /// Called from Settings, so a failure opens the panel where messages are shown.
    func exportDiagnostics() {
        guard let url = pickExportDestination(name: "patchbeam-diagnostics.txt", types: [.plainText]) else { return }
        Task {
            do {
                let report = DiagnosticsExport.text(await diagnosticsSnapshot())
                try await Task.detached { try Data(report.utf8).write(to: url, options: .atomic) }.value
                show("Diagnostics exported", url.lastPathComponent, error: false)
            } catch {
                show("Couldn't export diagnostics.", error.localizedDescription, error: true)
                open(.expanded)
            }
        }
    }

    private func pickExportDestination(name: String, types: [UTType]) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = types
        panel.showsContentTypes = types.count > 1
        panel.prompt = "Export"
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func diagnosticsSnapshot() async -> DiagnosticsSnapshot {
        typealias Version = DiagnosticsSnapshot.Version
        var gitVersion: Version?
        if let git = await orchestrator?.git, let raw = try? await git.checked(["--version"], in: paths.root) {
            gitVersion = Version(raw)
        }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let info = Bundle.main.infoDictionary
        return DiagnosticsSnapshot(
            appVersion: (info?["CFBundleShortVersionString"] as? String).flatMap { Version($0) },
            appBuild: (info?["CFBundleVersion"] as? String).flatMap { Version($0) },
            macOSVersion: Version("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"),
            gitVersion: gitVersion,
            providers: descriptors.map { d in
                let availability = providers[d.id]
                return .init(id: .init(adapterID: d.id), state: .init(availability?.state), version: availability?.version.flatMap { Version($0) })
            },
            displayCount: NSScreen.screens.count,
            hasNotch: NSScreen.screens.contains { $0.descriptor.hasNotch },
            capsuleCounts: capsules.reduce(into: [:]) { $0[$1.status, default: 0] += 1 })
    }
}
