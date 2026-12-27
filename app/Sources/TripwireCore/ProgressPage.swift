import Charts
import SwiftUI

extension Tally.Pile {
    var name: String { switch self { case .issues: "Issues"; case .pulls: "Pull requests"; case .tests: "Failing projects"; case .apps: "Apps not live" } }
}

/// What is left, what changed since the start of the time shown, and about when it ends. One screen: a tile for each pile,
/// a chart of what was open, and under it, on the same clock, what got finished.
/// It takes plain values, so it is only drawn again when a count changes and not on every step of a fix.
public struct ProgressPage: View, Equatable {
    public enum Span: String, CaseIterable { case day = "24 hours", week = "8 days" }
    let tallies: [Tally], left: [Left]
    var under = false   // the window's own buttons are over the title
    var open: (Tally.Pile) -> Void = { _ in }
    @State var span: Span = .day
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var at: Date?   // under the pointer, or where a finger tapped
    public nonisolated static func == (a: Self, b: Self) -> Bool { a.tallies == b.tallies && a.left == b.left && a.under == b.under }

    public init(tallies: [Tally], left: [Left], under: Bool = false, span: Span = .day, open: @escaping (Tally.Pile) -> Void = { _ in }) {
        self.tallies = tallies; self.left = left; self.under = under; self.open = open; _span = State(initialValue: span)
    }

    var unit: Calendar.Component { span == .day ? .hour : .day }
    var now: Date { tallies.last?.at ?? Date() }
    /// Whole hours or whole days, the one going on now included, so the lines and the bars share one clock.
    var clock: ClosedRange<Date> {
        let end = Calendar.current.dateInterval(of: unit, for: now)?.end ?? now
        return (Calendar.current.date(byAdding: unit, value: span == .day ? -24 : -8, to: end) ?? now)...end
    }

    public var body: some View {
        let clock = clock, shown = tallies.filter { $0.at >= clock.lowerBound }
        let done = Tally.finished(tallies, by: unit, count: span == .day ? 24 : 8, now: now), outlook = Board.outlook(left)
        GeometryReader { window in
            let wide = window.size.width > 620
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(outlook.0).font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
                            Text([Self.sentence(shown, span), outlook.1].filter { !$0.isEmpty }.joined(separator: " ")).font(.callout).foregroundColor(Look.sub)
                        }
                        Spacer(minLength: 16)
                        Picker("Show", selection: $span) { ForEach(Span.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: wide ? 4 : 2), spacing: 12) {
                        ForEach(left) { tile($0, shown) }
                    }
                    times(wide)
                    if shown.count > 1 { charts(shown, done, clock, short: window.size.height < 600) } else {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Counting what was open before").foregroundColor(Look.sub) }
                        Spacer(minLength: 0)
                    }
                }
                .padding(24).padding(.top, under ? 20 : 0)
                .frame(maxWidth: 1100).frame(height: max(window.size.height, wide ? 700 : 960)).frame(maxWidth: .infinity)
                .animation(still ? nil : .easeOut(duration: 0.3), value: left)   // a new count slides in, it does not jump
            }
        }
    }

    /// What got done against what came in, which is what decides whether the list gets shorter.
    static func sentence(_ shown: [Tally], _ span: Span) -> String {
        guard let a = shown.first, let b = shown.last, shown.count > 1 else { return "" }
        let done = max(0, b.closed - a.closed + b.merged - a.merged), new = max(0, b.issues + b.pulls + done - a.issues - a.pulls)
        return "\(done) finished and \(new) new in the last \(span.rawValue)."
    }

    /// One pile: how many, how that changed, and the one thing worth knowing about it. Pressing it opens its page.
    func tile(_ l: Left, _ shown: [Tally]) -> some View {
        let seen = shown.compactMap { $0[l.pile] }, change = seen.count > 1 ? l.count - seen[0] : 0
        return Button { open(l.pile) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(l.pile.name).font(.callout).foregroundColor(Look.sub)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(l.unread ? "\u{2013}" : "\(l.count)").font(.title.weight(.bold)).monospacedDigit().contentTransition(.numericText())
                    // Fewer is good, and the arrow says it without the colour.
                    if change != 0, !l.unread {
                        Text("\(change < 0 ? "\u{2193}" : "\u{2191}") \(abs(change))").font(.callout.monospacedDigit()).foregroundColor(change < 0 ? Look.live : Look.wait)
                            .accessibilityLabel("\(abs(change)) \(change < 0 ? "fewer" : "more") than \(span.rawValue) ago")
                    }
                }
                Text(l.brief).font(.callout).foregroundColor(Look.sub)
            }
            .lineLimit(1).minimumScaleFactor(0.8).padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Look.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundColor(Look.text).help(l.note).accessibilityElement(children: .combine).accessibilityHint("Opens \(l.pile.name)")
    }

    /// How long each pile takes, what that depends on, and the day it should be gone. The slowest one decides the headline.
    func times(_ wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Time left").font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(left) { l in
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        if wide { Text(l.pile.name).frame(width: 128, alignment: .leading); Text(l.why).foregroundColor(Look.sub) }
                        else { VStack(alignment: .leading, spacing: 4) { Text(l.pile.name); if !l.why.isEmpty { Text(l.why).font(.footnote).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true) } } }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(l.time).fontWeight(.semibold)
                            if !wide, let d = day(l) { Text(d).font(.footnote).foregroundColor(Look.sub) }
                        }.fixedSize()
                        if wide { Text(day(l) ?? "").foregroundColor(Look.sub).frame(width: 96, alignment: .trailing) }
                    }
                    .font(.callout.monospacedDigit()).padding(.vertical, 8).accessibilityElement(children: .combine)
                    if l.id != left.last?.id { Rectangle().fill(Look.line).frame(height: 1) }
                }
            }
        }
    }
    /// The estimate as a day, because "3 days" is easier to plan with as "Saturday".
    func day(_ l: Left) -> String? {
        guard l.count > l.yours, let d = l.days, d < 300 else { return nil }
        let t = now.addingTimeInterval(d * 86_400)
        return Calendar.current.isDate(t, inSameDayAs: now) ? "today" : "by " + t.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// Both charts have the same clock and the same margin, so an hour is in the same place in each.
    func charts(_ shown: [Tally], _ done: [Tally.Done], _ clock: ClosedRange<Date>, short: Bool) -> some View {
        let near = at.flatMap { t in shown.min { abs($0.at.timeIntervalSince(t)) < abs($1.at.timeIntervalSince(t)) } }, one = near ?? shown[shown.count - 1]
        let bar = near.flatMap { n in done.last { $0.from <= n.at } }, total = done.reduce(0) { $0 + $1.closed + $1.merged }
        return VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 12) {
                title("Open", near.map { moment($0.at) }) { key("Issues", Look.accent, one.issues); key("Pull requests", Look.live, one.pulls) }
                Chart {
                    if let near { RuleMark(x: .value("Time", near.at)).foregroundStyle(Look.line).lineStyle(StrokeStyle(lineWidth: 1)) }
                    ForEach(shown) { t in LineMark(x: .value("Time", t.at), y: .value("Open", t.issues), series: .value("Kind", "Issues")).foregroundStyle(Look.accent) }
                    ForEach(shown) { t in LineMark(x: .value("Time", t.at), y: .value("Open", t.pulls), series: .value("Kind", "Pull requests")).foregroundStyle(Look.live) }
                    PointMark(x: .value("Time", one.at), y: .value("Open", one.issues)).foregroundStyle(Look.accent).symbolSize(48)
                    PointMark(x: .value("Time", one.at), y: .value("Open", one.pulls)).foregroundStyle(Look.live).symbolSize(48)
                }
                .chartXScale(domain: clock).chartYScale(domain: .automatic(includesZero: true))
                .modifier(Axes(span: span, lines: 4, times: false)).modifier(Pointer(at: $at))
                .frame(minHeight: 80, maxHeight: .infinity)
                .accessibilityLabel("Open issues and pull requests, last \(span.rawValue)")
            }
            VStack(alignment: .leading, spacing: 12) {
                title(span == .day ? "Finished each hour" : "Finished each day", bar.map { moment($0.from) }) { key(bar == nil ? "Total" : "Finished", nil, bar.map { $0.closed + $0.merged } ?? total) }
                Chart(done) { d in
                    BarMark(x: .value("Time", d.from, unit: unit), y: .value("Finished", d.closed + d.merged)).cornerRadius(2)
                        .foregroundStyle(Look.sub.opacity(bar == nil || bar == d ? 0.8 : 0.35))
                }
                .chartXScale(domain: clock).chartYScale(domain: .automatic(includesZero: true))
                .modifier(Axes(span: span, lines: 2, times: true)).modifier(Pointer(at: $at))
                .frame(height: short ? 72 : 104)
                .accessibilityLabel("Finished, last \(span.rawValue)")
            }
        }
    }

    /// A chart's name, the time being pointed at, and the numbers then. Without a pointer they are the numbers now.
    func title<K: View>(_ name: String, _ when: String?, @ViewBuilder _ keys: () -> K) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(name).font(.headline).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let when { Text(when).foregroundColor(Look.sub) }
            keys()
        }.font(.callout.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
    }

    func key(_ name: String, _ colour: Color?, _ n: Int) -> some View {
        HStack(spacing: 4) {
            if let colour { Circle().fill(colour).frame(width: 8, height: 8) }
            Text(name).foregroundColor(Look.sub)
            Text("\(n)").fontWeight(.semibold)
        }.accessibilityElement(children: .combine)
    }

    func moment(_ d: Date) -> String { span == .day ? d.formatted(.dateTime.hour().minute()) : d.formatted(.dateTime.weekday(.abbreviated).day()) }

    struct Axes: ViewModifier {
        let span: Span, lines: Int, times: Bool
        func body(content: Content) -> some View {
            content.chartLegend(.hidden)
                .chartXAxis {
                    AxisMarks(values: span == .day ? .stride(by: .hour, count: 4) : .stride(by: .day)) { _ in
                        if times { AxisValueLabel(format: span == .day ? .dateTime.hour() : .dateTime.weekday(.abbreviated).day(), centered: span == .week, collisionResolution: .greedy).foregroundStyle(Look.sub) }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: lines)) { v in
                        AxisGridLine().foregroundStyle(Look.line.opacity(0.6))
                        AxisValueLabel { if let n = v.as(Int.self) { Text("\(n)").monospacedDigit().foregroundColor(Look.sub).frame(width: 32, alignment: .trailing) } }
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
                    #if os(iOS)
                    .onTapGesture { p in at = at == nil ? chart.value(atX: p.x - g[chart.plotAreaFrame].minX) : nil }   // a second tap goes back to now
                    #endif
                }
            }
        }
    }
}
