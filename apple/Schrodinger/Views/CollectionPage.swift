import SwiftUI
import SwiftData

/// A tag's page, filling the window: every item with the tag, from anywhere in the outline, each with where it is.
/// Tapping the tag in any item's text opens it. Tap an item to go to it; its check box works here too.
struct CollectionPage: View {
    let tag: String
    var sel: Selection
    @Query(sort: [SortDescriptor(\Node.position), SortDescriptor(\Node.createdAt)]) private var nodes: [Node]

    var body: some View {
        let items = TagCollection(tag: tag, nodes: nodes)
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button { sel.collectionTag = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.ink)
                        .frame(width: 34, height: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Close (Esc)").accessibilityLabel("Close collection")
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Text(Tags.label(tag))
                        .font(Appearance.shared.font.font(.largeTitle, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    Text(Self.summary(open: items.open.count, done: items.done.count))
                        .font(Appearance.shared.font.font(.footnote)).foregroundStyle(Color.ink.opacity(0.55))
                        .padding(.bottom, 14)
                    ForEach(items.open) { row($0) }
                    if !items.done.isEmpty {
                        Text("Done")
                            .font(Appearance.shared.font.font(.footnote, weight: .bold)).foregroundStyle(Color.ink.opacity(0.55))
                            .padding(.top, 18).padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(items.done) { row($0) }
                    }
                }
                .foregroundStyle(Color.ink)
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 20).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.canvas.ignoresSafeArea())
        .accessibilityAddTraits(.isModal)
        .onAppear { ResultViewer.endEditing() }
    }

    static func summary(open: Int, done: Int) -> String {
        let items = "\(open) \(open == 1 ? "item" : "items")"
        return done == 0 ? items : items + " \u{00B7} \(done) done"
    }

    private func row(_ e: TagCollection.Entry) -> some View {
        let n = e.node
        let done = n.state == .done
        return HStack(alignment: .top, spacing: 4) {
            // The same width with or without a check box, so the titles line up.
            Color.clear.frame(width: 32, height: 32).overlay { TodoBox(node: n) }
            Button { sel.open(n.id) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(n.title.isEmpty ? "Untitled" : n.title)
                            .font(Appearance.shared.font.font(.body)).strikethrough(done)
                            .foregroundStyle(Color.ink.opacity(done ? 0.4 : 1))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if let due = n.due, !done {
                            Text(due.agendaLabel).font(Appearance.shared.font.font(.footnote))
                                .foregroundStyle(due < Calendar.current.startOfDay(for: Date()) ? Color.red : Color.ink.opacity(0.5))
                        }
                    }
                    if !e.path.isEmpty {
                        Text(e.path.joined(separator: " \u{203A} "))
                            .font(Appearance.shared.font.font(.caption)).foregroundStyle(Color.ink.opacity(0.5))
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Goes to it in the outline")
        }
        .padding(.vertical, 2)
    }
}

/// The open item's hashtags, under its text (which is a field there, so its tags can't be tapped): each leads to its page.
struct ItemTagRow: View {
    let tags: [String]
    let onOpen: (String) -> Void

    var body: some View {
        WrapLayout(spacing: 6) {
            ForEach(tags, id: \.self) { t in
                Button { onOpen(t) } label: {
                    Text(Tags.label(t)).font(.callout).foregroundStyle(Color.ink).lineLimit(1)
                        .padding(.horizontal, 10).frame(minHeight: 28)
                        .background(Capsule().fill(Color.ink.opacity(0.06)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Everything tagged \(Tags.label(t))")
                .accessibilityHint("Shows everything with this tag")
            }
        }
    }
}
