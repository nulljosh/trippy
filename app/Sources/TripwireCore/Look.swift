import SwiftUI

/// Colours from brand/tokens.css: cool greys, green for what you do, blue for links, purple for merged.
/// Red is kept for two things only, a removed line and something that failed.
public enum Look {
    /// One corner for rows, fields and code. Cards use 12.
    public static let corner: CGFloat = 8
    public static let bg = Color(light: 0xFFFFFF, dark: 0x0D1117)
    public static let surface = Color(light: 0xF6F8FA, dark: 0x151B23)
    /// See-through, so it sits as well on glass as on white.
    public static let raised = Color(light: 0x1F2328, dark: 0xF0F6FC, 0.1, 0.13)
    public static let line = Color(light: 0xD1D9E0, dark: 0x2F3742)
    public static let text = Color(light: 0x1F2328, dark: 0xF0F6FC)
    public static let sub = Color(light: 0x59636E, dark: 0x9198A1)
    public static let accent = Color(light: 0x0969DA, dark: 0x4493F8)
    public static let button = Color(light: 0x1F883D, dark: 0x238636)
    public static let live = Color(light: 0x1A7F37, dark: 0x3FB950)
    public static let wait = Color(light: 0x9A6700, dark: 0xD29922)
    public static let merged = Color(light: 0x8250DF, dark: 0xAB7DF8)
    public static let bad = Color(light: 0xD1242F, dark: 0xF85149)
    public static let added = Color(light: 0xDAFBE1, dark: 0x12261E)
    public static let removed = Color(light: 0xFFEBE9, dark: 0x2B1A1E)
    public static let addedWord = Color(light: 0xACEEBB, dark: 0x1B4A2A)      // the words that changed, inside the line that did
    public static let removedWord = Color(light: 0xFFC1BC, dark: 0x6B2A2E)

    public static func stage(_ s: Stage) -> Color {
        switch s {
        case .open, .pr: live
        case .queued, .person: sub
        case .working: wait
        case .ready: accent
        case .merged: merged
        case .failed: bad
        }
    }
}

public extension Color {
    init(light: UInt32, dark: UInt32, _ la: CGFloat = 1, _ da: CGFloat = 1) {
        func c(_ h: UInt32, _ s: UInt32) -> CGFloat { CGFloat(h >> s & 255) / 255 }
        #if canImport(AppKit)
        self.init(nsColor: NSColor(name: nil) { a in
            let d = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, h = d ? dark : light
            return NSColor(srgbRed: c(h, 16), green: c(h, 8), blue: c(h, 0), alpha: d ? da : la)
        })
        #else
        self.init(uiColor: UIColor { t in
            let d = t.userInterfaceStyle == .dark, h = d ? dark : light
            return UIColor(red: c(h, 16), green: c(h, 8), blue: c(h, 0), alpha: d ? da : la)
        })
        #endif
    }
}

public extension View {
    /// Controls that float: Liquid Glass where the system has it, a see-through fill where it does not.
    @ViewBuilder func glass<S: Shape>(_ shape: S, _ tint: Color? = nil, pressed: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, *) {
            #if os(macOS)
            // tinted glass turns grey when the window is not in front, and white words vanish on it, so the colour is its own layer
            background(tint.map { $0.opacity(pressed ? 0.7 : 1) } ?? .clear, in: shape).glassEffect(.regular.interactive(), in: shape)
            #else
            glassEffect(.regular.tint(tint).interactive(), in: shape)
            #endif
        }
        else { background((tint ?? Look.raised).opacity(pressed ? 0.7 : 1), in: shape) }
        #else
        background((tint ?? Look.raised).opacity(pressed ? 0.7 : 1), in: shape)
        #endif
    }
    /// A bar that content slides under. Liquid Glass needs no bar behind its buttons.
    @ViewBuilder func floatingBar() -> some View {
        #if compiler(>=6.2) && os(iOS)
        if #available(iOS 26, *) { self } else { background(.bar).overlay(alignment: .top) { Rectangle().fill(Look.line).frame(height: 0.5) } }
        #else
        background(.bar).overlay(alignment: .top) { Rectangle().fill(Look.line).frame(height: 0.5) }
        #endif
    }
}

/// The one solid button on a screen.
public struct MainButton: ButtonStyle {
    let height: CGFloat
    @Environment(\.isEnabled) private var on
    public init(height: CGFloat = 32) { self.height = height }
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.semibold)).foregroundColor(.white)
            .padding(.horizontal, height / 2).frame(minHeight: height)
            .glass(Capsule(), Look.button, pressed: configuration.isPressed)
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
            .glass(Capsule(), pressed: configuration.isPressed)
            .opacity(on ? 1 : 0.4).contentShape(Capsule())
    }
}

public struct StageMark: View {
    let stage: Stage
    public init(_ s: Stage) { stage = s }
    public var body: some View {
        Image(systemName: ["open": "smallcircle.filled.circle", "queued": "clock", "working": "hammer.fill", "ready": "eye.fill", "pr": "arrow.triangle.pull",
                           "person": "questionmark.circle", "failed": "exclamationmark.triangle.fill", "merged": "arrow.triangle.merge"][stage.rawValue]!)
            .foregroundColor(Look.stage(stage)).accessibilityLabel(stage.words)
    }
}

/// The stage in words, for the top of an issue.
public struct StagePill: View {
    let stage: Stage
    public init(_ s: Stage) { stage = s }
    public var body: some View {
        HStack(spacing: 6) { StageMark(stage).accessibilityHidden(true); Text(stage.words) }.font(.callout.weight(.medium)).foregroundColor(Look.text)
            .padding(.horizontal, 10).frame(minHeight: 28).background(Look.stage(stage).opacity(0.14), in: Capsule())
    }
}

/// What GitHub says about a pull request's checks.
public struct ChecksLine: View {
    let s: PullStatus
    public init(_ s: PullStatus) { self.s = s }
    public var body: some View {
        let bad = s.checks == .failed || s.mergeable == "CONFLICTING"
        Label(s.words, systemImage: bad ? "xmark.circle.fill" : s.checks == .running ? "clock" : "checkmark.circle.fill")
            .foregroundColor(bad ? Look.bad : s.checks == .running ? Look.wait : Look.live)
    }
}

/// How much of a project is dealt with, as a small pie.
public struct Pie: View {
    let share: Double
    public init(_ share: Double) { self.share = min(1, max(0, share)) }
    struct Slice: Shape {
        let share: Double
        func path(in r: CGRect) -> Path {
            Path { p in
                let c = CGPoint(x: r.midX, y: r.midY)
                p.move(to: c); p.addArc(center: c, radius: r.width / 2, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * share), clockwise: false); p.closeSubpath()
            }
        }
    }
    public var body: some View {
        ZStack { Circle().strokeBorder(share > 0 ? Look.live : Look.sub, lineWidth: 1.5); if share > 0 { Slice(share: share).fill(Look.live).padding(3) } }
            .frame(width: 14, height: 14).accessibilityHidden(true)
    }
}

/// A project's pie while its issues are being fixed: an amber ring around it fills as the work in hand gets on.
public struct BusyPie: View {
    let share: Double, work: [Live]
    public init(_ share: Double, _ work: [Live]) { self.share = share; self.work = work }
    public var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            let on = work.isEmpty ? 0 : work.reduce(0) { $0 + $1.whole(t.date) } / Double(work.count)
            ZStack {
                Circle().stroke(Look.wait.opacity(0.25), lineWidth: 2)
                Circle().trim(from: 0, to: max(0.04, on)).stroke(Look.wait, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90)).animation(.easeOut(duration: 0.2), value: on)
                Pie(share).scaleEffect(0.72)
            }.frame(width: 16, height: 16)
        }.accessibilityHidden(true)
    }
}

/// The app's own icon.
public struct AppMark: View {
    let size: CGFloat
    #if os(macOS)
    /// Read from the app itself. Asking macOS for it waits on the system's icon service, and the whole app waits with it.
    static let icon = Bundle.main.url(forResource: "Trippy", withExtension: "icns").flatMap { NSImage(contentsOf: $0) } ?? NSImage()
    #endif
    public init(_ size: CGFloat) { self.size = size }
    public var body: some View {
        #if os(macOS)
        Image(nsImage: Self.icon).resizable().frame(width: size * 1.24, height: size * 1.24).frame(width: size, height: size).accessibilityHidden(true)  // a Mac icon file has a clear margin all round
        #else
        Image("Mark").resizable().frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)).accessibilityHidden(true)
        #endif
    }
}

/// A page with nothing on it yet, which says why.
public struct Blank: View {
    let title: String, text: String
    public init(_ title: String, _ text: String = "") { self.title = title; self.text = text }
    public var body: some View {
        VStack(spacing: 8) {
            AppMark(88).padding(.bottom, 4)
            Text(title).font(.title3.weight(.semibold))
            if !text.isEmpty { Text(text).foregroundColor(Look.sub).multilineTextAlignment(.center).frame(maxWidth: 320) }
        }.foregroundColor(Look.text).padding(24)
    }
}

/// Colours code a little, so a change reads at a glance. Files that are mostly words are left alone.
public enum Ink {
    static let word = Color(light: 0x6639BA, dark: 0xD2A8FF), string = Color(light: 0x0A3069, dark: 0xA5D6FF), number = Color(light: 0x0550AE, dark: 0x79C0FF)
    static let words = Set("as async await break case catch class const continue def default defer del do done elif else end enum esac except export extends extension false False fi final finally fn for from func function guard if implements import in init inout interface is lambda let match mut new nil none None null override pass private protocol pub public raise return self static struct super switch then this throw throws true True try type typealias undefined use var void where while with yield".split(separator: " ").map(String.init))
    static let slashes = Set("swift js jsx ts tsx mjs cjs c h cc cpp hpp m mm java kt kts go rs css scss json jsonc php dart zig glsl".split(separator: " ").map(String.init))
    static let hashes = Set("py rb sh zsh bash fish yml yaml toml gd conf cfg pl r dockerfile makefile gemfile".split(separator: " ").map(String.init))
    static func rule(_ comment: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: #"("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`[^`]*`)|("# + comment + #")|\b(\d[\w.]*)\b|\b([A-Za-z_]\w*)\b"#)
    }
    static let slash = rule(#"//.*$|/\*.*?(?:\*/|$)|^\s*\*(?:\s.*)?$"#), hash = rule(#"(?:^|(?<=\s))#.*$"#)

    public static func paint(_ text: String, file: String, changed: [Range<Int>] = [], mark: Color = .clear) -> AttributedString {
        var out = AttributedString(text)
        let last = file.split(separator: "/").last.map { $0.lowercased() } ?? "", kind = last.split(separator: ".").last.map(String.init) ?? ""
        if let rule = slashes.contains(kind) ? slash : hashes.contains(kind) ? hash : nil {
            let ns = text as NSString
            for m in rule.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let color: Color? = m.range(at: 1).length > 0 ? string : m.range(at: 2).length > 0 ? Look.sub : m.range(at: 3).length > 0 ? number : words.contains(ns.substring(with: m.range)) ? word : nil
                if let color, let r = Range(m.range, in: text), let a = AttributedString.Index(r.lowerBound, within: out), let b = AttributedString.Index(r.upperBound, within: out) { out[a..<b].foregroundColor = color }
            }
        }
        for r in changed where r.lowerBound >= 0 && r.upperBound <= text.count {
            out[out.index(out.startIndex, offsetByCharacters: r.lowerBound)..<out.index(out.startIndex, offsetByCharacters: r.upperBound)].backgroundColor = mark
        }
        return out
    }

    /// Which letters differ between a line and the one that replaced it. Nil when they have little in common.
    public static func changes(_ old: String, _ new: String) -> ([Range<Int>], [Range<Int>])? {
        let a = pieces(old), b = pieces(new)
        guard a.count < 200, b.count < 200 else { return nil }
        let d = b.difference(from: a)
        var gone = Set<Int>(), come = Set<Int>()
        for c in d { switch c { case .remove(let o, _, _): gone.insert(o); case .insert(let o, _, _): come.insert(o) } }
        func solid(_ p: [String]) -> Int { p.filter { $0.contains { !$0.isWhitespace } }.count }
        let same = solid(a.indices.filter { !gone.contains($0) }.map { a[$0] })
        guard same * 2 >= max(solid(a), solid(b)), !(gone.isEmpty && come.isEmpty) else { return nil }
        return (spans(a, gone), spans(b, come))
    }
    static func pieces(_ s: String) -> [String] {
        var out: [String] = [], inWord = false
        for c in s { let w = c.isLetter || c.isNumber || c == "_"; if w && inWord { out[out.count - 1].append(c) } else { out.append(String(c)) }; inWord = w }
        return out
    }
    /// Neighbours become one mark, also across a single space.
    static func spans(_ p: [String], _ hit: Set<Int>) -> [Range<Int>] {
        var out: [Range<Int>] = [], at = 0
        for (n, s) in p.enumerated() {
            let end = at + s.count
            if hit.contains(n) {
                if let l = out.last, at - l.upperBound <= (n > 0 && p[n - 1] == " " ? 1 : 0) { out[out.count - 1] = l.lowerBound..<end } else { out.append(at..<end) }
            }
            at = end
        }
        return out
    }
}

/// One file of a unified diff, with the line numbers worked out from its hunk headers.
public struct DiffFile: Identifiable, Equatable {
    public struct Line: Identifiable, Equatable { public let id: Int; public let old: Int?, new: Int?; public let mark: Character; public var text: String; public var changed: [Range<Int>] = [] }
    public let id: Int, name: String
    public var lines: [Line] = [], added = 0, removed = 0
    public var notes: [String] = []   // what happened to the file itself: renamed, deleted, made executable
    public var cut = false            // some of its lines are not here

    public static func parse(_ diff: String, limit: Int = 2000) -> [DiffFile] {
        var out: [DiffFile] = [], old = 0, new = 0, n = 0, inHunk = false
        for raw in diff.components(separatedBy: "\n") {
            if raw.hasPrefix("diff --git ") {
                out.append(DiffFile(id: out.count, name: raw.components(separatedBy: " b/").last ?? raw)); inHunk = false; continue
            }
            guard !out.isEmpty else { continue }
            let at = out.count - 1
            if !inHunk, let note = note(raw) { out[at].notes.append(note); continue }
            if raw.hasPrefix("@@"), let m = raw.firstMatch(of: /^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@(.*)/) {
                old = Int(m.output.1) ?? 0; new = Int(m.output.2) ?? 0; inHunk = true
                if n >= limit { out[at].cut = true; continue }
                out[at].lines.append(Line(id: n, old: nil, new: nil, mark: "@", text: m.output.3.trimmingCharacters(in: .whitespaces))); n += 1
                continue
            }
            guard inHunk, let c = raw.first, " +-".contains(c) else { continue }
            let text = String(raw.dropFirst())
            if n < limit { out[at].lines.append(Line(id: n, old: c == "+" ? nil : old, new: c == "-" ? nil : new, mark: c, text: text)); n += 1 } else { out[at].cut = true }
            if c != "+" { old += 1 }; if c != "-" { new += 1 }
            if c == "+" { out[at].added += 1 } else if c == "-" { out[at].removed += 1 }
        }
        return out
    }

    /// Pairs each removed line with the line after it that took its place, and marks the words that differ.
    mutating func pair() {
        var n = 0
        while n < lines.count {
            guard lines[n].mark == "-" else { n += 1; continue }
            var mid = n; while mid < lines.count, lines[mid].mark == "-" { mid += 1 }
            var end = mid; while end < lines.count, lines[end].mark == "+" { end += 1 }
            var next = mid
            for o in n..<mid {
                for k in next..<min(end, next + 6) {
                    if let (a, b) = Ink.changes(lines[o].text, lines[k].text) { lines[o].changed = a; lines[k].changed = b; next = k + 1; break }
                }
            }
            n = end
        }
    }

    /// Takes off the spaces every line starts with, for a screen too narrow to spend on them.
    mutating func dedent() {
        let code = lines.filter { $0.mark != "@" && !$0.text.allSatisfy(\.isWhitespace) }
        guard let cut = code.map({ $0.text.prefix { $0 == " " }.count }).min(), cut > 0 else { return }
        for n in lines.indices where lines[n].mark != "@" {
            lines[n].text = String(lines[n].text.dropFirst(cut))
            lines[n].changed = lines[n].changed.compactMap { $0.upperBound <= cut ? nil : max(0, $0.lowerBound - cut)..<($0.upperBound - cut) }
        }
    }

    /// What a page draws. Kept, because a page is drawn far more often than its diff changes.
    final class Box { let files: [DiffFile]; init(_ f: [DiffFile]) { files = f } }
    static let kept = NSCache<NSString, Box>()
    static func drawn(_ diff: String, all: [String]) -> [DiffFile] {
        let key = (all.joined(separator: "\n") + "\n\n" + diff) as NSString
        if let b = kept.object(forKey: key) { return b.files }
        let files = parse(diff, all: all).map { f in
            var f = f; f.pair()
            #if os(iOS)
            f.dedent()
            #endif
            return f
        }
        kept.countLimit = 24; kept.setObject(Box(files), forKey: key)
        return files
    }

    static func note(_ raw: String) -> String? {
        if raw.hasPrefix("new file") { return "New file" }
        if raw.hasPrefix("deleted file") { return "Deleted" }
        if raw.hasPrefix("rename from ") { return "Renamed from \(raw.dropFirst(12))" }
        if raw.hasPrefix("copy from ") { return "Copied from \(raw.dropFirst(10))" }
        if raw.hasPrefix("new mode ") { return raw.hasSuffix("755") ? "Now executable" : raw.hasSuffix("120000") ? "Now a link" : "No longer executable" }
        if raw.hasPrefix("Binary files") || raw.hasPrefix("GIT binary patch") { return "Not text, so there are no lines to show" }
        return nil
    }

    /// The diff, plus a line for any file that did not fit in it, so nothing changes without being listed.
    public static func parse(_ diff: String, all: [String]) -> [DiffFile] {
        var out = parse(diff)
        let shown = Set(out.map(\.name)), moved = out.flatMap(\.notes)
        for f in all where !shown.contains(f) && !moved.contains("Renamed from \(f)") { var d = DiffFile(id: out.count, name: f); d.cut = true; out.append(d) }
        return out
    }
}

public struct DiffCount: View {
    let added: Int, removed: Int
    public init(_ a: Int, _ r: Int) { added = a; removed = r }
    public var body: some View {
        HStack(spacing: 6) { Text("+\(added)").foregroundColor(Look.live); Text("-\(removed)").foregroundColor(Look.bad) }
            .font(.caption.weight(.semibold).monospacedDigit()).accessibilityElement(children: .ignore).accessibilityLabel("\(added) lines added, \(removed) removed")
    }
}

public struct DiffView: View {
    let files: [DiffFile]
    /// `last` keeps only the end of each file's change, for a glance at code that is still being written.
    public init(_ diff: String, files all: [String] = [], last: Int? = nil) {
        files = DiffFile.drawn(diff, all: all).map { f in
            guard let last, f.lines.count > last else { return f }
            var f = f; f.lines = Array(f.lines.suffix(last)); return f
        }
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if files.count > 1 {
                HStack(spacing: 8) { Text("\(files.count) files changed").font(.callout.weight(.medium)); DiffCount(files.map(\.added).reduce(0, +), files.map(\.removed).reduce(0, +)) }
            }
            ForEach(files) { f in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text(f.name).font(.system(.callout, design: .monospaced).weight(.medium)).lineLimit(1).truncationMode(.head)
                        Spacer(minLength: 8); DiffCount(f.added, f.removed)
                    }.padding(.horizontal, 12).frame(minHeight: 36).background(Look.surface)
                    Rectangle().fill(Look.line).frame(height: 1)
                    ForEach(f.notes, id: \.self) { Text($0).font(.callout).foregroundColor(Look.sub).padding(.horizontal, 12).padding(.vertical, 6) }
                    LazyVStack(alignment: .leading, spacing: 0) { ForEach(f.lines) { row($0, f.name) } }.padding(.bottom, 4)
                    if f.cut { Text("Too long to show in full. Read the rest in the pull request before you merge.").font(.callout).foregroundColor(Look.wait).padding(12) }
                }
                .clipShape(RoundedRectangle(cornerRadius: Look.corner, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Look.corner, style: .continuous).stroke(Look.line))
            }
        }.textSelection(.enabled)
    }

    @ViewBuilder func row(_ l: DiffFile.Line, _ file: String) -> some View {
        if l.mark == "@" {
            Text(l.text.isEmpty ? " " : l.text).font(.system(.caption, design: .monospaced)).foregroundColor(Look.sub).lineLimit(1)
                .padding(.horizontal, 12).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).background { Rectangle().fill(Look.surface) }
        } else {
            // The indent is its own piece, so a line too long for the page carries on under its first letter.
            let indent = String(l.text.prefix { $0 == " " || $0 == "\t" }), code = String(l.text.dropFirst(indent.count))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text((l.new ?? l.old).map(String.init) ?? "").foregroundColor(Look.sub).frame(width: 34, alignment: .trailing)
                Text(String(l.mark)).foregroundColor(l.mark == "+" ? Look.live : l.mark == "-" ? Look.bad : .clear)
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    if !indent.isEmpty { Text(indent).lineLimit(1).fixedSize() }
                    Text(code.isEmpty ? " " : Ink.paint(code, file: file, changed: l.changed.compactMap { $0.upperBound <= indent.count ? nil : max(0, $0.lowerBound - indent.count)..<($0.upperBound - indent.count) },
                                                        mark: l.mark == "+" ? Look.addedWord : Look.removedWord)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .font(.system(.caption, design: .monospaced)).padding(.trailing, 12).padding(.vertical, 1.5)
            .background { Rectangle().fill(l.mark == "+" ? Look.added : l.mark == "-" ? Look.removed : .clear) }
        }
    }
}

/// Issue text the way GitHub draws it: headings, lists, tick boxes, code and pictures, plus links and bold inside a line.
public struct Prose: View {
    public enum Block: Equatable { case text(String), heading(String), item(String, String), code(String), picture(URL) }
    let blocks: [Block]
    public init(_ t: String) { blocks = Self.parse(t) }

    public static func parse(_ t: String) -> [Block] {
        var out: [Block] = [], para: [String] = [], code: [String]?
        func flush() { let p = para.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines); if !p.isEmpty { out.append(.text(p)) }; para = [] }
        for raw in t.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if code == nil, let m = line.firstMatch(of: /^```([^`]+)```(.*)$/) {  // a fence that opens and closes on one line
                flush(); out.append(.code(String(m.output.1))); para.append(String(m.output.2).trimmingCharacters(in: .whitespaces)); continue
            }
            if line.hasPrefix("```") { if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil } else { flush(); code = [] }; continue }
            if code != nil { code!.append(raw); continue }
            if line.isEmpty || line == "---" { flush(); continue }
            if let m = line.firstMatch(of: /^#{1,6}\s+(.+)$/) { flush(); out.append(.heading(String(m.output.1))); continue }
            if let m = line.firstMatch(of: /^[-*+]\s+(?:\[([ xX])\]\s+)?(.+)$/) {
                flush(); out.append(.item(m.output.1 == nil ? "\u{2022}" : m.output.1! == " " ? "\u{2610}" : "\u{2611}", String(m.output.2))); continue
            }
            if let m = line.firstMatch(of: /^(\d+[.)])\s+(.+)$/) { flush(); out.append(.item(String(m.output.1), String(m.output.2))); continue }
            var rest = Substring(raw), found = false
            while let m = rest.firstMatch(of: /!\[[^\]]*\]\((https:\/\/[^)\s]+)\)|<img[^>]*src="(https:\/\/[^"\s]+)"[^>]*>/) {
                found = true
                let before = String(rest[..<m.range.lowerBound])
                // Only GitHub's own hosts: a picture from anywhere else would tell that server you read the issue.
                if let u = URL(string: String(m.output.1 ?? m.output.2 ?? "")), let h = u.host, h == "github.com" || h.hasSuffix(".githubusercontent.com") {
                    if !before.trimmingCharacters(in: .whitespaces).isEmpty { para.append(before) }
                    flush(); out.append(.picture(u))
                } else { para.append(before + m.output.0) }
                rest = rest[m.range.upperBound...]
            }
            if found { if !rest.trimmingCharacters(in: .whitespaces).isEmpty { para.append(rest.trimmingCharacters(in: .whitespaces)) }; continue }
            para.append(raw)
        }
        if let code { out.append(.code(code.joined(separator: "\n"))) }
        flush()
        return out
    }

    static func inline(_ t: String) -> AttributedString {
        (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                switch b {
                case .text(let t): Text(Self.inline(t)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                case .heading(let t): Text(Self.inline(t)).font(.headline).padding(.top, 4)
                case .item(let mark, let t):
                    HStack(alignment: .firstTextBaseline, spacing: 8) { Text(mark).foregroundColor(Look.sub).frame(minWidth: 16, alignment: .trailing); Text(Self.inline(t)).lineSpacing(3).fixedSize(horizontal: false, vertical: true) }
                case .code(let t):
                    ScrollView(.horizontal, showsIndicators: false) { Text(t).font(.system(.callout, design: .monospaced)).padding(12) }
                        .background(Look.surface, in: RoundedRectangle(cornerRadius: Look.corner, style: .continuous))
                case .picture(let u):
                    AsyncImage(url: u) { p in if let i = p.image { i.resizable().scaledToFit() } else { Link(u.lastPathComponent, destination: u) } }.frame(maxWidth: 480, maxHeight: 480, alignment: .leading)
                }
            }
        }.textSelection(.enabled)
    }
}

/// Title and words for a new issue, shared by both apps.
public struct NewIssue: View {
    @ObservedObject var board: Board
    @State private var repo: String
    @State private var title = ""
    @State private var words = ""
    @State private var busy = false
    let close: (Issue?) -> Void
    #if os(iOS)
    let pad: CGFloat = 14, tall: CGFloat = 44
    #else
    let pad: CGFloat = 6, tall: CGFloat = 32
    #endif
    public init(board: Board, repo: String?, close: @escaping (Issue?) -> Void) {
        self.board = board; self.close = close; _repo = State(initialValue: repo ?? board.repos.first?.repo ?? "")
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New issue").font(.title2.weight(.bold))
            Picker("Project", selection: $repo) { ForEach(board.repos.map(\.repo).sorted(), id: \.self) { Text(String($0.split(separator: "/").last ?? "")).tag($0) } }.frame(maxWidth: 280, alignment: .leading)
            field { TextField("Title", text: $title).textFieldStyle(.plain).padding(10) }
            field {
                TextEditor(text: $words).scrollContentBackground(.hidden).font(.body).padding(6).frame(minHeight: 140)
                    .overlay(alignment: .topLeading) { if words.isEmpty { Text("What is wrong, and where").foregroundColor(Look.sub).padding(.horizontal, 11).padding(.vertical, pad).allowsHitTesting(false).accessibilityHidden(true) } }
                    .accessibilityLabel("What is wrong, and where")
            }
            Text("The more exact it is, the better the fix.").font(.callout).foregroundColor(Look.sub)
            HStack {
                Spacer()
                Button("Cancel") { close(nil) }.buttonStyle(QuietButton(height: tall)).keyboardShortcut(.cancelAction)
                Button("Create") { Task { busy = true; let i = await board.newIssue(repo, title: title, body: words); busy = false; if i != nil { close(i) } } }
                    .buttonStyle(MainButton(height: tall)).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || repo.isEmpty || busy).keyboardShortcut(.return, modifiers: .command)
            }
            if let t = board.trouble { Text(t).foregroundColor(Look.bad) }
        }.padding(24).foregroundColor(Look.text).background(Look.bg)
    }
    func field<V: View>(@ViewBuilder _ v: () -> V) -> some View { v().overlay(RoundedRectangle(cornerRadius: Look.corner, style: .continuous).strokeBorder(Look.line)) }
}

public struct Labels: View {
    let names: [String]
    public init(_ n: [String]) { names = n }
    public var body: some View {
        HStack(spacing: 6) {
            ForEach(names.prefix(4), id: \.self) { n in
                Text(n).font(.caption.weight(.medium)).foregroundColor(Look.sub).padding(.horizontal, 8).padding(.vertical, 3).overlay(Capsule().strokeBorder(Look.line))
            }
        }
    }
}

public extension Date {
    /// "3h", "2d", "5w": short enough for the end of a row.
    var ago: String {
        let s = max(0, Date().timeIntervalSince(self))
        switch s {
        case ..<3600: return "\(max(1, Int(s / 60)))m"
        case ..<86400: return "\(Int(s / 3600))h"
        case ..<(14 * 86400): return "\(Int(s / 86400))d"
        case ..<(365 * 86400): return "\(Int(s / 604800))w"
        default: return "\(Int(s / 31536000))y"
        }
    }
}

/// How long an issue has been worked on, counting, so a slow one never looks stuck.
public struct Clock: View {
    let began: Date
    public init(began: Date) { self.began = began }
    public var body: some View {
        Text(timerInterval: began...began.addingTimeInterval(86_400), countsDown: false).font(.caption.monospacedDigit()).foregroundColor(Look.wait)
    }
}

/// One segment for each step of a fix. The one being worked on fills slowly and only completes when the step does.
public struct StepBar: View {
    let live: Live, names: Bool
    public init(_ live: Live, names: Bool = true) { self.live = live; self.names = names }
    public var body: some View {
        let at = live.steps.firstIndex(of: live.step) ?? 0
        TimelineView(.periodic(from: .now, by: 1)) { t in
            HStack(alignment: .top, spacing: 6) {
                ForEach(Array(live.steps.enumerated()), id: \.offset) { n, s in
                    VStack(alignment: .leading, spacing: 6) {
                        FillBar(n < at ? 1 : n == at ? live.share(t.date) : 0, n < at ? Look.live : Look.wait)
                        if names { Text(s.words).font(.caption.weight(n == at ? .semibold : .regular)).foregroundColor(n == at ? Look.text : Look.sub).lineLimit(1) }
                    }
                }
            }
        }.accessibilityElement(children: .ignore).accessibilityLabel("Step \(at + 1) of \(live.steps.count): \(live.step.words)")
    }
}

public struct FillBar: View {
    let share: Double, color: Color
    public init(_ share: Double, _ color: Color) { self.share = min(1, max(0, share)); self.color = color }
    public var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Look.raised)
                Capsule().fill(color).frame(width: share == 0 ? 0 : max(4, g.size.width * share)).animation(.easeOut(duration: 0.2), value: share)   // moving all the time kept a fifth of a processor busy
            }
        }.frame(height: 4)
    }
}
