import Foundation
import PDFKit
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The photos and files on an item, as they go to the model with a hand-off or a prompt.
///
/// What each becomes (`parts`):
/// - a photo, or an image file: an image the model looks at (Claude only); one in a format the API does not take
///   (HEIC, TIFF, BMP), or a very large one, is sent as a JPEG of it;
/// - a PDF: a document the model reads, pages and all (Claude only); one that is too big or too long to send goes as
///   the text in it, when it has any;
/// - a text file (plain text, Markdown, CSV, JSON, HTML, source code and the like), an RTF, and on the Mac a Word or
///   OpenDocument file: its text;
/// - anything else: named, with why the model cannot read it.
/// With Claude the parts are content blocks in the request (`blocks`). Apple Intelligence and a local model read text
/// only: they get the text of the files and are told what they cannot see (`appendix`).
/// Only the item's own photos and files go, not those of the items under it.
enum AttachmentPayload {
    /// A photo or file as stored on the item.
    struct File: Equatable, Sendable {
        var name: String
        var isPhoto: Bool
        var data: Data
    }

    enum Part: Equatable, Sendable {
        case image(name: String, mediaType: String, data: Data)
        case pdf(name: String, data: Data)
        case text(name: String, text: String)
        case unreadable(name: String, why: String)

        var name: String {
            switch self {
            case .image(let n, _, _), .pdf(let n, _), .text(let n, _), .unreadable(let n, _): n
            }
        }
    }

    /// The largest file an item can hold.
    static let maxStoredBytes = 20_000_000
    /// The largest image or PDF sent as it is, and the most sent with one request (the API takes 32 MB in all, and
    /// the bytes grow by a third when they are encoded).
    static let maxPartBytes = 8_000_000
    static let maxTotalBytes = 14_000_000
    /// The longest PDF sent as a document.
    static let maxPDFPages = 100
    /// The most images sent with one request.
    static let maxImages = 10
    /// Characters of one file's text that are sent.
    static let textLimit = 60_000

    /// Image formats the API takes as they are, and others that are sent as a JPEG made from them.
    static let imageTypes = ["jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png", "gif": "image/gif", "webp": "image/webp"]
    static let convertedImageTypes: Set<String> = ["heic", "heif", "tif", "tiff", "bmp"]
    /// The largest image sent as it is; a larger one is sent reduced.
    static let maxImageBytes = 4_000_000
    static let textTypes: Set<String> = [
        "txt", "text", "md", "markdown", "csv", "tsv", "json", "xml", "html", "htm", "yaml", "yml", "log", "ini", "toml", "tex",
        "swift", "py", "js", "ts", "css", "sql", "sh", "rb", "go", "java", "c", "h", "cpp", "rs", "kt", "php", "srt", "vtt", "ics", "vcf",
    ]
    static let richTypes: Set<String> = ["docx", "doc", "odt"]

    static func ext(_ name: String) -> String { (name as NSString).pathExtension.lowercased() }

    /// What each file becomes, in order, within the limits above.
    static func parts(_ files: [File]) -> [Part] {
        var out: [Part] = []
        var total = 0, images = 0
        for (i, f) in files.enumerated() {
            let name = f.name.isEmpty ? (f.isPhoto ? "Photo \(i + 1)" : "File \(i + 1)") : f.name
            let e = ext(f.name)
            func over() -> Bool { total + f.data.count > maxTotalBytes }
            if f.isPhoto || isImage(f.name) {
                if images >= maxImages { out.append(.unreadable(name: name, why: "left out: only \(maxImages) images go with one request")); continue }
                // As it is when the API takes the format and the size; otherwise a JPEG of it, reduced.
                var data = f.data
                var type = f.isPhoto ? "image/jpeg" : imageTypes[e]
                if type == nil || data.count > maxImageBytes {
                    guard let made = jpeg(f.data, maxPixel: 2048) else { out.append(.unreadable(name: name, why: "an image that could not be opened")); continue }
                    data = made; type = "image/jpeg"
                }
                if total + data.count > maxTotalBytes { out.append(.unreadable(name: name, why: "left out: too much to send at once")); continue }
                images += 1; total += data.count
                out.append(.image(name: name, mediaType: type ?? "image/jpeg", data: data))
            } else if e == "pdf" {
                let doc = PDFDocument(data: f.data)
                if let doc, doc.pageCount > 0, doc.pageCount <= maxPDFPages, f.data.count <= maxPartBytes, !over(), !doc.isLocked {
                    total += f.data.count
                    out.append(.pdf(name: name, data: f.data))
                } else if let text = doc?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    // Too big or too long to send as a document: its text goes instead (no pictures, no layout).
                    out.append(.text(name: name, text: clipped(text)))
                } else {
                    out.append(.unreadable(name: name, why: (doc?.pageCount ?? 0) == 0 ? "not a PDF that can be opened" : "too large to send, and it has no text to read (a scan?)"))
                }
            } else if textTypes.contains(e) || e.isEmpty {
                if let text = plainText(f.data), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    out.append(.text(name: name, text: clipped(text)))
                } else {
                    out.append(.unreadable(name: name, why: "not text the model can read"))
                }
            } else if e == "rtf" || richTypes.contains(e) {
                if let text = richText(f.data, ext: e) { out.append(.text(name: name, text: clipped(text))) }
                else {
                    #if os(macOS)
                    out.append(.unreadable(name: name, why: "its text could not be read"))
                    #else
                    out.append(.unreadable(name: name, why: e == "rtf" ? "its text could not be read" : "Word files are read on the Mac only; attach it as a PDF"))
                    #endif
                }
            } else {
                out.append(.unreadable(name: name, why: "a kind of file the model cannot read; attach it as a PDF or as text"))
            }
        }
        return out
    }

    /// The file is an image, by its name.
    static func isImage(_ name: String) -> Bool { imageTypes[ext(name)] != nil || convertedImageTypes.contains(ext(name)) }

    /// By its name alone: the model can be given this file (as an image, a document or text). Word files only on the Mac.
    static func readable(_ name: String) -> Bool {
        let e = ext(name)
        if isImage(name) || e == "pdf" || e == "rtf" || e.isEmpty || textTypes.contains(e) { return true }
        #if os(macOS)
        return richTypes.contains(e)
        #else
        return false
        #endif
    }

    /// The image as a JPEG at most `maxPixel` on its longest side. nil when the data is not an image.
    static func jpeg(_ data: Data, maxPixel: Int) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// The data as text: UTF-8, or UTF-16 when it starts with that encoding's byte order mark. nil for anything else.
    static func plainText(_ data: Data) -> String? {
        if let text = String(data: data, encoding: .utf8) { return text }
        let mark = Array(data.prefix(2))
        return mark == [0xFF, 0xFE] || mark == [0xFE, 0xFF] ? String(data: data, encoding: .utf16) : nil
    }

    static func clipped(_ text: String) -> String {
        text.count > textLimit ? String(text.prefix(textLimit)) + "\n[cut here: the file is longer]" : text
    }

    /// The text of an RTF file, and on the Mac of a Word or OpenDocument file.
    static func richText(_ data: Data, ext: String) -> String? {
        var type: NSAttributedString.DocumentType? = ext == "rtf" ? .rtf : nil
        #if os(macOS)
        switch ext {
        case "docx": type = .officeOpenXML
        case "doc": type = .docFormat
        case "odt": type = .openDocument
        default: break
        }
        #endif
        guard let type, let s = try? NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil) else { return nil }
        let text = s.string.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: To Claude

    /// The parts as content blocks of a Messages API request. What cannot be read has no block (see `note`).
    static func blocks(_ parts: [Part]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for part in parts {
            switch part {
            case .image(_, let type, let data):
                let source: [String: Any] = ["type": "base64", "media_type": type, "data": data.base64EncodedString()]
                out.append(["type": "image", "source": source])
            case .pdf(let name, let data):
                let source: [String: Any] = ["type": "base64", "media_type": "application/pdf", "data": data.base64EncodedString()]
                out.append(["type": "document", "title": name, "source": source])
            case .text(let name, let text):
                out.append(["type": "text", "text": "The file \"\(name)\" on the item:\n\n\(text)"])
            case .unreadable:
                break
            }
        }
        return out
    }

    /// A paragraph for the prompt that says what is attached, in the order the blocks come in, and what is on the
    /// item but could not be sent. nil when the item has no photos or files.
    static func note(_ parts: [Part]) -> String? {
        guard !parts.isEmpty else { return nil }
        var sent: [Part] = []
        var missing: [String] = []
        for part in parts {
            if case .unreadable(let n, let why) = part { missing.append("- \(n): \(why)") } else { sent.append(part) }
        }
        var lines: [String] = []
        if !sent.isEmpty {
            lines.append("Photos and files on the item, sent with this message in this order (read them: they are part of the material):\n" + sent.map { "- " + label($0) }.joined(separator: "\n"))
        }
        if !missing.isEmpty {
            lines.append("Also on the item, but not sent (say so in the result if the work needed them):\n" + missing.joined(separator: "\n"))
        }
        return lines.joined(separator: "\n\n")
    }

    private static func label(_ part: Part) -> String {
        switch part {
        case .image(let n, _, _): "\(n) (image)"
        case .pdf(let n, _): "\(n) (PDF)"
        case .text(let n, _): "\(n) (text)"
        case .unreadable(let n, _): n
        }
    }

    // MARK: To a model that reads text only

    /// For Apple Intelligence and a local model: the text of the files (a PDF's text included), as much as fits in
    /// `budget` characters, and a line for each thing the model cannot see. nil when the item has no photos or files.
    static func appendix(_ parts: [Part], budget: Int) -> String? {
        guard !parts.isEmpty else { return nil }
        var left = budget
        var texts: [String] = []
        var unseen: [String] = []
        for part in parts {
            switch part {
            case .image(let n, _, _): unseen.append("- \(n): an image, which you cannot see")
            case .unreadable(let n, let why): unseen.append("- \(n): \(why)")
            case .pdf(let n, let data):
                let text = PDFDocument(data: data)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if text.isEmpty { unseen.append("- \(n): a PDF with no text to read") }
                else if left <= 200 { unseen.append("- \(n): left out, no room") }
                else { let cut = String(text.prefix(left)); left -= cut.count; texts.append("The file \"\(n)\" on the item\(cut.count < text.count ? " (its beginning)" : ""):\n\(cut)") }
            case .text(let n, let text):
                if left <= 200 { unseen.append("- \(n): left out, no room") }
                else { let cut = String(text.prefix(left)); left -= cut.count; texts.append("The file \"\(n)\" on the item\(cut.count < text.count ? " (its beginning)" : ""):\n\(cut)") }
            }
        }
        if !unseen.isEmpty { texts.append("Also on the item, which you cannot read (say so in the result if the work needed them):\n" + unseen.joined(separator: "\n")) }
        return texts.joined(separator: "\n\n")
    }
}

extension Store {
    /// The item's photos and files, oldest first, as they are stored.
    func payloadFiles(of nodeID: UUID) -> [AttachmentPayload.File] {
        attachments(for: nodeID).compactMap { a in
            guard a.kind == .photo || a.kind == .file, let data = a.data, !data.isEmpty else { return nil }
            return AttachmentPayload.File(name: a.kind == .file ? a.urlString : "", isPhoto: a.kind == .photo, data: data)
        }
    }
}
