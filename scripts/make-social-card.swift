// Draws the picture shown when the repo link is shared, using a real screenshot of the app.
// usage: swift scripts/make-social-card.swift <out.jpg>   (run from the repo root)
import AppKit
import SwiftUI

func hex(_ v: UInt32) -> Color {
    Color(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
}
func load(_ path: String) -> CGImage {
    guard let image = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { fatalError("can't read \(path)") }
    return image
}

let icon = load("docs/media/icon.png")
// Just the panel, without the window shadow around it.
let panel = load("docs/media/08-review-proof.png").cropping(to: CGRect(x: 46, y: 40, width: 935, height: 962))!

struct Card: View {
    let panelWidth: CGFloat = 540
    var body: some View {
        ZStack(alignment: .topLeading) {
            hex(0x0D1016)
            RadialGradient(colors: [hex(0x8C93FF).opacity(0.5), hex(0x8C93FF).opacity(0.16), .clear], center: UnitPoint(x: 0.78, y: 0.35), startRadius: 0, endRadius: 760)
            RadialGradient(colors: [hex(0x59D5A3).opacity(0.28), .clear], center: UnitPoint(x: 0.98, y: 1.0), startRadius: 0, endRadius: 420)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    Image(decorative: icon, scale: 1).resizable().frame(width: 76, height: 76)
                    Text("Patchbeam").font(.system(size: 40, weight: .semibold)).foregroundStyle(hex(0xF5F7FB))
                }
                Text("Broken test in.\nTested fix out.")
                    .font(.system(size: 66, weight: .bold)).tracking(-1.5).lineSpacing(-2)
                    .foregroundStyle(LinearGradient(colors: [.white, hex(0xC5C9FF)], startPoint: .top, endPoint: .bottom))
                    .fixedSize().padding(.top, 40)
                HStack(spacing: 14) {
                    Text("exit 1").foregroundStyle(hex(0xFF7D83))
                    Image(systemName: "arrow.right").font(.system(size: 22, weight: .bold)).foregroundStyle(hex(0xA8B2C4))
                    Text("exit 0").foregroundStyle(hex(0x59D5A3))
                }
                .font(.system(size: 30, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 22).padding(.vertical, 12)
                .background(SwiftUI.Capsule().fill(.black.opacity(0.45)))
                .overlay(SwiftUI.Capsule().strokeBorder(hex(0x3D475A), lineWidth: 1.5))
                .padding(.top, 34)
                Text("Lives in your MacBook's notch").font(.system(size: 26, weight: .medium)).foregroundStyle(hex(0xC2CBDB)).padding(.top, 34)
            }
            .padding(.leading, 68).padding(.top, 72)

            Image(decorative: panel, scale: 1).resizable().interpolation(.high)
                .frame(width: panelWidth, height: panelWidth * 962 / 935)
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 30, bottomTrailingRadius: 30, style: .continuous))
                .overlay(UnevenRoundedRectangle(bottomLeadingRadius: 30, bottomTrailingRadius: 30, style: .continuous).stroke(hex(0x8C93FF).opacity(0.45), lineWidth: 1.5))
                .shadow(color: .black.opacity(0.6), radius: 34, y: 18)
                .offset(x: 1280 - panelWidth - 60, y: -2)
        }
        .frame(width: 1280, height: 640).clipped()
    }
}

MainActor.assumeIsolated {
    let renderer = ImageRenderer(content: Card())
    renderer.scale = 1
    let jpg = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .jpeg, properties: [.compressionFactor: 0.93])!
    try! jpg.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    print("\(CommandLine.arguments[1]): \(jpg.count / 1000) KB")
}
