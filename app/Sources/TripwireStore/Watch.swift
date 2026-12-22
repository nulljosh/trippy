import SwiftUI
import UserNotifications

// Trippy 3.0: the fleet from the menu bar, a notification when an app's review state changes, and Shortcuts.

enum Watch {
    /// "appId|platform" to state, for every version the list knows.
    @MainActor static func snapshot(_ store: Store) -> [String: String] {
        var out: [String: String] = [:]
        for (id, vs) in store.versions { for v in vs { out["\(id)|\(v.platform)"] = v.state } }
        return out
    }

    struct Change: Equatable { let key: String, from: String, to: String }

    /// Only real moves count: a version that appears for the first time is not a change.
    static func changes(from old: [String: String], to new: [String: String]) -> [Change] {
        new.compactMap { k, s in old[k].flatMap { $0 != s ? Change(key: k, from: $0, to: s) : nil } }.sorted { $0.key < $1.key }
    }

    static func words(_ state: String) -> String {
        state.lowercased().replacingOccurrences(of: "_", with: " ")
    }

    /// Called after every load. The first load only records; later loads notify on what moved.
    @MainActor static func check(_ store: Store) {
        let now = snapshot(store), d = UserDefaults.standard
        defer { d.set(now, forKey: "lastStates") }
        guard let old = d.dictionary(forKey: "lastStates") as? [String: String], d.bool(forKey: "notifyReview") else { return }
        for c in changes(from: old, to: now) {
            let parts = c.key.split(separator: "|").map(String.init)
            let id = parts.first ?? "", platform = parts.last ?? ""
            let name = store.apps.first(where: { $0.id == id })?.name ?? "An app"
            let n = UNMutableNotificationContent()
            n.title = "\(name) on \(Theme.platform(platform))"
            n.body = "\(words(c.from).capitalized) to \(words(c.to))."
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: c.key + c.to, content: n, trigger: nil))
        }
    }

    /// Reload every 15 minutes while Trippy runs, so the menu bar and notifications stay current without a click.
    /// ponytail: a plain timer loop; App Store Connect webhooks replace it when Trippy has a server to receive them.
    static func poll(_ store: Store) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(900))
            await store.load()
        }
    }
}
