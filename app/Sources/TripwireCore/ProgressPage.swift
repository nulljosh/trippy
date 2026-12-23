import Charts
import SwiftUI

extension Tally.Pile {
    var icon: String { switch self { case .issues: "smallcircle.filled.circle"; case .pulls: "arrow.triangle.pull"; case .tests: "checkmark.seal"; case .apps: "bag" } }
    var name: String { switch self { case .issues: "Issues"; case .pulls: "Pull requests"; case .tests: "Failing projects"; case .apps: "Apps not live" } }
    /// One colour each, on every chart. Checked for colour blindness on both backgrounds.
    var colour: Color { switch self { case .issues: Look.accent; case .pulls: Look.live; case .tests: Look.merged; case .apps: Color(light: 0x9A6700, dark: 0xBB8009) } }
}

/// What is left, how long it takes, and the same over time. One page as wide as the window, and the charts take whatever height there is.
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

    public var body: some View {
        let shown = shown, late = shown.filter { $0.tests != nil && $0.apps != nil }, outlook = Board.outlook(left)
        // Kept since Trippy began counting them. Two dots are not a line yet.
        let more = late.count > 1 && late[late.count - 1].at.timeIntervalSince(late[0].at) > 1800
        GeometryReader { window in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(outlook.0).font(.title.weight(.bold))
                            if !outlook.1.isEmpty { Text(outlook.1).font(.callout).foregroundColor(Look.sub) }
                        }
                        Spacer(minLength: 16)
                        Picker("Show", selection: $span) { ForEach(Span.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: wide(window) ? 4 : 2), spacing: 12) { ForEach(left) { tile($0) } }
                    if shown.count > 1 {
                        lines("Open", [.issues, .pulls], shown)
                        finished
                        if more { lines("Tests and App Store", [.tests, .apps], late) }
                    } else {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Counting what was open before").foregroundColor(Look.sub) }
                        Spacer(minLength: 0)
                    }
                }
                .padding(24).padding(.top, under ? 20 : 0)
                .frame(height: max(window.size.height, (wide(window) ? 260 : 380) + (more ? 3 : 2) * 210))
            }
        }
    }
    func wide(_ g: GeometryProxy) -> Bool { g.size.width > 860 }

    /// One pile. Pressing it opens its page.
    func tile(_ l: Left) -> some View {
        Button { open(l.pile) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) { Image(systemName: l.pile.icon).foregroundColor(l.pile.colour); Text(l.pile.name).foregroundColor(Look.sub) }.font(.callout)
                Text("\(l.count)").font(.system(size: 28, weight: .bold)).monospacedDigit()
                Text(l.note).font(.callout).foregroundColor(Look.sub).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Look.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundColor(Look.text).help("Open \(l.pile.name)")
    }

    /// The name of a chart, and beside it what each colour is and what it says under the pointer, or now.
    func head(_ title: String, _ keys: [(String, Color, Int)], _ when: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title).font(.headline)
            Spacer(minLength: 8)
            if let when { Text(when).foregroundColor(Look.sub) }
            ForEach(keys, id: \.0) { name, colour, n in
                HStack(spacing: 6) { Circle().fill(colour).frame(width: 8, height: 8); Text(name).foregroundColor(Look.sub); Text("\(n)").fontWeight(.semibold) }
            }
        }.font(.callout.monospacedDigit()).lineLimit(1)
    }

    func lines(_ title: String, _ piles: [Tally.Pile], _ all: [Tally]) -> some View {
        let near = at.flatMap { t in all.min { abs($0.at.timeIntervalSince(t)) < abs($1.at.timeIntervalSince(t)) } }, one = near ?? all.last!
        return VStack(alignment: .leading, spacing: 12) {
            head(title, piles.map { ($0.name, $0.colour, one[$0] ?? 0) }, near.map { moment($0.at) })
            Chart {
                ForEach(piles, id: \.self) { p in
                    ForEach(all) { t in
                        LineMark(x: .value("Time", t.at), y: .value("Open", t[p] ?? 0), series: .value("Pile", p.name))
                            .foregroundStyle(p.colour).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }
                    PointMark(x: .value("Time", one.at), y: .value("Open", one[p] ?? 0)).foregroundStyle(p.colour).symbolSize(64)
                }
                if let near { RuleMark(x: .value("Time", near.at)).foregroundStyle(Look.line).lineStyle(StrokeStyle(lineWidth: 1)) }
            }
            .chartXScale(domain: since...now).chartYScale(domain: .automatic(includesZero: true)).modifier(Axes(span: span)).modifier(Pointer(at: $at))
            .frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder var finished: some View {
        let unit: Calendar.Component = span == .day ? .hour : .day, step = span == .day ? 3600.0 : 86_400
        let all = Tally.finished(tallies, by: unit, count: span == .day ? 24 : 8, now: now)
        if !all.isEmpty {
            let one = at.flatMap { t in all.first { $0.from <= t && t < $0.to } }
            VStack(alignment: .leading, spacing: 12) {
                head("Finished", [("Issues closed", Tally.Pile.issues.colour, one?.closed ?? all.map(\.closed).reduce(0, +)), ("Pull requests merged", Tally.Pile.pulls.colour, one?.merged ?? all.map(\.merged).reduce(0, +))], one.map { moment($0.from) })
                Chart(all) { d in
                    // Two thin bars side by side, with the page showing between them.
                    ForEach([(0.12, d.closed, Tally.Pile.issues, "Issues closed"), (0.52, d.merged, .pulls, "Pull requests merged")], id: \.3) { from, n, pile, name in
                        RectangleMark(xStart: .value("From", d.from.addingTimeInterval(step * from)), xEnd: .value("To", d.from.addingTimeInterval(step * (from + 0.36))), yStart: .value(name, 0), yEnd: .value(name, n))
                            .foregroundStyle(pile.colour).opacity(one == nil || one == d ? 1 : 0.4).cornerRadius(2)
                            .accessibilityLabel("\(name), \(moment(d.from))").accessibilityValue("\(n)")
                    }
                }
                .chartXScale(domain: all[0].from...all[all.count - 1].to).modifier(Axes(span: span)).modifier(Pointer(at: $at))
                .frame(maxHeight: .infinity)
            }
        }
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
