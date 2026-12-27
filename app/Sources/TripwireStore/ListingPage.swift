import AppKit
import SwiftUI
import TripwireCore
import UniformTypeIdentifiers

/// The store page as people see it, and every word and picture on it can be changed where it stands. One Save sends the lot.
struct ListingPage: View {
    @ObservedObject var board: Board
    let app: StoreApp, engine: Engine
    @StateObject private var book = ListingBook()
    @State private var asking = false
    @State private var adding = false
    @State private var over = false
    @State private var improving = false
    @State private var pending: PendingCommand?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                pickers
                if let t = book.trouble { Label(t, systemImage: "exclamationmark.circle").foregroundColor(Look.bad).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                if book.words[book.language] != nil { pictures; fields }
                else if book.doing != nil { ProgressView("Reading the store page").frame(maxWidth: .infinity).padding(48) }
            }.frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading).padding(24)
        }
        .overlay { if over { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Look.accent, lineWidth: 3).padding(8).allowsHitTesting(false) } }
        .onDrop(of: [.fileURL], isTargeted: $over) { drop($0) }
        .safeAreaInset(edge: .bottom, spacing: 0) { if !book.touched.isEmpty { bar } }
        .task(id: app.id) { if board.isSample { book.sample(app) } else if let v = app.latest.first(where: \.editable) ?? app.latest.first { await book.load(app, v) } }
        .task(id: book.language + (book.version?.id ?? "") + "\(book.words.count)") { if !board.isSample { await book.loadPictures() } }
        .confirmationDialog("Save this to App Store Connect?", isPresented: $asking, titleVisibility: .visible) {
            Button("Save") { Task { await book.save() } }
        } message: { Text(book.changes.joined(separator: "\n") + "\n\nNothing goes to Apple's reviewers until you submit the version.") }
        .sheet(isPresented: $adding) { if let v = book.version { AddLanguage(version: v.id, have: Set(book.languages)) { adding = false; Task { await book.load(app, v) } } } }
        .commands($pending) { if let v = book.version { await book.load(app, v) } }
    }

    // MARK: which version, which language

    var pickers: some View {
        HStack(spacing: 8) {
            Picker("Language", selection: $book.language) { ForEach(book.languages, id: \.self) { Text(ListingBook.title($0)).tag($0) } }.labelsHidden().fixedSize().accessibilityLabel("Language")
            if app.latest.count > 1 {
                Picker("Version", selection: Binding(get: { book.version }, set: { v in if let v { Task { await book.load(app, v) } } })) {
                    ForEach(app.latest) { v in Text("\(v.device) \(v.number)").tag(Optional(v)) }
                }.labelsHidden().fixedSize().disabled(!book.touched.isEmpty).help(book.touched.isEmpty ? "Version" : "Save or undo first").accessibilityLabel("Version")
            }
            if let v = book.version, !v.editable { Text(v.stage == .live ? "\(v.number) is out. Most words wait for the next version." : "Apple is looking at \(v.number).").font(.callout).foregroundColor(Look.sub).lineLimit(2) }
            Spacer(minLength: 0)
            Menu {
                Button("Add Language...") { adding = true }.disabled(book.version?.editable != true)
                Divider()
                Button("Save a Copy of the Words...") { export() }
                Button("Read Words from a Folder...") { bring() }.disabled(book.version?.editable != true)
            } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More").accessibilityLabel("More")
        }.disabled(book.doing != nil)
    }

    // MARK: pictures

    @ViewBuilder var pictures: some View {
        let rows = book.rows[book.language], can = book.version?.editable == true
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Pictures").font(.title3.weight(.semibold))
                Spacer(minLength: 8)
                if can { Button("Add Pictures") { choose() }.buttonStyle(QuietButton(height: 28)) }
            }
            if let rows {
                ForEach(rows.filter { !$0.shots.isEmpty }) { row($0, can) }
                if can {
                    Text(rows.allSatisfy(\.shots.isEmpty) ? "Drop screenshots here. Each one finds its own screen size." : "Drop screenshots anywhere on this page. Drag one onto another to change the order.").font(.callout).foregroundColor(Look.sub)
                } else if rows.allSatisfy(\.shots.isEmpty) { Text("No pictures in this language, so the store shows the main language's.").foregroundColor(Look.sub) }
            } else { ProgressView().frame(maxWidth: .infinity).frame(height: 240) }
        }
    }

    func row(_ r: ShotRow, _ can: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(Shelf.name(r.type))  \(r.shots.count) of \(ShotRow.room)").font(.callout.monospacedDigit()).foregroundColor(Look.sub)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(r.shots.enumerated()), id: \.element.id) { n, s in
                        ShotCard(shot: s, type: r.type, number: n + 1, remove: can ? { withAnimation(.easeOut(duration: 0.15)) { book.remove(s) } } : nil)
                            .onDrag { NSItemProvider(object: s.id as NSString) }
                            .onDrop(of: [.fileURL, .plainText], isTargeted: nil) { drop($0, onto: can ? s : nil) }
                            .contextMenu {
                                if can {
                                    Button("Move Left") { swap(r, n, n - 1) }.disabled(n == 0)
                                    Button("Move Right") { swap(r, n, n + 1) }.disabled(n == r.shots.count - 1)
                                    Divider(); Button("Remove") { book.remove(s) }
                                }
                            }
                    }
                }
            }
        }
    }
    func swap(_ r: ShotRow, _ a: Int, _ b: Int) { withAnimation(.easeOut(duration: 0.15)) { book.move(r.shots[a].id, onto: r.shots[b].id) } }

    /// Files from the Finder are new pictures. One of our own is being put in a new place.
    func drop(_ all: [NSItemProvider], onto: Shot? = nil) -> Bool {
        let files = all.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        if !files.isEmpty {
            Task { @MainActor in
                var urls: [URL] = []
                for f in files { if let u = await withCheckedContinuation({ (c: CheckedContinuation<URL?, Never>) in _ = f.loadObject(ofClass: URL.self) { u, _ in c.resume(returning: u) } }) { urls.append(u) } }
                book.drop(urls)
            }
            return true
        }
        guard let onto, let one = all.first else { return false }
        _ = one.loadObject(ofClass: NSString.self) { s, _ in
            guard let id = s as? String else { return }
            Task { @MainActor in withAnimation(.easeOut(duration: 0.15)) { book.move(id, onto: onto.id) } }
        }
        return true
    }
    func choose() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.allowedContentTypes = [.png, .jpeg]; p.prompt = "Add"
        if p.runModal() == .OK { book.drop(p.urls) }
    }

    // MARK: words

    var fields: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Words").font(.title3.weight(.semibold))
            ForEach(ListingWords.fields) { field($0) }
        }
    }

    func field(_ f: ListingWords.Field) -> some View {
        let text = Binding(get: { book.words[book.language]?[keyPath: f.path] ?? "" }, set: { book.words[book.language]?[keyPath: f.path] = $0 })
        let can = book.editable(f), s = text.wrappedValue, changed = s != book.saved[book.language]?[keyPath: f.path]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(f.title).fontWeight(.medium)
                if changed { Circle().fill(Look.accent).frame(width: 6, height: 6).accessibilityLabel("Changed") }
                Spacer(minLength: 8)
                if f.flag == "--keywords", can { Button(improving ? "Thinking" : "Improve") { Task { await improve() } }.buttonStyle(.plain).foregroundColor(Look.accent).disabled(improving) }
                if let r = f.room { Text("\(s.count) of \(r)").font(.caption.monospacedDigit()).foregroundColor(s.count > r ? Look.bad : Look.sub) }
            }
            if can {
                Text(s.isEmpty ? " " : s + (s.hasSuffix("\n") ? " " : "")).hidden().frame(maxWidth: .infinity, alignment: .leading)   // the field is as tall as its words
                    .overlay(alignment: .topLeading) { TextField(f.title, text: text, prompt: Text("Empty"), axis: .vertical).textFieldStyle(.plain).labelsHidden().accessibilityLabel(f.title) }
                    .padding(12).background(Look.surface, in: RoundedRectangle(cornerRadius: Look.corner, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Look.corner, style: .continuous).strokeBorder(changed ? Look.accent : Look.line))
            } else { Text(s.isEmpty ? "Empty" : s).foregroundColor(s.isEmpty ? Look.sub : Look.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
        }
    }

    func improve() async {
        let l = book.language
        guard let id = book.ids[l]?.version, let w = book.words[l] else { return }
        improving = true; defer { improving = false }
        do { let new = try await engine.improve(SearchWords(id: id, locale: l, name: w.name, subtitle: w.subtitle, about: w.about, field: w.keywords)); if book.words[l] != nil { book.words[l]?.keywords = new } }
        catch { book.trouble = error.localizedDescription }
    }

    // MARK: saving

    var bar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let d = book.doing { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(d) } }
                else if let p = book.problems.first { Text(p).foregroundColor(Look.bad) }
                else { Text(book.changes.joined(separator: ". ")).lineLimit(2) }
            }
            Spacer(minLength: 8)
            Button("Undo") { book.undo() }.buttonStyle(QuietButton())
            Button("Save") { asking = true }.buttonStyle(MainButton()).disabled(!book.problems.isEmpty).keyboardShortcut("s")
        }.disabled(book.doing != nil).padding(.horizontal, 24).padding(.vertical, 12).background(Look.bg).overlay(alignment: .top) { Rectangle().fill(Look.line).frame(height: 1) }
    }

    func export() {
        guard let v = book.version, let dir = pickFolder("Save Here") else { return }
        Task { do { _ = try await ASC.run(["localizations", "download", "--version", v.id, "--path", dir.path]); NSWorkspace.shared.open(dir) } catch { book.trouble = error.localizedDescription } }
    }
    /// Checked first, asked about second, sent last.
    func bring() {
        guard let v = book.version, let dir = pickFolder("Read") else { return }
        let args = ["localizations", "upload", "--version", v.id, "--path", dir.path]
        Task { do { _ = try await ASC.run(args + ["--dry-run"]); pending = PendingCommand(title: "Upload Words", args: args) } catch { book.trouble = error.localizedDescription } }
    }
}

/// One screenshot, in the shape of its screen.
struct ShotCard: View {
    let shot: Shot, type: String, number: Int, remove: (() -> Void)?
    @State private var got: NSImage?
    @State private var over = false
    static let height: CGFloat = 280

    var body: some View {
        let url = shot.file ?? shot.asset?.thumb(height: Self.height)
        let p = got ?? shot.file.flatMap { NSImage(contentsOf: $0) } ?? url.flatMap { Pictures.shared.have($0) }
        Group {
            if let p { Image(nsImage: p).resizable().scaledToFit() }
            else { Look.raised.aspectRatio(shape, contentMode: .fit).overlay(Text("\(number)").font(.title2.weight(.semibold)).foregroundColor(Look.sub)) }
        }
        .frame(height: type == "DESKTOP" || type.hasPrefix("APPLE") ? 200 : Self.height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(shot.file == nil ? Look.line : Look.accent, lineWidth: shot.file == nil ? 1 : 2))
        .overlay(alignment: .topTrailing) {
            if let remove, over { Button(action: remove) { Image(systemName: "xmark.circle.fill").font(.title2).symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.65)) }.buttonStyle(.plain).padding(8).help("Remove").accessibilityLabel("Remove") }
        }
        .onHover { over = $0 }.help(shot.name).accessibilityLabel("Picture \(number), \(shot.name)")
        .task(id: url) { if shot.file == nil, let url { got = await Pictures.shared.get(url) } }
    }
    var shape: CGFloat { let s = Shelf.sizes.first { $0.type == type }?.fits.first ?? (9, 19); return CGFloat(s.0) / CGFloat(s.1) }
}

/// Languages the App Store takes, minus the ones already there.
struct AddLanguage: View {
    let version: String, have: Set<String>, close: () -> Void
    static let all = ["ar-SA", "ca", "cs", "da", "de-DE", "el", "en-AU", "en-CA", "en-GB", "en-US", "es-ES", "es-MX", "fi", "fr-CA", "fr-FR", "he", "hi", "hr", "hu", "id", "it", "ja", "ko", "ms", "nl-NL", "no", "pl", "pt-BR", "pt-PT", "ro", "ru", "sk", "sv", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant"]
    @State private var pick = ""
    @State private var busy = false
    @State private var trouble: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add a Language").font(.title3.weight(.semibold))
            Picker("Language", selection: $pick) { ForEach(Self.all.filter { !have.contains($0) }.sorted { ListingBook.title($0) < ListingBook.title($1) }, id: \.self) { Text(ListingBook.title($0)).tag($0) } }.labelsHidden()
            if let trouble { Text(trouble).foregroundColor(Look.bad).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel", action: close).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button("Add") { Task { busy = true; defer { busy = false }; do { _ = try await ASC.run(["localizations", "create", "--version", version, "--locale", pick]); close() } catch { trouble = error.localizedDescription } } }
                    .buttonStyle(MainButton()).disabled(pick.isEmpty || busy).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 360).foregroundColor(Look.text).background(Look.bg)
    }
}
