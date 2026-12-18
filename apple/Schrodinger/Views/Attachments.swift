import SwiftUI
import SwiftData
import ImageIO
import UniformTypeIdentifiers
import QuickLook

// Photos, files and links attached to an item: the list of them shown under the open item, the full-size photo
// viewer, and the image helpers. Photos are stored downscaled as JPEG, files as they are, links as text.

/// Decodes a stored photo to the size needed. Uses ImageIO so the same code runs on iOS and macOS.
struct AttachmentImage: View {
    let attachment: Attachment
    /// Longest side to decode, in pixels.
    let maxPixel: Int
    var fill = true
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                if fill { Image(decorative: image, scale: 1).resizable().scaledToFill() }
                else { Image(decorative: image, scale: 1).resizable().scaledToFit() }
            } else {
                Color.ink.opacity(0.08)
            }
        }
        .task(id: attachment.id) {
            guard !attachment.isDeleted, attachment.modelContext != nil else { return }
            image = attachment.data.flatMap { Self.thumbnail($0, maxPixel: maxPixel) }
        }
    }

    static func thumbnail(_ data: Data, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // respect the photo's orientation
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// A picked photo, reduced to at most `maxPixel` on its longest side and re-encoded as JPEG, so a library photo
    /// of many megabytes is stored as a few hundred kilobytes. Returns nil if the data is not an image.
    static func downscaled(_ data: Data, maxPixel: Int = 2048) -> Data? {
        guard let cg = thumbnail(data, maxPixel: maxPixel) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}

/// What a row of the attachment list says about one attachment, whatever its kind. Pure: no views here.
enum AttachmentInfo {
    /// The glyph for a file, by its name.
    static func symbol(forFile name: String) -> String {
        let e = AttachmentPayload.ext(name)
        if AttachmentPayload.isImage(name) || ["svg", "raw", "psd"].contains(e) { return "photo" }
        if e == "pdf" { return "doc.richtext" }
        if ["mp3", "m4a", "wav", "aac", "aiff", "flac", "ogg"].contains(e) { return "waveform" }
        if ["mp4", "mov", "m4v", "avi", "mkv", "webm"].contains(e) { return "film" }
        if ["zip", "gz", "tar", "tgz", "7z", "rar"].contains(e) { return "doc.zipper" }
        if ["xls", "xlsx", "numbers", "csv", "tsv"].contains(e) { return "tablecells" }
        if ["ppt", "pptx", "key"].contains(e) { return "rectangle.on.rectangle" }
        if AttachmentPayload.textTypes.contains(e) || AttachmentPayload.richTypes.contains(e) || ["rtf", "pages"].contains(e) { return "doc.text" }
        return "doc"
    }
    static func symbol(_ kind: Attachment.Kind, name: String) -> String {
        switch kind {
        case .photo: "photo"
        case .link: "link"
        case .file: symbol(forFile: name)
        case .item: "arrow.left.arrow.right"
        }
    }
    /// The row's main line: a file's name, a link's site, "Photo".
    static func title(_ kind: Attachment.Kind, name: String, site: String) -> String {
        switch kind {
        case .photo: "Photo"
        case .link: site
        case .file: name.isEmpty ? "File" : name
        case .item: name
        }
    }
    /// The row's second line: a link's address; a file's kind and size, and a note when the AI cannot read it.
    static func detail(_ kind: Attachment.Kind, name: String, bytes: Int) -> String {
        switch kind {
        case .link: return name
        case .item: return ""
        case .photo: return size(bytes)
        case .file:
            let e = AttachmentPayload.ext(name).uppercased()
            var parts = [e.isEmpty ? "File" : e, size(bytes)]
            if !AttachmentPayload.readable(name) { parts.append("not read by the AI") }
            return parts.joined(separator: " \u{00B7} ")
        }
    }
    /// The glyph for moving an attachment to another item.
    static let moveSymbol = "arrow.turn.up.right"
    static func size(_ bytes: Int) -> String {
        if bytes < 1_000 { return "\(bytes) bytes" }
        if bytes < 1_000_000 { return "\(Int((Double(bytes) / 1_000).rounded())) KB" }
        return String(format: "%.1f MB", Double(bytes) / 1_000_000)
    }
    /// The row for an item's woven piece, which is listed with the item's attachments as a file: the name the piece
    /// has as a file (the item's title, .md) and the day it was woven (nothing when that is not known). The weave
    /// glyph on the row says what it is. nil when the item's result is not a woven piece.
    static func wovenRow(title: String, artifact: String?, date: Date? = nil) -> (name: String, detail: String)? {
        guard WeaveLinks.isWoven(artifact) else { return nil }
        return (ResultFile.filename(for: title), date.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "")
    }
    /// The row for an item's result (what the AI brought back), which is listed with the item's attachments as a
    /// file: its name as a file, what it is and its length. A woven piece is one kind of result, and shows the day
    /// it was woven (`wovenDate`) in place of those. nil with no result.
    static func resultRow(title: String, artifact: String?, wovenDate: Date? = nil) -> (name: String, detail: String, woven: Bool)? {
        if let w = wovenRow(title: title, artifact: artifact, date: wovenDate) { return (w.name, w.detail, true) }
        guard let text = artifact?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        let words = text.split { $0.isWhitespace }.count
        return (ResultFile.filename(for: title), "AI result \u{00B7} \(words) \(words == 1 ? "word" : "words")", false)
    }
    /// Which items' attachment lists are folded, kept as their ids joined by commas (one stored string for all items).
    static func isCollapsed(_ stored: String, _ id: UUID) -> Bool {
        stored.split(separator: ",").contains { $0 == id.uuidString }
    }
    /// `stored` with `id` folded if it was open, open if it was folded.
    static func toggledCollapse(_ stored: String, _ id: UUID) -> String {
        var ids = stored.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        if let i = ids.firstIndex(of: id.uuidString) { ids.remove(at: i) } else { ids.append(id.uuidString) }
        return ids.joined(separator: ",")
    }
    /// A name safe to give a temporary copy of a file (no folders in it).
    static func safeName(_ name: String) -> String {
        let last = (name as NSString).lastPathComponent.replacingOccurrences(of: ":", with: "-")
        return last.isEmpty || last == "." || last == ".." ? "File" : last
    }
}

/// Everything attached to an item, in one list under its text: photos, files of any kind and links, each a row of the
/// same shape (a thumbnail or a glyph, a name, a line of detail). Tap a row to open it: a photo full size, a file in
/// Quick Look, a link in the browser. While the item is open (`editing`), each row has an x that removes it, and the
/// list's header has a + with the three ways to attach (photos, files, a link). Each row also has a move button (and
/// Move to Item… in its menu) that opens the whole outline to pick the item the attachment moves to. More than `limit` rows fold behind
/// "Show all". An item's result (what the AI brought back; a woven piece is one) is listed first, as a file (its
/// Markdown, named for the item): tap it to read it full screen, where it is edited, shared and opened in other
/// apps. Next to it is a chevron that shows the result's text here, under its row, and hides it again (hidden to
/// begin with; each item remembers). While the item is open it has an x too, as the other rows do: it deletes the
/// woven piece (or other result) from the item, after asking, since the text goes with it.
/// Tapping the header folds the list to its header and opens it again; each item's list remembers which it is.
struct AttachmentList<ResultText: View>: View {
    /// The item the attachments are on, for remembering whether its list is folded.
    var nodeID: UUID? = nil
    let items: [Attachment]
    /// The item's result, when it has one (see `AttachmentInfo.resultRow`), and what a tap on its row does.
    var result: (name: String, detail: String, woven: Bool)? = nil
    var onOpenResult: (() -> Void)? = nil
    /// Deletes the item's result (a woven piece, or what the AI brought back). The list asks first.
    var onDeleteResult: (() -> Void)? = nil
    var editing = false
    let onOpen: (Attachment) -> Void
    let onDelete: (Attachment) -> Void
    /// Moves an attachment to another item (opens the outline to pick it). Shown while the item is open.
    var onMove: ((Attachment) -> Void)? = nil
    var onAddPhotos: (() -> Void)? = nil
    var onAddFiles: (() -> Void)? = nil
    var onAddLink: (() -> Void)? = nil
    /// The result's text, shown under its row while the owner has it showing.
    @ViewBuilder var resultText: () -> ResultText
    private let limit = 4
    @State private var showAll = false
    @AppStorage("collapsedAttachmentLists") private var collapsedLists = ""
    @AppStorage("shownResults") private var shownResults = ""
    /// The x on the result's row was tapped: the list is asking before the result is deleted.
    @State private var askDeleteResult = false

    private var resultShown: Bool { nodeID.map { AttachmentInfo.isCollapsed(shownResults, $0) } ?? false }

    private var collapsed: Bool { nodeID.map { AttachmentInfo.isCollapsed(collapsedLists, $0) } ?? false }

    var body: some View {
        let live = items.filter { !$0.isDeleted && $0.modelContext != nil && $0.kind != .item }
        let shown = showAll ? live : Array(live.prefix(limit))
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                let count = live.count + (result == nil ? 0 : 1)
                Button {
                    guard let nodeID else { return }
                    withAnimation(.snappy(duration: 0.2)) { collapsedLists = AttachmentInfo.toggledCollapse(collapsedLists, nodeID) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(collapsed ? 0 : 90))
                        Text("ATTACHMENTS \(count)").font(PanelPalette.label(.caption2))
                    }
                    .foregroundStyle(Color.ink.opacity(0.5))
                    .padding(.vertical, 4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(collapsed ? "Show attachments" : "Hide attachments")
                .accessibilityLabel("Attachments, \(count)").accessibilityAddTraits(.isHeader)
                .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
                .accessibilityHint(collapsed ? "Shows the attachments" : "Hides the attachments")
                Spacer(minLength: 0)
                if editing, onAddPhotos != nil || onAddFiles != nil || onAddLink != nil {
                    Menu {
                        AttachMenuItems(onAddPhotos: onAddPhotos, onAddFiles: onAddFiles, onAddLink: onAddLink)
                    } label: {
                        Image(systemName: "plus").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.ink.opacity(0.6))
                            .frame(width: 30, height: 24).contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("Attach photos, files or a link").accessibilityLabel("Attach")
                }
            }
            if !collapsed {
                if let result {
                    resultRow(result)
                    if resultShown { resultText().padding(.top, 2).padding(.bottom, 4) }
                }
                ForEach(shown) { a in row(a) }
                if live.count > limit {
                    Button { withAnimation(.snappy(duration: 0.2)) { showAll.toggle() } } label: {
                        Text(showAll ? "Show fewer" : "Show all \(live.count)").font(.caption.weight(.semibold)).foregroundStyle(Color.ink.opacity(0.6))
                            .padding(.vertical, 4).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 4)
    }

    private func row(_ a: Attachment) -> some View {
        let title = AttachmentInfo.title(a.kind, name: a.urlString, site: a.displayTitle)
        let detail = AttachmentInfo.detail(a.kind, name: a.urlString, bytes: a.data?.count ?? 0)
        return HStack(spacing: 2) {
            Button { onOpen(a) } label: {
                HStack(spacing: 9) {
                    icon(a)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.callout.weight(.medium)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                        if !detail.isEmpty {
                            Text(detail).font(.caption2).foregroundStyle(Color.ink.opacity(0.5)).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(Color.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title + (detail.isEmpty ? "" : ", " + detail))
            .accessibilityHint("Opens it")
            .contextMenu {
                Button { onOpen(a) } label: { Label("Open", systemImage: "arrow.up.forward.square") }
                if editing, let onMove { Button { onMove(a) } label: { Label("Move to Item\u{2026}", systemImage: AttachmentInfo.moveSymbol) } }
                if editing { Button(role: .destructive) { onDelete(a) } label: { Label("Remove", systemImage: "trash") } }
            }
            if editing, let onMove {
                Button { onMove(a) } label: {
                    Image(systemName: AttachmentInfo.moveSymbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.ink.opacity(0.5))
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Move to another item").accessibilityLabel("Move " + title + " to another item")
            }
            if editing {
                Button { onDelete(a) } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.ink.opacity(0.5))
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove").accessibilityLabel("Remove " + title)
            }
        }
    }

    /// The result's row: the same shape as any attachment's. Tap it to read the result full screen. It has a
    /// chevron (show the text here, or hide it) and, while the item is open, an x that deletes the result.
    private func resultRow(_ r: (name: String, detail: String, woven: Bool)) -> some View {
        let what = r.woven ? "woven piece" : "result"
        return HStack(spacing: 2) {
            Button { onOpenResult?() } label: {
                HStack(spacing: 9) {
                    Image(systemName: r.woven ? WeaveBrief.symbol : "sparkles")
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ink.opacity(0.7))
                        .frame(width: 30, height: 30)
                        .background(Color.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.name).font(.callout.weight(.medium)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                        if !r.detail.isEmpty {
                            Text(r.detail).font(.caption2).foregroundStyle(Color.ink.opacity(0.5)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(Color.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel((r.woven ? "Woven piece, " : "") + r.name + (r.detail.isEmpty ? "" : ", " + r.detail))
            .accessibilityHint("Opens the result full screen")
            .contextMenu {
                Button { onOpenResult?() } label: { Label("Open", systemImage: "arrow.up.forward.square") }
                if editing && onDeleteResult != nil {
                    Button(role: .destructive) { askDeleteResult = true } label: { Label(r.woven ? "Delete Woven Piece" : "Delete Result", systemImage: "trash") }
                }
            }
            Button {
                guard let nodeID else { return }
                withAnimation(.snappy(duration: 0.2)) { shownResults = AttachmentInfo.toggledCollapse(shownResults, nodeID) }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.ink.opacity(0.5))
                    .rotationEffect(.degrees(resultShown ? 180 : 0))
                    .frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(resultShown ? "Hide the result" : "Show the result here")
            .accessibilityLabel(resultShown ? "Hide the result" : "Show the result here")
            if editing && onDeleteResult != nil {
                Button { askDeleteResult = true } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.ink.opacity(0.5))
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Delete the \(what)").accessibilityLabel("Delete the \(what)")
            }
        }
        .confirmationDialog("Delete the \(what) \u{201C}\(r.name)\u{201D}?", isPresented: $askDeleteResult, titleVisibility: .visible) {
            Button(r.woven ? "Delete Woven Piece" : "Delete Result", role: .destructive) { onDeleteResult?() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(r.woven ? "Its text is deleted. The items it was woven from stay as they are." : "Its text is deleted. The item stays as it is.")
        }
    }

    /// A photo or an image file shows itself, small; anything else shows the glyph for its kind.
    @ViewBuilder private func icon(_ a: Attachment) -> some View {
        if a.kind == .photo || (a.kind == .file && AttachmentPayload.isImage(a.urlString)) {
            AttachmentImage(attachment: a, maxPixel: 120)
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .accessibilityHidden(true)
        } else {
            Image(systemName: AttachmentInfo.symbol(a.kind, name: a.urlString))
                .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ink.opacity(0.7))
                .frame(width: 30, height: 30)
                .background(Color.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                .accessibilityHidden(true)
        }
    }
}

/// The three ways to attach something to an item, as menu items: photos, files of any kind, a link.
struct AttachMenuItems: View {
    var onAddPhotos: (() -> Void)? = nil
    var onAddFiles: (() -> Void)? = nil
    var onAddLink: (() -> Void)? = nil
    var body: some View {
        if let onAddPhotos { Button(action: onAddPhotos) { Label("Attach Photos\u{2026}", systemImage: "photo") } }
        if let onAddFiles { Button(action: onAddFiles) { Label("Attach from Files or iCloud Drive\u{2026}", systemImage: "folder") } }
        if let onAddLink { Button(action: onAddLink) { Label("Attach Link\u{2026}", systemImage: "link") } }
    }
}

/// One photo (or image file), full size, with Remove and Done.
struct AttachmentViewer: View {
    let attachment: Attachment
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AttachmentImage(attachment: attachment, maxPixel: 2048, fill: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.canvas)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .destructive) { onDelete() } label: { Label("Remove", systemImage: "trash") }
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) }
                }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 420)
        #endif
    }
}

/// Copies of attached files in the temporary folder, for Quick Look and for other apps to open.
enum AttachmentFiles {
    /// Writes the file under its own name (in a folder named for the attachment) and returns where it is.
    static func temporaryCopy(id: UUID, name: String, data: Data) -> URL? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Attachments", isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(AttachmentInfo.safeName(name))
            try data.write(to: url, options: .atomic)
            return url
        } catch { return nil }
    }

    /// Reads a picked file, from wherever the Files picker reached it: this device, iCloud Drive, or another app's
    /// storage (a file provider). The read is coordinated, so a file that is in the cloud and not on the device is
    /// downloaded first. Throws with words for the owner when it is a folder, cannot be read or is too large.
    static func read(_ url: URL) throws -> (name: String, data: Data) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            throw Failure.message("\(name) is a folder. Attach the files in it, or a zip of it.")
        }
        var data: Data? = nil
        var tooBig = false
        var coordinationError: NSError? = nil
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { u in
            if let size = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > AttachmentPayload.maxStoredBytes { tooBig = true; return }
            data = try? Data(contentsOf: u)
        }
        if tooBig { throw Failure.message(tooLarge(name)) }
        guard let data else { throw Failure.message("\(name) could not be read.") }
        if data.count > AttachmentPayload.maxStoredBytes { throw Failure.message(tooLarge(name)) }
        return (name, data)
    }
    /// One picked file, read: its name and bytes, or why it could not be attached.
    struct Picked: Sendable {
        var name: String
        var data: Data?
        var problem: String?
    }
    /// Reads the picked files off the main thread (a file in the cloud can take a while to arrive).
    nonisolated static func readAll(_ urls: [URL]) async -> [Picked] {
        urls.map { (url: URL) -> Picked in
            do {
                let file = try read(url)
                return Picked(name: file.name, data: file.data, problem: nil)
            } catch {
                return Picked(name: url.lastPathComponent, data: nil, problem: error.localizedDescription)
            }
        }
    }
    static func tooLarge(_ name: String) -> String { "\(name) is larger than \(AttachmentPayload.maxStoredBytes / 1_000_000) MB, the most one attachment can be." }

    enum Failure: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }
}

/// What attaching to an item needs beyond the photo picker: the system's Files picker (any kind of file, several at
/// once, from this device, iCloud Drive or any other storage the Files app shows), the
/// field for a link's address, the alert when something could not be attached, and Quick Look for opening a file.
struct AttachmentActions: ViewModifier {
    let nodeID: UUID
    @Binding var showFiles: Bool
    @Binding var showLink: Bool
    @Binding var preview: URL?
    @Environment(\.modelContext) private var ctx
    @State private var linkText = ""
    @State private var failure: String? = nil

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                switch result {
                case .failure(let e): failure = e.localizedDescription
                case .success(let urls): attach(urls)
                }
            }
            .alert("Attach Link", isPresented: $showLink) {
                TextField("example.com/page", text: $linkText)
                    #if os(iOS)
                    .textInputAutocapitalization(.never).keyboardType(.URL)
                    #endif
                    .autocorrectionDisabled()
                Button("Attach") { attachLink() }
                Button("Cancel", role: .cancel) { linkText = "" }
            } message: { Text("The web address to attach to the item.") }
            .alert("Could not attach", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(failure ?? "") }
            .quickLookPreview($preview)
    }

    private func attach(_ urls: [URL]) {
        let id = nodeID
        Task { @MainActor in
            let picked = await AttachmentFiles.readAll(urls)
            let store = Store(ctx)
            var problems: [String] = []
            for file in picked {
                if let data = file.data { store.addFile(name: file.name, data: data, to: id) }
                else if let problem = file.problem { problems.append(problem) }
            }
            store.save()
            if !problems.isEmpty { failure = problems.joined(separator: "\n") }
        }
    }

    private func attachLink() {
        let text = linkText
        linkText = ""
        let store = Store(ctx)
        if store.addLink(text, to: nodeID) != nil { store.save() } else { failure = "\u{201C}\(text)\u{201D} is not a web address." }
    }
}
