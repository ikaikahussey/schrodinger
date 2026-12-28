import Foundation
import SwiftData

/// Files that come in from outside the app: the iOS share sheet ("Schrodinger's Tasks" in the row of apps, or Copy to
/// Schrodinger's Tasks / Open in… from Files, Mail, Photos and the like), and on the Mac Finder's Open With or a file dropped
/// on the Dock icon. The app declares that it opens any kind of file (`CFBundleDocumentTypes` in Info.plist), so the
/// system hands it the file's URL and `ContentView` passes it here.
///
/// Each file becomes a quick note named for the file (its name without the extension), with the file attached to it,
/// ready to be moved into the outline. Files are opened in place (`LSSupportsOpeningDocumentsInPlace`, which macOS
/// requires): the original is read through its security scope and left as it is. When iOS copies a shared file into
/// the app's Documents/Inbox folder instead, that copy is removed once the file has been stored with the note.
@MainActor
enum SharedFiles {
    /// What became of one incoming file: the quick note made for it, or why it could not be taken.
    struct Received {
        var noteID: UUID?
        var problem: String?
    }

    /// The URL is a file handed to the app (not an `item:` link or another scheme).
    static func isIncomingFile(_ url: URL) -> Bool { url.isFileURL }

    /// Takes the file in as a quick note with the file attached. Does not save the store.
    @discardableResult
    static func receive(_ url: URL, store: Store) -> Received {
        defer { removeInboxCopy(url) }
        let file: (name: String, data: Data)
        do { file = try AttachmentFiles.read(url) }
        catch { return Received(noteID: nil, problem: error.localizedDescription) }
        let note = store.createQuickNote(title: title(for: file.name))
        store.addFile(name: file.name, data: file.data, to: note.id)
        return Received(noteID: note.id, problem: nil)
    }

    /// The note's title: the file's name without its extension, or the whole name if that would leave nothing.
    static func title(for name: String) -> String {
        let base = (name as NSString).deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.isEmpty { return base }
        let whole = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return whole.isEmpty ? "Shared file" : whole
    }

    /// iOS may put a file shared to the app in Documents/Inbox. The app owns that copy,
    /// and it is no longer needed once its bytes are in the store. Files anywhere else are left alone.
    static func removeInboxCopy(_ url: URL) {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let inbox = docs.appendingPathComponent("Inbox", isDirectory: true).resolvingSymlinksInPath().path
        let path = url.resolvingSymlinksInPath().path
        guard path.hasPrefix(inbox + "/") else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
