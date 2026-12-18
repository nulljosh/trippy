import SwiftUI

/// Colours from brand/tokens.css. Red is the only colour Tripwire owns; green and amber only ever mean a state.
public enum Look {
    public static let bg = Color(light: 0xFDFDFD, dark: 0x110A0B)
    public static let surface = Color(light: 0xF5F3F4, dark: 0x1D1416)
    public static let raised = Color(light: 0xECE8EA, dark: 0x2A1E21)
    public static let line = Color(light: 0xE3DDDF, dark: 0x35262A)
    public static let text = Color(light: 0x1A1A1A, dark: 0xF5F2F3)
    public static let sub = Color(light: 0x5D5A5C, dark: 0xB1A6A9)
    public static let accent = Color(light: 0xB3122F, dark: 0xFF7088)
    public static let button = Color(light: 0xB3122F, dark: 0xC8193A)
    public static let live = Color(light: 0x1A7F37, dark: 0x4CAF6E)
    public static let wait = Color(light: 0x9A6700, dark: 0xE0A800)
    public static let added = Color(light: 0xE3F4E7, dark: 0x13301C)
    public static let removed = Color(light: 0xFBE6E9, dark: 0x3F151D)

    public static func stage(_ s: Stage) -> Color {
        switch s {
        case .open: sub
        case .queued, .working, .ready: wait
        case .pr, .merged: live
        case .person, .failed: accent
        }
    }
}

public extension Color {
    init(light: UInt32, dark: UInt32) {
        func c(_ h: UInt32, _ s: UInt32) -> CGFloat { CGFloat(h >> s & 255) / 255 }
        #if canImport(AppKit)
        self.init(nsColor: NSColor(name: nil) { a in
            let h = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c(h, 16), green: c(h, 8), blue: c(h, 0), alpha: 1)
        })
        #else
        self.init(uiColor: UIColor { t in
            let h = t.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c(h, 16), green: c(h, 8), blue: c(h, 0), alpha: 1)
        })
        #endif
    }
}

/// The one solid button on a screen.
public struct RedButton: ButtonStyle {
    let height: CGFloat
    @Environment(\.isEnabled) private var on
    public init(height: CGFloat = 32) { self.height = height }
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.semibold)).foregroundColor(.white)
            .padding(.horizontal, height / 2).frame(minHeight: height)
            .background(Look.button.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
            .opacity(on ? 1 : 0.4).contentShape(Capsule())
    }
}

public struct QuietButton: ButtonStyle {
    let height: CGFloat
    @Environment(\.isEnabled) private var on
    public init(height: CGFloat = 32) { self.height = height }
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.medium)).foregroundColor(Look.text)
            .padding(.horizontal, height / 2).frame(minHeight: height)
            .background(Look.raised.opacity(configuration.isPressed ? 0.6 : 1), in: Capsule())
            .opacity(on ? 1 : 0.4).contentShape(Capsule())
    }
}

public struct StageMark: View {
    let stage: Stage
    public init(_ s: Stage) { stage = s }
    public var body: some View {
        Image(systemName: ["open": "circle", "queued": "clock", "working": "hammer.fill", "ready": "eye.fill", "pr": "arrow.triangle.pull",
                           "person": "person.fill", "failed": "exclamationmark.triangle.fill", "merged": "checkmark.circle.fill"][stage.rawValue]!)
            .foregroundColor(Look.stage(stage)).accessibilityLabel(stage.words)
    }
}

/// A unified diff, one row per line, coloured by what it does.
public struct DiffView: View {
    let lines: [(Int, String)]
    public init(_ diff: String) {
        lines = Array(diff.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("index ") && !$0.hasPrefix("--- ") && !$0.hasPrefix("+++ ") && !$0.hasPrefix("new file mode") }
            .prefix(1500).map(String.init).enumerated()).map { ($0.offset, $0.element) }
    }
    public var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(lines, id: \.0) { _, l in
                if l.hasPrefix("diff --git") {
                    Text(l.components(separatedBy: " b/").last ?? l).font(.callout.weight(.semibold)).padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 6)
                } else {
                    Text(l.isEmpty ? " " : l).font(.system(.caption, design: .monospaced))
                        .foregroundColor(l.hasPrefix("@@") ? Look.sub : Look.text)
                        .padding(.horizontal, 12).padding(.vertical, 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background { Rectangle().fill(l.hasPrefix("+") ? Look.added : l.hasPrefix("-") ? Look.removed : .clear) }
                }
            }
        }
        .textSelection(.enabled).padding(.bottom, 12)
        .background(Look.surface).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
