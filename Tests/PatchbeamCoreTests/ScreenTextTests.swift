import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import PatchbeamCore

/// A fragment on a grid of 10-wide characters; row 0 is the top.
private func fragment(_ text: String, column: Int, row: Int, jitter: CGFloat = 0) -> ScreenTextFragment {
    ScreenTextFragment(text, box: CGRect(x: CGFloat(column) * 10 + jitter, y: 1000 - CGFloat(row) * 20 + jitter,
                                         width: CGFloat(text.count) * 10, height: 16))
}

@Suite struct ScreenTextLayoutTests {
    @Test func rowsRunTopToBottomWhateverTheInputOrder() {
        let text = ScreenTextLayout.text(from: [fragment("third", column: 0, row: 2), fragment("first", column: 0, row: 0),
                                                fragment("second", column: 0, row: 1)])
        #expect(text == "first\nsecond\nthird")
    }

    @Test func indentationFollowsTheLeftEdge() {
        let text = ScreenTextLayout.text(from: [
            fragment("Traceback (most recent call last):", column: 3, row: 0),
            fragment("File \"a.py\", line 2", column: 5, row: 1, jitter: 1.5),
            fragment("return total", column: 7, row: 2, jitter: -1.5),
        ])
        #expect(text == "Traceback (most recent call last):\n  File \"a.py\", line 2\n    return total")
    }

    @Test func sideBySideFragmentsShareALine() {
        let text = ScreenTextLayout.text(from: [fragment("got 3", column: 20, row: 0, jitter: 2), fragment("expected 4", column: 0, row: 0)])
        #expect(text == "expected 4          got 3")
    }

    @Test func nothingGivesNothing() {
        #expect(ScreenTextLayout.text(from: []) == "")
        #expect(ScreenTextLayout.text(from: [ScreenTextFragment("", box: .zero)]) == "")
    }
}

/// Black monospaced text on white, as a terminal window would show it.
private func render(_ lines: [String]) throws -> CGImage {
    let width = 1200, height = 80 + lines.count * 40
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let font = CTFontCreateWithName("Menlo" as CFString, 24, nil)
    let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font]
    for (i, line) in lines.enumerated() {
        context.textPosition = CGPoint(x: 40, y: height - 60 - i * 40)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: attributes)), context)
    }
    return try #require(context.makeImage())
}

private func blank(width: Int, height: Int) throws -> CGImage {
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    return try #require(context.makeImage())
}

private func code(_ image: CGImage) async -> PatchbeamError.Code? {
    do {
        _ = try await ScreenTextRecognizer().draft(from: image)
        return nil
    } catch {
        return (error as? PatchbeamError)?.code
    }
}

@Suite(.serialized) struct ScreenTextRecognizerTests {
    @Test func readsAPythonTracebackWithIndentation() async throws {
        let image = try render([
            "Traceback (most recent call last):",
            "  File \"calculator.py\", line 12, in total",
            "    return subtotal + missing",
            "NameError: name 'missing' is not defined",
        ])
        let draft = try await ScreenTextRecognizer().draft(from: image)
        let lines = draft.text.split(separator: "\n").map(String.init)
        #expect(draft.sourceName == ScreenTextRecognizer.sourceName)
        #expect(draft.text.contains("Traceback"))
        #expect(draft.text.contains("NameError"))
        let file = try #require(lines.first { $0.contains("calculator") })
        let body = try #require(lines.first { $0.contains("subtotal") })
        let indent = { (s: String) in s.prefix { $0 == " " }.count }
        #expect(indent(file) > 0)
        #expect(indent(body) > indent(file))
    }

    @Test func secretsInAPictureAreStillFlagged() async throws {
        let draft = try await ScreenTextRecognizer().draft(from: try render(["connect failed", "password: swordfishmarmalade"]))
        #expect(draft.findings.contains("credential-assignment"))
    }

    @Test func aBlankPictureSaysNoTextWasFound() async throws {
        #expect(await code(try blank(width: 400, height: 200)) == .diagnosticEmpty)
    }

    @Test func anOversizedPictureIsRefused() async throws {
        #expect(await code(try blank(width: ScreenTextRecognizer.maxSide + 1, height: 2)) == .diagnosticTooLarge)
    }

    @Test func cancellationStopsRecognition() async throws {
        let image = try render(["error: something broke"])
        let task = Task {
            // Wait to be cancelled, so the order doesn't depend on timing.
            while !Task.isCancelled { await Task.yield() }
            return try await ScreenTextRecognizer().draft(from: image)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func captureSizeStaysWithinTheLimits() {
        let normal = ScreenTextRecognizer.captureSize(points: CGSize(width: 800, height: 600), scale: 2)
        #expect(normal == (1600, 1200))
        for size in [CGSize(width: 20_000, height: 100), CGSize(width: 9_000, height: 9_000)] {
            let capped = ScreenTextRecognizer.captureSize(points: size, scale: 2)
            #expect(max(capped.width, capped.height) <= ScreenTextRecognizer.maxSide)
            #expect(capped.width * capped.height <= ScreenTextRecognizer.maxPixels)
        }
    }
}
