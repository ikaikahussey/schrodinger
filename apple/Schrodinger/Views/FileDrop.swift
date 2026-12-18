import SwiftUI
import SwiftData
import UniformTypeIdentifiers

// Dragging things onto the app to attach them: files from Finder, the Files app or another app (side by side on
// iPad), photos, and web links. Drop on an item's row and it goes on that item. Drop anywhere else on the outline
// and it goes on the zoomed item, or, with nothing zoomed, each thing becomes a quick note with it attached (as a
// file from the share sheet does).

/// One thing dropped on the app, as read off the drag. Sendable, so it can come back from the drag's own thread.
enum DroppedItem: Sendable, Equatable {
    case file(name: String, data: Data)
    /// A picture dragged as an image (from Photos, a web page), not as a file. Downscaled when stored.
    case photo(Data)
    case link(String)
    case problem(String)
}

enum DropImport {
    /// What a drop target takes.
    static let types: [UTType] = [.fileURL, .url, .image, .data]

    /// Reads each dragged thing off its provider and hands what was read to `done`, on the main actor, once per
    /// provider. Returns false when none of them is something the app takes.
    @MainActor
    static func load(_ providers: [NSItemProvider], each done: @escaping @MainActor @Sendable (DroppedItem) -> Void) -> Bool {
        var started = false
        for p in providers {
            let deliver: @Sendable (DroppedItem) -> Void = { item in Task { @MainActor in done(item) } }
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) || p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                started = true
                _ = p.loadObject(ofClass: URL.self) { url, error in
                    guard let url else { deliver(.problem(error?.localizedDescription ?? "The dropped item could not be read.")); return }
                    deliver(read(url))
                }
            } else if p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                started = true
                _ = p.loadDataRepresentation(for: .image) { data, error in
                    guard let data else { deliver(.problem(error?.localizedDescription ?? "The dropped picture could not be read.")); return }
                    deliver(.photo(data))
                }
            } else if let type = p.registeredContentTypes.first(where: { $0.conforms(to: .data) }) {
                started = true
                let suggested = p.suggestedName
                let ext = type.preferredFilenameExtension
                _ = p.loadFileRepresentation(for: type, openInPlace: false) { url, _, error in
                    // The copy is only there during this call: read it now.
                    guard let url else { deliver(.problem(error?.localizedDescription ?? "The dropped file could not be read.")); return }
                    switch read(url) {
                    case .file(let name, let data): deliver(.file(name: fileName(suggested: suggested, ext: ext, fallback: name), data: data))
                    case let other: deliver(other)
                    }
                }
            }
        }
        return started
    }

    /// A URL off a drag: a file on disk is read; a web address is a link.
    nonisolated static func read(_ url: URL) -> DroppedItem {
        if url.isFileURL {
            do { let f = try AttachmentFiles.read(url); return .file(name: f.name, data: f.data) }
            catch { return .problem(error.localizedDescription) }
        }
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            return .problem("\u{201C}\(url.absoluteString)\u{201D} is not a file or a web address.")
        }
        return .link(url.absoluteString)
    }

    /// The name a dropped file is stored under: the name the dragging app gave it (with the extension for its type
    /// added when that name has none), or else the name of the copy that was read.
    nonisolated static func fileName(suggested: String?, ext: String?, fallback: String) -> String {
        guard let s = suggested?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return fallback }
        if (s as NSString).pathExtension.isEmpty, let ext, !ext.isEmpty { return s + "." + ext }
        return s
    }

    /// Puts what was dropped on an item. Returns why it could not, or nil. Does not save the store.
    @MainActor
    static func attach(_ item: DroppedItem, to nodeID: UUID, store: Store) -> String? {
        switch item {
        case .file(let name, let data): store.addFile(name: name, data: data, to: nodeID)
        case .photo(let data):
            guard let jpeg = AttachmentImage.downscaled(data) else { return "The dropped picture could not be read." }
            store.addPhoto(jpeg, to: nodeID)
        case .link(let text):
            if store.addLink(text, to: nodeID) == nil { return "\u{201C}\(text)\u{201D} is not a web address." }
        case .problem(let p): return p
        }
        return nil
    }

    /// The title of the quick note made for something dropped with no item to go on.
    @MainActor
    static func noteTitle(_ item: DroppedItem) -> String {
        switch item {
        case .file(let name, _): SharedFiles.title(for: name)
        case .photo: "Photo"
        case .link(let text): URL(string: text)?.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? text
        case .problem: ""
        }
    }

    /// Takes one dropped thing: onto the item, or, with no item, into a new quick note. Returns the quick note made
    /// (nil when it went on an item) or why it could not be taken. Saves the store.
    @MainActor
    static func take(_ item: DroppedItem, to nodeID: UUID?, store: Store) -> (noteID: UUID?, problem: String?) {
        if case .problem(let p) = item { return (nil, p) }
        if let nodeID, store.node(nodeID) != nil {
            let problem = attach(item, to: nodeID, store: store)
            store.save()
            return (nil, problem)
        }
        // Check first, so no empty note is left behind.
        if case .photo(let d) = item, AttachmentImage.downscaled(d) == nil { return (nil, "The dropped picture could not be read.") }
        if case .link(let t) = item, Attachment.normalizedURL(t) == nil { return (nil, "\u{201C}\(t)\u{201D} is not a web address.") }
        let note = store.createQuickNote(title: noteTitle(item))
        _ = attach(item, to: note.id, store: store)
        store.save()
        return (note.id, nil)
    }
}

/// What a drop target reports back to its view: what could not be taken, and the last quick note made.
@MainActor @Observable
final class DropOutcome {
    var problems: [String] = []
    var lastNote: UUID? = nil
}

/// Makes a view a place to drop files, photos and links. `nodeID` is the item they go on; nil: each becomes a
/// quick note (`onQuickNote` is told, to open it). While something is dragged over it, it is ringed.
struct FileDrop: ViewModifier {
    let nodeID: UUID?
    var onQuickNote: ((UUID) -> Void)? = nil
    @State private var targeted = false
    @State private var outcome = DropOutcome()

    func body(content: Content) -> some View {
        content
            .onDrop(of: DropImport.types, isTargeted: $targeted) { providers in take(providers) }
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(PanelPalette.orange, lineWidth: 2)
                        .background(PanelPalette.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: outcome.lastNote) { _, id in if let id { onQuickNote?(id) } }
            .alert("Could not attach", isPresented: Binding(get: { !outcome.problems.isEmpty }, set: { if !$0 { outcome.problems = [] } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(outcome.problems.joined(separator: "\n")) }
    }

    private func take(_ providers: [NSItemProvider]) -> Bool {
        let target = nodeID
        let outcome = self.outcome
        return DropImport.load(providers) { item in
            let got = DropImport.take(item, to: target, store: Store(AppData.container.mainContext))
            if let p = got.problem { outcome.problems.append(p) }
            if let id = got.noteID { outcome.lastNote = id }
        }
    }
}
