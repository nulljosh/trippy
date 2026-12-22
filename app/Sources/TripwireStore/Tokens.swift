import SwiftUI
import TripwireCore

/// The names the App Store pages use for Trippy's own colours and type.
enum Theme {
    static let bg = Look.bg, surface = Look.surface, line = Look.line, text = Look.text, muted = Look.sub, accent = Look.accent
    static let live = Look.live, pending = Look.wait, bad = Look.bad, idle = Look.sub

    // System type only (SF Pro), like every app in the fleet.
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    /// Big titles: the same face, bold. One family everywhere.
    static func display(_ size: CGFloat, medium: Bool = false) -> Font {
        font(size, medium ? .semibold : .bold)
    }

    static func stateColor(_ state: String?) -> Color {
        guard let s = state else { return idle }
        if s.contains("REJECT") || s == "INVALID_BINARY" { return bad }
        if s.hasPrefix("READY_FOR") || s == "ACCEPTED" { return live }
        if s.contains("REVIEW") || s.hasPrefix("PENDING") || s.hasPrefix("PROCESSING") { return pending }
        return idle
    }

    /// Apple's state codes in plain words: WAITING_FOR_REVIEW reads "Waiting for review", a VALID build "Ready".
    static func words(_ state: String) -> String {
        if state == "VALID" { return "Ready" }
        let s = state.lowercased().replacingOccurrences(of: "_", with: " ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    static func platform(_ p: String) -> String {
        ["IOS": "iOS", "MAC_OS": "macOS", "TV_OS": "tvOS", "VISION_OS": "visionOS"][p] ?? p
    }
}
