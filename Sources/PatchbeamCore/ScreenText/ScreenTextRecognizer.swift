import CoreGraphics
import Vision

/// Turns a picture of an error into diagnostic text with on-device Vision. The image is only
/// held for the duration of the call, and nothing is written or logged.
public struct ScreenTextRecognizer: Sendable {
    public static let sourceName = "Screen text"
    /// Comfortably above a 6K display.
    public static let maxPixels = 40_000_000
    public static let maxSide = 12_000

    public init() {}

    /// The pixel size to capture content of `points` size at, scaled down to stay within limits.
    public static func captureSize(points: CGSize, scale: CGFloat) -> (width: Int, height: Int) {
        let width = max(1, points.width * scale), height = max(1, points.height * scale)
        let fit = min(1, CGFloat(maxSide) / max(width, height), (CGFloat(maxPixels) / (width * height)).squareRoot())
        return (max(1, Int(width * fit)), max(1, Int(height * fit)))
    }

    /// Runs off the main actor. The result gets the same stripping, trimming and secret
    /// flagging as a paste.
    public func draft(from image: CGImage) async throws -> DiagnosticDraft {
        guard image.width <= Self.maxSide, image.height <= Self.maxSide, image.width * image.height <= Self.maxPixels else {
            throw PatchbeamError(.diagnosticTooLarge, "That picture is too large to read.", recovery: "Pick a single window instead.")
        }
        try Task.checkCancellation()
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Correction would "fix" identifiers and paths into dictionary words.
        request.usesLanguageCorrection = false
        let observations = try await request.perform(on: image)
        try Task.checkCancellation()
        let text = ScreenTextLayout.text(from: observations.compactMap { observation in
            observation.topCandidates(1).first.map { ScreenTextFragment($0.string, box: observation.boundingBox.cgRect) }
        })
        guard !text.allSatisfy(\.isWhitespace) else {
            throw PatchbeamError(.diagnosticEmpty, "No text was found there.", recovery: "Try the window that shows the error, or paste the text.")
        }
        return try DiagnosticIntake.fromText(text, sourceName: Self.sourceName)
    }
}
