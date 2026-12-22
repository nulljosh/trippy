import TripwireCore
import SwiftUI

@MainActor final class Store: ObservableObject {
    /// One store for the window, the menu bar and Shortcuts, so they never disagree.
    static let shared = Store()
    @Published var apps: [ASCApp] = []
    @Published var versions: [String: [PlatformVersion]] = [:]
    @Published var icons: [String: URL] = [:]
    @Published var error: String?
    @Published var loading = false

    private func took(_ id: String, _ v: [PlatformVersion], _ i: URL?) { versions[id] = v; icons[id] = i }

    /// The board has read all of this already.
    func take(_ all: [StoreApp], icons: [String: URL]) {
        apps = all.map { ASCApp(id: $0.id, name: $0.name, bundleId: $0.bundle) }
        versions = Dictionary(uniqueKeysWithValues: all.map { a in (a.id, a.latest.map { PlatformVersion(platform: $0.platform, version: $0.number, state: $0.state) }) })
        self.icons = icons
    }

    func load() async {
        loading = true; error = nil
        defer { loading = false }
        do { apps = try await ASC.apps() } catch { self.error = error.localizedDescription; return }
        // ponytail: 4 asc processes at a time; 60 at once made some calls fail. Raise if asc gets faster.
        let all = apps
        await withTaskGroup(of: Void.self) { g in
            var queue = all[...]
            func next() {
                guard let app = queue.popFirst() else { return }
                g.addTask { [self] in
                    let v = try? await ASC.versions(app.id)
                    var i = await ASC.icon(bundleId: app.bundleId)
                    if i == nil { i = await ASC.buildIcon(app.id) }
                    await took(app.id, v ?? [], i)
                }
            }
            for _ in 0..<4 { next() }
            while await g.next() != nil { next() }
        }
        Watch.check(self)
    }
}
