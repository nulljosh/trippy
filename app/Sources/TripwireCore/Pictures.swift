import CryptoKit
import SwiftUI

#if os(macOS)
public typealias Picture = NSImage
extension Image { init(picture p: Picture) { self.init(nsImage: p) } }
#else
public typealias Picture = UIImage
extension Image { init(picture p: Picture) { self.init(uiImage: p) } }
#endif

/// App icons, downloaded once and then kept on disk, so they are there the moment a list opens, also offline.
@MainActor public final class Pictures {
    public static let shared = Pictures(folder: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Tripwire/icons"))
    private let folder: URL, fetch: @Sendable (URL) async throws -> Data, wait: UInt64
    private var held: [URL: Picture] = [:], going: [URL: Task<Picture?, Never>] = [:]

    init(folder: URL, wait: UInt64 = 1_000_000_000, fetch: @escaping @Sendable (URL) async throws -> Data = { u in
        let (d, r) = try await URLSession.shared.data(from: u)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw Trouble("No picture") }
        return d
    }) { self.folder = folder; self.fetch = fetch; self.wait = wait; try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    func file(_ u: URL) -> URL { folder.appendingPathComponent(SHA256.hash(data: Data(u.absoluteString.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()) }

    /// What is here already, without waiting.
    func have(_ u: URL) -> Picture? {
        if let p = held[u] { return p }
        guard let d = try? Data(contentsOf: file(u)), let p = Picture(data: d) else { return nil }
        held[u] = p; return p
    }

    /// From here, or from the internet with three tries. Two rows that want the same one share a download.
    func get(_ u: URL) async -> Picture? {
        if let p = have(u) { return p }
        if let t = going[u] { return await t.value }
        let t = Task { [fetch, wait] () -> Picture? in
            for n in 0..<3 {
                if n > 0 { try? await Task.sleep(nanoseconds: wait * UInt64(n)) }
                if let d = try? await fetch(u), let p = Picture(data: d) { try? d.write(to: file(u), options: .atomic); return p }   // only a real picture is kept
            }
            return nil
        }
        going[u] = t; let p = await t.value; going[u] = nil; held[u] = p
        return p
    }
}

/// An app's icon, or its first letter until there is one.
public struct AppPicture: View {
    let url: URL?, name: String, size: CGFloat
    @State private var got: (URL, Picture)?
    public init(_ url: URL?, name: String, size: CGFloat) { self.url = url; self.name = name; self.size = size }
    public var body: some View {
        let p = got.flatMap { $0.0 == url ? $0.1 : nil } ?? url.flatMap { Pictures.shared.have($0) }
        Group {
            if let p { Image(picture: p).resizable().scaledToFit() }
            else { Look.raised.overlay(Text(name.prefix(1)).font(.system(size: size * 0.45, weight: .semibold)).foregroundColor(Look.sub)) }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)).accessibilityHidden(true)
        .task(id: url) { if let url, let p = await Pictures.shared.get(url) { got = (url, p) } }
    }
}
