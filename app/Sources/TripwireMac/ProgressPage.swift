import Charts
import SwiftUI
import TripwireCore

extension Tally.Pile {
    var filter: Filter { switch self { case .issues: .all; case .pulls: .pulls; case .tests: .tests; case .apps: .apps } }
    var icon: String { switch self { case .issues: "smallcircle.filled.circle"; case .pulls: "arrow.triangle.pull"; case .tests: "checkmark.seal"; case .apps: "bag" } }
    var name: String { self == .tests ? "Failing projects" : self == .apps ? "Apps not live" : filter.title }
    /// One colour each, on every chart. Checked for colour blindness on both backgrounds.
    var colour: Color { switch self { case .issues: Look.accent; case .pulls: Look.live; case .tests: Look.merged; case .apps: Color(light: 0x9A6700, dark: 0xBB8009) } }
}

/// What is left, pile by pile, and how long each one takes.
struct ProgressList: View {
    @ObservedObject var board: Board
    @Binding var filter: Filter
    var body: some View {
        let left = board.left, all = left.map(\.count).reduce(0, +)
        VStack(spacing: 0) {
            ListHead("Progress", all == 0 ? "Everything is done" : "\(all) to go") { EmptyView() }
            ScrollView {
                VStack(spacing: 2) { ForEach(left) { row($0) } }.padding(.horizontal, 8).padding(.bottom, 16)
            }
        }
        .task { while !Task.isCancelled { await board.tally(olderThan: 60); try? await Task.sleep(nanoseconds: 60_000_000_000) } }
    }

    func row(_ l: Left) -> some View {
        Button { filter = l.pile.filter } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: l.pile.icon).foregroundColor(l.pile.colour).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.pile.name).fontWeight(.semibold)
                    Text(l.note).font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text("\(l.count)").font(.title3.weight(.semibold).monospacedDigit())
            }.padding(8).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundColor(Look.text).help("Open \(l.pile.filter.title)")
    }
}

/// The same over time. It takes plain values, so it is only drawn again when a count changes and not on every step of a fix.
struct ProgressPage: View, Equatable {
    enum Span: String, CaseIterable { case day = "24 hours", week = "8 days" }
    let tallies: [Tally], outlook: String
    @State var span: Span = .day
    @State private var at: Date?   // under the pointer
    static func == (a: Self, b: Self) -> Bool { a.tallies == b.tallies && a.outlook == b.outlook }

    var now: Date { tallies.last?.at ?? Date() }
    var since: Date { now.addingTimeInterval(span == .day ? -86_400 : -8 * 86_400) }
    var shown: [Tally] { tallies.filter { $0.at >= since } }

    var body: some View {
        let shown = shown, late = shown.filter { $0.tests != nil && $0.apps != nil }
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(outlook).font(.title2.weight(.bold))
                        Text("At the pace of the last 24 hours, new work included").font(.callout).foregroundColor(Look.sub)
                    }
                    Spacer(minLength: 16)
                    Picker("Show", selection: $span) { ForEach(Span.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                if shown.count > 1 {
                    lines("Open", [.issues, .pulls], shown, tall: 220)
                    finished
                    // Kept since Trippy began counting them. Two dots are not a line yet.
                    if let a = late.first, let b = late.last, b.at.timeIntervalSince(a.at) > 1800 { lines("Tests and App Store", [.tests, .apps], late, tall: 120) }
                } else {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Counting what was open before").foregroundColor(Look.sub) }
                }
            }.frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading).padding(24)
        }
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

    func lines(_ title: String, _ piles: [Tally.Pile], _ all: [Tally], tall: CGFloat) -> some View {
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
            .frame(height: tall)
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
                .frame(height: 140)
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
