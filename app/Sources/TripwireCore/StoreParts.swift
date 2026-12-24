import SwiftUI

public struct StoreIcon: View {
    @ObservedObject var board: Board
    let app: StoreApp, size: CGFloat
    public init(board: Board, app: StoreApp, size: CGFloat) { self.board = board; self.app = app; self.size = size }
    public var body: some View {
        AppPicture(board.icons[app.id], name: app.name, size: size)
    }
}

public struct StageDot: View {
    let s: StoreVersion.Stage
    public init(_ s: StoreVersion.Stage) { self.s = s }
    public static let looks: [StoreVersion.Stage: (String, Color)] = [.rejected: ("xmark.circle.fill", Look.bad), .review: ("clock", Look.wait), .draft: ("circle", Look.sub), .live: ("checkmark.circle.fill", Look.live)]
    public var body: some View { Image(systemName: Self.looks[s]!.0).foregroundColor(Self.looks[s]!.1).font(.callout).frame(width: 18).accessibilityLabel(s.words) }
}
