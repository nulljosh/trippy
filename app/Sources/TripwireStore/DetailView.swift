import SwiftUI


struct ItemList: View {
    let args: [String]
    let title: [String], sub: [String]
    let state: String?
    @State private var items: [Item]?
    @State private var error: String?

    var body: some View {
        Group {
            if let error { Text(error).foregroundStyle(Theme.bad).padding().textSelection(.enabled) }
            else if let items {
                if items.isEmpty { Text("Nothing here yet.").foregroundStyle(Theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(items) { row($0) }
                        }
                    }
                }
            } else { ProgressView().frame(maxHeight: .infinity) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .task(id: args) {
            items = nil; error = nil
            do { items = try await ASC.items(args) } catch { self.error = error.localizedDescription }
        }
    }

    func row(_ i: Item) -> some View {
        HStack(spacing: 8) {
            if let state { Circle().fill(Theme.stateColor(i.text(state))).frame(width: 8, height: 8) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title.compactMap(i.text).joined(separator: " · ").ifEmpty(i.id)).font(Theme.font(13, .semibold))
                Text(sub.compactMap(i.text).joined(separator: " · ")).font(Theme.font(11)).foregroundStyle(Theme.muted).lineLimit(2)
            }
            Spacer()
        }
        .padding(.horizontal, 8).padding(.vertical, 10)
        .contentShape(Rectangle())
        .hoverable()
    }
}

extension String {
    func ifEmpty(_ s: String) -> String { isEmpty ? s : self }
}
