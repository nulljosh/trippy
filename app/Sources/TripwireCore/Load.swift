#if os(macOS)
import Foundation

/// How busy this Mac is, because other people and programs use it too.
public struct Load: Equatable, Sendable {
    public var mine = 0.0, others = 0.0      // 0 to 1 of all its processors: Trippy with its helpers, and everything else
    public var heat = ProcessInfo.ThermalState.nominal
    public var memory = 1                    // macOS's own number: 1 is fine, 2 is short, 4 is nearly out
    public var saving = false                // Low Power Mode
    public init(mine: Double = 0, others: Double = 0, heat: ProcessInfo.ThermalState = .nominal, memory: Int = 1, saving: Bool = false) { self.mine = mine; self.others = others; self.heat = heat; self.memory = memory; self.saving = saving }

    /// How much of the Mac Trippy may use, picked in Settings.
    public enum Share: String, Sendable { case automatic, little, all }
    /// What a sweep may do next, with the reason. The same three steps as the plan's limits.
    public enum Room: Equatable, Sendable {
        case full, one(String?), none(String)
        /// How many fixes that makes, when `want` were asked for.
        public func most(_ want: Int) -> Int { switch self { case .full: want; case .one: min(1, want); case .none: 0 } }
        var tight: Int { switch self { case .full: 0; case .one: 1; case .none: 2 } }
    }

    /// Automatic: one at a time from half of the Mac, nothing new from four fifths. Heat and memory count whatever was picked.
    public func room(_ share: Share = .automatic) -> Room {
        if heat == .critical { return .none("This Mac is too hot.") }
        if memory >= 4 { return .none("This Mac is out of memory.") }
        if share != .all, others >= (share == .little ? 0.5 : 0.8) { return .none("Other programs need this Mac.") }
        if heat == .serious { return .one("This Mac is hot.") }
        if memory >= 2 { return .one("Memory is short.") }
        if saving { return .one("Low Power Mode is on.") }
        if share == .little { return .one(nil) }
        if share == .automatic, others >= 0.5 { return .one("Other programs are busy.") }
        if share == .automatic, mine >= 0.5 { return .one("That is a lot.") }
        return .full
    }
}

/// Goes by the last minute, not the last second. Less room counts at once, more room only after two quiet minutes, so it never goes back and forth.
public struct Pace: Equatable, Sendable {
    public private(set) var load: Load?, room = Load.Room.full
    var share = Load.Share.automatic, quiet: Date?
    static let every: TimeInterval = 15, calm: TimeInterval = 120
    public init() {}

    mutating func take(_ new: Load, now: Date = Date()) {
        var l = new
        if let load { l.mine = load.mine + (new.mine - load.mine) / 4; l.others = load.others + (new.others - load.others) / 4 }
        load = l
        let next = l.room(share)
        if next.tight >= room.tight { room = next; quiet = nil }
        else if now.timeIntervalSince(quiet ?? now) >= Self.calm { room = next; quiet = nil }
        else { quiet = quiet ?? now }
    }
    /// Someone picked something else in Settings, which counts at once.
    mutating func pick(_ s: Load.Share) { guard s != share else { return }; share = s; quiet = nil; room = load?.room(s) ?? .full }
}

/// Notices when the app keeps itself busy with nothing to do, which is a mistake in it and not work.
struct Spin {
    private var since: Date?, told = false
    /// `used` is in processors, so 1 is one of them flat out. True once for each time it happens.
    mutating func hear(_ used: Double, helpers: Bool, now: Date = Date()) -> Bool {
        guard used >= 0.4, !helpers else { since = nil; told = false; return false }
        since = since ?? now
        guard !told, now.timeIntervalSince(since!) >= 60 else { return false }
        told = true; return true
    }
    /// The app's own functions in what macOS's `sample` prints, the ones seen most first.
    static func names(_ sample: String, app: String) -> String {
        var n: [String: Int] = [:]
        for l in sample.split(separator: "\n") {
            guard let end = l.range(of: "  (in \(app))"), let name = l[..<end.lowerBound].firstMatch(of: /\d+ ([^\d\s].*)$/)?.output.1, !name.hasSuffix("main"), !name.hasSuffix("Main.main()"), !name.hasPrefix("outlined") else { continue }
            n[String(name.prefix(90)), default: 0] += 1
        }
        return n.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(5).map(\.key).joined(separator: "; ")
    }
}

/// Reads the numbers. Four short questions to macOS, no other program.
public struct Meter {
    private var was: (at: Date, app: Double, all: Double, busy: Double, whole: Double, model: Double)?
    private static let host = mach_host_self()
    /// Processor time of the app since it started, in seconds.
    public static func spent(_ who: Int32 = RUSAGE_SELF) -> Double {
        var r = rusage(); getrusage(who, &r)
        return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6
    }
    /// The same for the programs it started and the ones those started, as long as they run. macOS counts these in ticks.
    static func helpers(of p: pid_t = getpid()) -> (time: Double, running: Bool) {
        var kids = [pid_t](repeating: 0, count: 256), base = mach_timebase_info(); mach_timebase_info(&base)
        let n = Int(proc_listchildpids(p, &kids, Int32(kids.count * MemoryLayout<pid_t>.size)))
        var time = 0.0
        for k in kids.prefix(max(0, min(n, kids.count))) where k > 0 {
            var r = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(k, RUSAGE_INFO_V2, $0) } }
            if ok == 0 { time += Double(r.ri_user_time + r.ri_system_time + r.ri_child_user_time + r.ri_child_system_time) * Double(base.numer) / Double(base.denom) / 1e9 }
            time += helpers(of: k).time
        }
        return (time, n > 0)
    }
    /// The same for programs by name. A model on this Mac is started through macOS, so it is nobody's child.
    static func named(_ start: String) -> Double {
        var pids = [pid_t](repeating: 0, count: 4096), name = [CChar](repeating: 0, count: 64), base = mach_timebase_info(); mach_timebase_info(&base)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        var time = 0.0
        for p in pids.prefix(max(0, min(n, pids.count))) where p > 0 {
            guard proc_name(p, &name, UInt32(name.count)) > 0, String(cString: name).lowercased().hasPrefix(start) else { continue }
            var r = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(p, RUSAGE_INFO_V2, $0) } }
            if ok == 0 { time += Double(r.ri_user_time + r.ri_system_time) * Double(base.numer) / Double(base.denom) / 1e9 }
        }
        return time
    }
    /// What happened since the last look, and the app's own part of it in processors. Nil the first time.
    mutating func read(now: Date = Date(), model: Bool = false) -> (load: Load, app: Double, helpers: Bool)? {
        var t = host_cpu_load_info(), size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        _ = withUnsafeMutablePointer(to: &t) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { host_statistics(Self.host, HOST_CPU_LOAD_INFO, $0, &size) } }
        let kids = Self.helpers(), app = Self.spent(), all = app + Self.spent(RUSAGE_CHILDREN) + kids.time   // the ones that ended are counted by macOS
        let busy = Double(t.cpu_ticks.0) + Double(t.cpu_ticks.1) + Double(t.cpu_ticks.3), whole = busy + Double(t.cpu_ticks.2)
        let local = model ? Self.named("ollama") : 0
        defer { was = (now, app, all, busy, whole, local) }
        guard let w = was, whole > w.whole, busy >= w.busy, case let s = now.timeIntervalSince(w.at), s > 0 else { return nil }
        let mine = min(1, (max(0, all - w.all) + (w.model > 0 ? max(0, local - w.model) : 0)) / s / Double(ProcessInfo.processInfo.activeProcessorCount))
        var memory: Int32 = 1, bytes = MemoryLayout<Int32>.size; sysctlbyname("kern.memorystatus_vm_pressure_level", &memory, &bytes, nil, 0)
        return (Load(mine: mine, others: max(0, (busy - w.busy) / (whole - w.whole) - mine), heat: ProcessInfo.processInfo.thermalState, memory: Int(memory), saving: ProcessInfo.processInfo.isLowPowerModeEnabled), max(0, app - w.app) / s, kids.running)
    }
}

/// Watches the Mac while the app runs. Settings shows what it finds and a sweep goes by it.
@MainActor public final class MacWatch: ObservableObject {
    @Published public internal(set) var pace = Pace()
    private var going = false
    /// True when the model runs on this Mac, so what it uses is Trippy's own and not someone else's.
    public var localModel: () -> Bool = { false }
    public func pick(_ s: String) { pace.pick(.init(rawValue: s) ?? .automatic) }

    /// Never waits for the window: a window that is stuck is one of the things it looks for.
    public func start(_ share: String) {
        pick(share)
        guard !going else { return }
        going = true
        Task.detached(priority: .utility) { [weak self] in
            var meter = Meter(), spin = Spin()
            _ = meter.read(); try? await Task.sleep(nanoseconds: 1_000_000_000)   // the first numbers after a second, not after fifteen
            while self != nil {
                let model = await MainActor.run { [weak self] in self?.localModel() ?? false }
                if let r = meter.read(model: model) {
                    Task { @MainActor [weak self] in self?.pace.take(r.load) }
                    if spin.hear(r.app, helpers: r.helpers) { await Self.tell(r.app) }
                }
                try? await Task.sleep(nanoseconds: UInt64(Pace.every * 1e9))
            }
        }
    }
    /// One line in the Mac's log with what the app was drawing or working out.
    nonisolated static func tell(_ used: Double) async {
        let r = try? await Shell.run("/usr/bin/sample", ["\(getpid())", "1", "-file", "/dev/stdout"], timeout: 30)
        NSLog("Trippy is busy with nothing to do: %d%% of a processor for a minute. In: %@", Int(used * 100), Spin.names(r?.out ?? "", app: ProcessInfo.processInfo.processName))
    }

    /// For Settings: what it uses now, and what that does to the work.
    public var words: String? {
        guard let l = pace.load else { return nil }
        let now = "Using \(Int((l.mine * 100).rounded()))% of it now."
        switch pace.room {
        case .full, .one(nil): return now
        case .one(let why?): return "\(now) \(why) One fix at a time."
        case .none(let why): return "\(now) \(why) Fixes wait."
        }
    }
}
#endif
