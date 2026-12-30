import SwiftUI

@main
struct TrippyWatchApp: App {
    var body: some Scene {
        WindowGroup {
            GlanceView(title: "Trippy", empty: "Open Trippy on your iPhone to see your issues here.", tint: .orange)
        }
    }
}
