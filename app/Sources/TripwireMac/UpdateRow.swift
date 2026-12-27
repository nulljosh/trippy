import SwiftUI
import TripwireCore

extension Update {
    /// Puts the new version in place and opens it. Fixes under way are paused first, the same as when you quit.
    func go() { Task { if await install() { Self.reopen(); NSApp.terminate(nil) } } }
}

/// Above Settings in the sidebar, and only there when a newer version is out.
struct UpdateRow: View {
    @ObservedObject var update = Update.shared
    var body: some View {
        if let r = update.ready {
            Button { update.go() } label: {
                HStack(spacing: 8) {
                    if update.step == nil { Image(systemName: "arrow.down.circle.fill").frame(width: 18) } else { ProgressView().controlSize(.small).frame(width: 18) }
                    Text(update.trouble != nil ? "Update failed, try again" : update.step ?? "Update to \(r.version)").lineLimit(1)
                    Spacer(minLength: 0)
                }.foregroundColor(update.trouble == nil ? Look.accent : Look.wait).padding(.horizontal, 16).frame(height: 36).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(update.step != nil).help(update.trouble ?? "Installs it and opens Trippy again")
        }
    }
}

/// The version in Settings, with what there is to do about it.
struct VersionLine: View {
    @ObservedObject var update = Update.shared
    @State private var asked = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Trippy \(appVersion)").textSelection(.enabled)
                if let t = update.trouble ?? update.step { Text(t).font(.callout).foregroundColor(update.trouble == nil ? Look.sub : Look.wait).fixedSize(horizontal: false, vertical: true) }
                else if asked, update.ready == nil { Text("This is the newest version.").font(.callout).foregroundColor(Look.sub) }
            }
            Spacer(minLength: 0)
            if let r = update.ready { Button("Update to \(r.version)") { update.go() }.disabled(update.step != nil) }
            else { Button("Check for Updates") { Task { await update.look(asked: true); asked = update.trouble == nil } } }
        }
    }
}
