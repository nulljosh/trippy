import SwiftUI

/// Light, dark, or whatever the device is set to.
public enum Appearance: String, CaseIterable, Identifiable, Sendable {
    case automatic, light, dark
    public static let key = "appearance"
    public var id: String { rawValue }
    public var name: String { rawValue.capitalized }
    /// What was picked in Settings. Anything unknown follows the device.
    public static func saved(_ d: UserDefaults = .standard) -> Appearance { d.string(forKey: key).flatMap(Appearance.init) ?? .automatic }

    /// Changes every window at once, open sheets and the menu bar panel too, which `preferredColorScheme` leaves behind when going back to automatic.
    @MainActor public func apply() {
        #if canImport(AppKit)
        NSApplication.shared.appearance = switch self { case .automatic: nil; case .light: NSAppearance(named: .aqua); case .dark: NSAppearance(named: .darkAqua) }
        #else
        let style: UIUserInterfaceStyle = switch self { case .automatic: .unspecified; case .light: .light; case .dark: .dark }
        for case let s as UIWindowScene in UIApplication.shared.connectedScenes { for w in s.windows { w.overrideUserInterfaceStyle = style } }
        #endif
    }
}

/// The same three choices on the Mac and the iPhone.
public struct AppearancePicker: View {
    @AppStorage(Appearance.key) private var look = Appearance.automatic
    public init() {}
    public var body: some View {
        Picker("Appearance", selection: $look) { ForEach(Appearance.allCases) { Text($0.name).tag($0) } }
            .pickerStyle(.segmented)
            .onChange(of: look) { $0.apply() }
    }
}
