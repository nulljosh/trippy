import AppKit
import SwiftUI

// Row hover: a flat surface fill and a pointing hand, no shadow.
struct Hoverable: ViewModifier {
    @State private var on = false
    func body(content: Content) -> some View {
        content
            .background(on ? Theme.surface : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.horizontal, 8)
            .animation(.easeOut(duration: 0.12), value: on)
            .onHover { h in
                on = h
                if h { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
    }
}

extension View {
    func hoverable() -> some View { modifier(Hoverable()) }
}

struct AppIcon: View {
    let app: ASCApp
    let url: URL?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { img in img.resizable().scaledToFit() } placeholder: {
            Theme.surface.overlay(Text(String(app.name.prefix(1))).font(Theme.font(size * 0.45, .semibold)).foregroundStyle(Theme.accent))
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
    }
}

extension View {
    /// A bar the page scrolls under. macOS 26 blurs what passes beneath it; older systems get the see-through bar material and a line.
    @ViewBuilder func topBar(@ViewBuilder _ bar: () -> some View) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) { bar(); Divider().overlay(Theme.line) }.background(.bar)
        }
    }
}
