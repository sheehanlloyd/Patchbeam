import Foundation

/// A support report about the installation, not about anyone's code. The input type holds
/// only numbers, flags and fixed choices, so logs, names and paths have nowhere to go.
public struct DiagnosticsSnapshot: Sendable, Equatable {
    /// Digits and dots pulled from a version string; any surrounding text is dropped.
    public struct Version: Sendable, Equatable, CustomStringConvertible {
        public let description: String

        public init?(_ raw: String) {
            guard let range = raw.range(of: #"[0-9]{1,6}(\.[0-9]{1,6}){0,3}"#, options: .regularExpression) else { return nil }
            description = String(raw[range])
        }
    }

    public enum Architecture: String, Sendable {
        case arm64, x86_64, other

        /// The architecture this build is running as.
        public static var current: Architecture {
            #if arch(arm64)
            .arm64
            #elseif arch(x86_64)
            .x86_64
            #else
            .other
            #endif
        }
    }

    public struct Provider: Sendable, Equatable {
        public enum ID: String, Sendable {
            case claudeCode = "claude-code", demo, other

            public init(adapterID: String) {
                switch adapterID {
                case ClaudeCodeAdapter.id: self = .claudeCode
                case DemoAgentAdapter.id: self = .demo
                default: self = .other
                }
            }
        }

        public enum State: String, Sendable {
            case ready, notInstalled, notAuthenticated, broken, unknown

            public init(_ state: ProviderAvailability.State?) {
                switch state {
                case .ready: self = .ready
                case .notInstalled: self = .notInstalled
                case .notAuthenticated: self = .notAuthenticated
                case .broken: self = .broken  // the reason text is deliberately dropped
                case nil: self = .unknown
                }
            }
        }

        public var id: ID
        public var state: State
        public var version: Version?

        public init(id: ID, state: State, version: Version?) {
            self.id = id
            self.state = state
            self.version = version
        }
    }

    public var appVersion: Version?
    public var appBuild: Version?
    public var macOSVersion: Version?
    public var architecture: Architecture
    public var gitVersion: Version?
    public var providers: [Provider]
    public var displayCount: Int
    public var hasNotch: Bool
    public var capsuleCounts: [CapsuleStatus: Int]
    public var schemaVersion: Int

    public init(appVersion: Version?, appBuild: Version?, macOSVersion: Version?, architecture: Architecture = .current,
                gitVersion: Version?, providers: [Provider], displayCount: Int, hasNotch: Bool,
                capsuleCounts: [CapsuleStatus: Int], schemaVersion: Int = CapsuleStore.schemaVersion) {
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.macOSVersion = macOSVersion
        self.architecture = architecture
        self.gitVersion = gitVersion
        self.providers = providers
        self.displayCount = displayCount
        self.hasNotch = hasNotch
        self.capsuleCounts = capsuleCounts
        self.schemaVersion = schemaVersion
    }
}

public enum DiagnosticsExport {
    public static func text(_ s: DiagnosticsSnapshot, scrubber: ExportScrubber = ExportScrubber()) -> String {
        func v(_ version: DiagnosticsSnapshot.Version?) -> String { version?.description ?? "unknown" }
        var lines = [
            "Patchbeam diagnostics",
            "",
            "App version: \(v(s.appVersion)) (build \(v(s.appBuild)))",
            "macOS: \(v(s.macOSVersion))",
            "Architecture: \(s.architecture.rawValue)",
            "Git: \(v(s.gitVersion))",
            "Database schema: \(s.schemaVersion)",
            "Displays: \(s.displayCount), notch: \(s.hasNotch ? "yes" : "no")",
            "",
            "Providers:",
        ]
        lines += s.providers.map { "  \($0.id.rawValue): \($0.state.rawValue), version \(v($0.version))" }
        lines += ["", "Capsules by status:"]
        let counts = CapsuleStatus.allCases.compactMap { status in s.capsuleCounts[status].map { "  \(status.rawValue): \($0)" } }
        lines += counts.isEmpty ? ["  none"] : counts
        return scrubber.scrub(lines.joined(separator: "\n") + "\n")
    }
}
