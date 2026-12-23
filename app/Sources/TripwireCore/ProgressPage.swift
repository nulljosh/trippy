import Charts
import SwiftUI

extension Tally.Pile {
    var icon: String { switch self { case .issues: "smallcircle.filled.circle"; case .pulls: "arrow.triangle.pull"; case .tests: "checkmark.seal"; case .apps: "bag" } }
    var name: String { switch self { case .issues: "Issues"; case .pulls: "Pull requests"; case .tests: "Failing projects"; case .apps: "Apps not live" } }
    /// One colour each, on every chart. Checked for colour blindness on both backgrounds.
    var colour: Color { switch self { case .issues: Look.accent; case .pulls: Look.live; case .tests: Look.merged; case .apps: Color(light: 0x9A6700, dark: 0xBB8009) } }
}

/// What is left, what changed since the start of the time shown, and about when it ends. One screen:
/// a row for each pile, then one chart of everything there was to do against what got done.
/// It takes plain values, so it is only drawn again when a count changes and not on every step of a fix.
public struct ProgressPage: View, Equatable {
    public enum Span: String, CaseIterable { case day = "24 hours", week = "8 days" }
    let tallies: [Tally], left: [Left]
    var under = false   // the window's own buttons are over the title
    var open: (Tally.Pile) -> Void = { _ in }
    @State var span: Span = .day
    @State private var at: Date?   // under the pointer
    public nonisolated static func == (a: Self, b: Self) -> Bool { a.tallies == b.tallies && a.left == b.left && a.under == b.under }

    public init(tallies: [Tally], left: [Left], under: Bool = false, span: Span = .day, open: @escaping (Tally.Pile) -> Void = { _ in }) {
        self.tallies = tallies; self.left = left; self.under = under; self.open = open; _span = State(initialValue: span)
    }

    var now: Date { tallies.last?.at ?? Date() }
    var since: Date { now.addingTimeInterval(span == .day ? -86_400 : -8 * 86_400) }
    var shown: [Tally] { tallies.filter { $0.at >= since } }

    /// Issues and pull requests together: what there was to do, and how much of it is done, counted from the start of the time shown.
    struct Point: Identifiable, Equatable { let at: Date, all: Int, done: Int; var id: Date { at }; var left: Int { all - done } }
    static func burn(_ shown: [Tally]) -> [Point] {
        guard let first = shown.first else { return [] }
        return shown.map { t in
            let done = max(0, t.closed - first.closed + t.merged - first.merged)
            return Point(at: t.at, all: t.issues + t.pulls + done, done: done)
        }
    }

    public var body: some View {
        let shown = shown, burn = Self.burn(shown), outlook = Board.outlook(left)
        GeometryReader { window in
            let wide = window.size.width > 620
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(outlook.0).font(.title.weight(.bold))
                            Text([sentence(burn), outlook.1].filter { !$0.isEmpty }.joined(separator: " ")).font(.callout).foregroundColor(Look.sub)
                        }
                        Spacer(minLength: 16)
                        Picker("Show", selection: $span) { ForEach(Span.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(left.enumerated()), id: \.element.id) { n, l in
                            if n > 0 { Divider().padding(.leading, 48) }
                            row(l, shown, wide: wide)
                        }
                    }.background(Look.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    if burn.count > 1 { chart(burn) } else {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Counting what was open before").foregroundColor(Look.sub) }
                        Spacer(minLength: 0)
                    }
                }
                .padding(24).padding(.top, under ? 20 : 0)
                .frame(maxWidth: 1100).frame(height: max(window.size.height, wide ? 600 : 720)).frame(maxWidth: .infinity)
            }
        }
    }

    /// What got done against what came in, which is what decides whether the list gets shorter.
    func sentence(_ burn: [Point]) -> String {
        guard let a = burn.first, let b = burn.last, burn.count > 1 else { return "" }
        let new = max(0, b.all - a.all)
        return "\(b.done) finished and \(new) new in the last \(span.rawValue)."
    }

    /// One pile. Pressing it opens its page.
    func row(_ l: Left, _ shown: [Tally], wide: Bool) -> some View {
        let seen = shown.compactMap { t in t[l.pile].map { Seen(at: t.at, n: $0) } }
        return Button { open(l.pile) } label: {
            HStack(spacing: 12) {
                Image(systemName: l.pile.icon).foregroundColor(l.pile.colour).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.pile.name)
                    Text(l.note).font(.callout).foregroundColor(Look.sub).lineLimit(wide ? 1 : 3).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                if wide, seen.count > 1 { spark(seen) }
                change(seen.count > 1 ? l.count - seen[0].n : nil)
                Text("\(l.count)").font(.title2.weight(.bold)).monospacedDigit().frame(minWidth: 48, alignment: .trailing)
            }
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 56).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundColor(Look.text).help("Open \(l.pile.name)")
    }

    struct Seen: Identifiable { let at: Date, n: Int; var id: Date { at } }
    func spark(_ seen: [Seen]) -> some View {
        let low = seen.map(\.n).min() ?? 0, high = seen.map(\.n).max() ?? 1
        return Chart(seen) { LineMark(x: .value("Time", $0.at), y: .value("Open", $0.n)).foregroundStyle(Look.sub).lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)) }
            .chartXAxis(.hidden).chartYAxis(.hidden).chartYScale(domain: low...max(high, low + 1)).frame(width: 96, height: 24).accessibilityHidden(true)
    }

    /// More or fewer than at the start of the time shown. Fewer is good, and the arrow says it without the colour.
    func change(_ d: Int?) -> some View {
        let n = d ?? 0
        return Text(d == nil ? "" : n == 0 ? "same" : "\(n < 0 ? "\u{2193}" : "\u{2191}") \(abs(n))")
            .font(.callout.monospacedDigit()).foregroundColor(n == 0 ? Look.sub : n < 0 ? Look.live : Look.wait)
            .frame(width: 64, alignment: .trailing).accessibilityLabel(d == nil ? "" : n == 0 ? "Same as before" : "\(abs(n)) \(n < 0 ? "fewer" : "more")")
    }

    /// The top line is everything there was to do, the bottom one what got done. The space between is what is left.
    @ViewBuilder func keys(_ near: Point?, _ one: Point) -> some View {
        if let near { Text(moment(near.at)).foregroundColor(Look.sub) }
        key("Total", Look.sub, one.all)
        key("Finished", Look.live, one.done)
        key("Left", Look.accent.opacity(0.35), one.left, block: true)
    }

    func chart(_ burn: [Point]) -> some View {
        let near = at.flatMap { t in burn.min { abs($0.at.timeIntervalSince(t)) < abs($1.at.timeIntervalSince(t)) } }, one = near ?? burn.last!
        return VStack(alignment: .leading, spacing: 12) {
            // The title and its key on one line, or the key under the title where that line is too short.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 16) { Text("Issues and pull requests").font(.headline); Spacer(minLength: 8); keys(near, one) }
                VStack(alignment: .leading, spacing: 8) { Text("Issues and pull requests").font(.headline); HStack(spacing: 16) { keys(near, one) } }
            }.font(.callout.monospacedDigit()).lineLimit(1)
            Chart {
                ForEach(burn) { p in
                    AreaMark(x: .value("Time", p.at), yStart: .value("Finished", p.done), yEnd: .value("All", p.all)).foregroundStyle(Look.accent.opacity(0.14))
                }
                ForEach(burn) { p in
                    LineMark(x: .value("Time", p.at), y: .value("All", p.all), series: .value("Line", "All")).foregroundStyle(Look.sub).lineStyle(StrokeStyle(lineWidth: 2))
                }
                ForEach(burn) { p in
                    LineMark(x: .value("Time", p.at), y: .value("Finished", p.done), series: .value("Line", "Finished")).foregroundStyle(Look.live).lineStyle(StrokeStyle(lineWidth: 2))
                }
                if let near { RuleMark(x: .value("Time", near.at)).foregroundStyle(Look.line).lineStyle(StrokeStyle(lineWidth: 1)) }
            }
            .chartXScale(domain: burn[0].at...burn[burn.count - 1].at).chartYScale(domain: .automatic(includesZero: true))
            .modifier(Axes(span: span)).modifier(Pointer(at: $at))
            .frame(minHeight: 160, maxHeight: .infinity)
        }
    }

    func key(_ name: String, _ colour: Color, _ n: Int, block: Bool = false) -> some View {
        HStack(spacing: 6) { RoundedRectangle(cornerRadius: block ? 2 : 4).fill(colour).frame(width: block ? 12 : 8, height: 8); Text(name).foregroundColor(Look.sub); Text("\(n)").fontWeight(.semibold) }
    }

    func moment(_ d: Date) -> String { span == .day ? d.formatted(.dateTime.hour().minute()) : d.formatted(.dateTime.weekday(.abbreviated).day().hour()) }

    struct Axes: ViewModifier {
        let span: Span
        func body(content: Content) -> some View {
            content.chartLegend(.hidden)
                .chartXAxis {
                    AxisMarks(values: span == .day ? .stride(by: .hour, count: 4) : .stride(by: .day)) { _ in
                        AxisValueLabel(format: span == .day ? .dateTime.hour() : .dateTime.weekday(.abbreviated).day(), collisionResolution: .greedy).foregroundStyle(Look.sub)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(Look.line.opacity(0.6)); AxisValueLabel().foregroundStyle(Look.sub)
                    }
                }
        }
    }
    struct Pointer: ViewModifier {
        @Binding var at: Date?
        func body(content: Content) -> some View {
            content.chartOverlay { chart in
                GeometryReader { g in
                    Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { h in
                        if case .active(let p) = h { at = chart.value(atX: p.x - g[chart.plotAreaFrame].minX) } else { at = nil }
                    }
                }
            }
        }
    }
}
