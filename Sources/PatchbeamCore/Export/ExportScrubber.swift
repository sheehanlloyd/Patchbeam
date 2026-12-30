import Foundation

/// Last pass over anything Patchbeam exports: home paths become `~`, other users' paths
/// lose the user name, and the secret scanner redacts what it recognizes. Fallible, like
/// the scanner itself.
public struct ExportScrubber: Sendable {
    private let homes: [String]

    public init(homeDirectory: String = NSHomeDirectory()) {
        var forms: Set<String> = [homeDirectory]
        let url = URL(fileURLWithPath: homeDirectory, isDirectory: true)
        forms.insert(url.resolvingSymlinksInPath().path)
        forms.insert(PathSafety.canonical(url).path)
        for form in forms {
            if form.hasPrefix("/private/") {
                forms.insert(String(form.dropFirst("/private".count)))
            } else {
                forms.insert("/private" + form)
            }
        }
        // Longest first, so `/private/…` is replaced before the path it contains.
        homes = forms.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
            .filter { $0.count > 1 }
            .sorted { $0.count > $1.count }
    }

    public func scrub(_ text: String) -> String {
        var result = text
        for home in homes {
            // Don't treat `/Users/al` as a prefix of `/Users/alice`.
            let pattern = NSRegularExpression.escapedPattern(for: home) + #"(?![A-Za-z0-9_\-]|\.[A-Za-z0-9])"#
            result = result.replacingOccurrences(of: pattern, with: "~", options: .regularExpression)
        }
        result = result.replacingOccurrences(of: #"/Users/[^/\s"'`:,;()<>\[\]\\]+"#, with: "/Users/…", options: .regularExpression)
        return SecretScanner().redact(result)
    }
}
