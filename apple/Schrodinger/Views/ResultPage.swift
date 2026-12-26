import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The oval that marks a result, in the attachment list and at the top of its page: the emoji its name starts with, or
/// else the glyph for the kind of result (woven, or brought back by the AI).
struct ResultBadge: View {
    let emoji: String?
    let woven: Bool
    var height: CGFloat = 30

    var body: some View {
        Group {
            if let emoji { Text(emoji).font(.system(size: height * 0.56)) }
            else { Image(systemName: woven ? WeaveBrief.symbol : "sparkles").font(.system(size: height * 0.47, weight: .medium)) }
        }
        .foregroundStyle(Color.ink.opacity(0.7))
        .frame(width: height * 1.45, height: height)
        .background(Color.ink.opacity(0.07), in: Capsule())
        .accessibilityHidden(true)
    }
}

/// A field for one block of a result: as tall as its text, in the block's own font, with no box around it.
struct BlockEditor: View {
    @Binding var text: String
    let font: Font
    #if os(iOS)
    static let inset = EdgeInsets(top: 8, leading: 5, bottom: 8, trailing: 5)
    #else
    static let inset = EdgeInsets(top: 0, leading: 5, bottom: 0, trailing: 5)
    #endif

    var body: some View {
        // The hidden text gives the height; the editor fills it.
        Text(text.isEmpty || text.hasSuffix("\n") ? text + " " : text)
            .font(font)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(Self.inset)
            .hidden()
            .overlay {
                TextEditor(text: $text)
                    .font(font).foregroundStyle(Color.ink).tint(Color.ink)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
            }
            // The editor's own margins, taken back so the text does not move when typing starts.
            .padding(.horizontal, -Self.inset.leading).padding(.vertical, -Self.inset.top)
    }
}

/// The cursor of the field that has the keyboard, put where the text was tapped (SwiftUI puts it at the end).
@MainActor
enum Caret {
    /// `point` is in the field's own coordinates. False while no text field has the keyboard yet.
    static func place(at point: CGPoint) -> Bool {
        #if os(macOS)
        guard let view = NSApp.keyWindow?.firstResponder as? NSTextView else { return false }
        view.setSelectedRange(NSRange(location: view.characterIndexForInsertion(at: point), length: 0))
        #else
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.reportAsFirstResponder), to: nil, from: nil, for: nil)
        guard let view = found else { return false }
        if let at = view.closestPosition(to: point) { view.selectedTextRange = view.textRange(from: at, to: at) }
        #endif
        return true
    }
    #if os(iOS)
    fileprivate static weak var found: UITextView?
    #endif
}

#if os(iOS)
private extension UIResponder {
    @objc func reportAsFirstResponder() { Caret.found = self as? UITextView }
}
#endif
