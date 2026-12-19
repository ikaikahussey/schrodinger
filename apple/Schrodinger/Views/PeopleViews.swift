import SwiftUI
import SwiftData
import PhotosUI

// People: the circular avatars, the People sheet (everyone, each with their details and the items they are on), and
// the picker that attaches people to an item. The data is in Store/People.swift.

/// A person's circular avatar: their photo, or their initials on a color picked from their handle.
struct PersonAvatar: View {
    let person: Person
    var size: CGFloat = 28
    /// A ring in the page's color around the circle, so overlapping avatars stay apart.
    var ring = false
    @State private var image: CGImage? = nil

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Circle().fill(Color(hue: Person.hue(for: person.handle), saturation: 0.55, brightness: 0.82))
                Text(person.initials)
                    .font(.system(size: max(7, size * 0.4), weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .padding(size * 0.08)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { if ring { Circle().stroke(Color.canvas, lineWidth: max(1, size * 0.08)) } }
        .task(id: person.photo) { image = person.photo.flatMap { AttachmentImage.thumbnail($0, maxPixel: Int(size * 3)) } }
        .accessibilityElement()
        .accessibilityLabel(person.displayName)
    }
}

/// Up to `limit` avatars, overlapping, and a "+n" circle for the rest. Shown on an item's row.
struct AvatarStack: View {
    let people: [Person]
    var size: CGFloat = 18
    var limit = 3

    var body: some View {
        HStack(spacing: -size * 0.32) {
            ForEach(people.prefix(limit)) { p in PersonAvatar(person: p, size: size, ring: true) }
            if people.count > limit {
                Text("+\(people.count - limit)")
                    .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.ink.opacity(0.7))
                    .frame(width: size, height: size)
                    .background(Circle().fill(Color.ink.opacity(0.1)))
                    .overlay { Circle().stroke(Color.canvas, lineWidth: max(1, size * 0.08)) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(people.map(\.displayName).joined(separator: ", "))
    }
}

/// The people on an open item: each an avatar and name. Tap one to open them in the People sheet; the x takes them
/// off the item. The last chip adds people.
struct ItemPeopleRow: View {
    let people: [Person]
    let onOpen: (Person) -> Void
    let onRemove: (Person) -> Void
    let onAdd: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(people) { p in
                    HStack(spacing: 5) {
                        Button { onOpen(p) } label: {
                            HStack(spacing: 5) {
                                PersonAvatar(person: p, size: 22)
                                Text(p.displayName).font(.callout).foregroundStyle(Color.ink).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("Open \(p.displayName)")
                        Button { onRemove(p) } label: {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.ink.opacity(0.45))
                                .frame(width: 16, height: 16).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Take \(p.displayName) off this item")
                        .accessibilityLabel("Remove \(p.displayName)")
                    }
                    .padding(.leading, 2).padding(.trailing, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.ink.opacity(0.06)))
                }
                Button(action: onAdd) {
                    Image(systemName: "person.crop.circle.badge.plus").font(.system(size: 15)).foregroundStyle(Color.ink.opacity(0.5))
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Add people").accessibilityLabel("Add people")
            }
        }
    }
}

/// Attach people to an item: everyone, each with a check; tap to put them on the item or take them off. The field
/// at the top filters, and adds a new person under the name typed.
struct PeoplePicker: View {
    let nodeID: UUID
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\WorkspaceFile.path)]) private var files: [WorkspaceFile]
    @Query private var nodes: [Node]
    @State private var query = ""

    private var store: Store { Store(ctx) }
    private var directory: PeopleDirectory { PeopleDirectory(files: files, nodes: nodes) }
    private var node: Node? { nodes.first { $0.id == nodeID } }

    var body: some View {
        NavigationStack {
            let dir = directory
            let on = node?.people ?? []
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let shown = PeopleSheetLogic.filter(dir.people, query: q)
            List {
                if !q.isEmpty && !dir.people.contains(where: { $0.displayName.lowercased() == q.lowercased() || $0.handle == Person.cleanHandle(q) }) {
                    Button { addNew(q) } label: {
                        Label("Add \u{201C}\(q)\u{201D}", systemImage: "person.crop.circle.badge.plus")
                    }
                }
                ForEach(shown) { p in
                    Button { toggle(p.handle, on: on.contains(p.handle)) } label: {
                        HStack(spacing: 10) {
                            PersonAvatar(person: p, size: 32)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.displayName).foregroundStyle(Color.ink)
                                Text(p.tag).font(.caption).foregroundStyle(Color.ink.opacity(0.5))
                            }
                            Spacer()
                            if on.contains(p.handle) { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if dir.people.isEmpty && q.isEmpty {
                    Text("No people yet. Type a name above to add someone.").foregroundStyle(.secondary)
                }
            }
            .searchable(text: $query, prompt: "Name")
            .onSubmit(of: .search) { if !q.isEmpty, shown.isEmpty { addNew(q) } }
            .navigationTitle("People")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        #if os(macOS)
        .frame(minWidth: 380, idealWidth: 420, minHeight: 420, idealHeight: 520)
        #endif
    }

    private func toggle(_ handle: String, on: Bool) {
        guard let n = node else { return }
        if on { store.detach(handle, from: n) } else { store.attach(handle, to: n) }
        store.save()
    }
    private func addNew(_ name: String) {
        guard let n = node, let p = store.addPerson(name: name) else { return }
        store.attach(p.handle, to: n)
        store.save()
        query = ""
    }
}

/// Pure helpers for the People sheet, tested on their own.
enum PeopleSheetLogic {
    /// People whose name, handle, email, phone or organization contains every word of the query.
    static func filter(_ people: [Person], query: String) -> [Person] {
        let words = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "@")) }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return people }
        return people.filter { p in
            let hay = [p.name, p.handle, p.email, p.phone, p.organization].joined(separator: " ").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }
}

/// The People sheet (header menu → People): everyone, with an avatar, their name and how many open items they are
/// on. Tap one for their details and their items. + adds a person.
struct PeopleView: View {
    var sel: Selection
    @Environment(\.modelContext) private var ctx
    @Query(sort: [SortDescriptor(\WorkspaceFile.path)]) private var files: [WorkspaceFile]
    @Query(sort: [SortDescriptor(\Node.position), SortDescriptor(\Node.createdAt)]) private var nodes: [Node]
    @State private var query = ""
    /// The person opened from outside the list (a chip on an item) or just added.
    @State private var pushed: String? = nil
    @State private var adding = false
    @State private var newName = ""

    private var store: Store { Store(ctx) }

    var body: some View {
        let dir = PeopleDirectory(files: files, nodes: nodes)
        let shown = PeopleSheetLogic.filter(dir.people, query: query)
        List {
            if dir.people.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No people yet").font(.headline)
                    Text("Add someone with +, or type @name in an item. Then attach people to items from the person button in an open item.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }
            ForEach(shown) { p in
                NavigationLink(value: p.handle) {
                    HStack(spacing: 12) {
                        PersonAvatar(person: p, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.displayName).font(.body.weight(.medium))
                            Text(subtitle(p, dir: dir)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        let open = openCount(p.handle)
                        if open > 0 {
                            Text("\(open)").font(.caption.monospacedDigit().weight(.semibold))
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(Color.ink.opacity(0.08)))
                                .accessibilityLabel(open == 1 ? "1 open item" : "\(open) open items")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .searchable(text: $query, prompt: "Search people")
        .navigationTitle("People")
        .navigationDestination(for: String.self) { handle in PersonDetail(handle: handle, sel: sel) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { newName = ""; adding = true } label: { Label("Add Person", systemImage: "plus") }
            }
        }
        .alert("New person", isPresented: $adding) {
            TextField("Name", text: $newName)
            Button("Add") {
                if let p = store.addPerson(name: newName) { store.save(); pushed = p.handle }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Their tag is made from the name (@first-name); it can be changed after.") }
        .navigationDestination(item: $pushed) { handle in PersonDetail(handle: handle, sel: sel) }
        .onAppear {
            if let h = sel.personHandle { sel.personHandle = nil; pushed = h }
        }
    }

    private func subtitle(_ p: Person, dir: PeopleDirectory) -> String {
        var parts = [p.tag]
        if !p.organization.isEmpty { parts.append(p.organization) }
        if !dir.isStored(p.handle) { parts.append("tagged only") }
        return parts.joined(separator: " \u{00B7} ")
    }
    private func openCount(_ handle: String) -> Int { nodes.filter { $0.state != .done && $0.people.contains(handle) }.count }
}

/// One person: their avatar (tap to set a photo), name, tag, details and notes, and the items they are on. Edits
/// are saved as they are made. A person who is only tagged on items so far is put on file by the first edit.
struct PersonDetail: View {
    let handle: String
    var sel: Selection
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\WorkspaceFile.path)]) private var files: [WorkspaceFile]
    @Query(sort: [SortDescriptor(\Node.position), SortDescriptor(\Node.createdAt)]) private var nodes: [Node]
    @State private var draft: Person? = nil
    @State private var handleText = ""
    @State private var handleProblem: String? = nil
    @State private var pickedPhoto: PhotosPickerItem? = nil
    @State private var askDelete = false
    @State private var showDone = false

    private var store: Store { Store(ctx) }

    var body: some View {
        let dir = PeopleDirectory(files: files, nodes: nodes)
        let current = draft ?? dir.person(handle) ?? Person(handle: handle)
        let items = nodes.filter { $0.people.contains(current.handle) }
        let open = items.filter { $0.state != .done }
        let done = items.filter { $0.state == .done }
        Form {
            Section {
                HStack {
                    Spacer()
                    VStack(spacing: 8) {
                        PhotosPicker(selection: $pickedPhoto, matching: .images) {
                            PersonAvatar(person: current, size: 96)
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: "camera.fill").font(.system(size: 12)).foregroundStyle(.white)
                                        .padding(6).background(Circle().fill(Color.black.opacity(0.55)))
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(current.photo == nil ? "Add a photo" : "Change the photo")
                        if current.photo != nil {
                            Button("Remove Photo") { edit { $0.photo = nil } }.font(.caption)
                        }
                    }
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }
            Section("Name") {
                TextField("Name", text: binding(\.name))
                HStack(spacing: 2) {
                    Text("@").foregroundStyle(.secondary)
                    TextField("tag", text: $handleText)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .onSubmit { commitHandle(current) }
                    if Person.cleanHandle(handleText) != current.handle {
                        Button("Change") { commitHandle(current) }.font(.caption)
                    }
                }
                if let handleProblem { Text(handleProblem).font(.caption).foregroundStyle(.red) }
            }
            Section("Details") {
                TextField("Email", text: binding(\.email))
                    #if os(iOS)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never)
                    #endif
                TextField("Phone", text: binding(\.phone))
                    #if os(iOS)
                    .keyboardType(.phonePad)
                    #endif
                TextField("Organization", text: binding(\.organization))
                if let u = URL(string: "mailto:" + current.email.trimmingCharacters(in: .whitespaces)), current.email.contains("@") {
                    Link(destination: u) { Label("Email", systemImage: "envelope") }
                }
                if let u = URL(string: "tel:" + current.phone.filter { $0.isNumber || $0 == "+" }), current.phone.contains(where: \.isNumber) {
                    Link(destination: u) { Label("Call", systemImage: "phone") }
                }
            }
            Section("Notes") {
                TextField("Notes", text: binding(\.notes), axis: .vertical).lineLimit(3...10)
            }
            Section(open.isEmpty ? "No open items" : "Items (\(open.count))") {
                ForEach(open) { n in itemRow(n) }
                if !done.isEmpty {
                    DisclosureGroup("Done (\(done.count))", isExpanded: $showDone) {
                        ForEach(done) { n in itemRow(n) }
                    }
                }
            }
            if dir.isStored(current.handle) {
                Section {
                    Button("Delete Person", role: .destructive) { askDelete = true }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(current.displayName)
        .onAppear { handleText = current.handle }
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            pickedPhoto = nil
            Task { @MainActor in
                if let raw = try? await item.loadTransferable(type: Data.self), let jpeg = AttachmentImage.downscaled(raw, maxPixel: 256) {
                    edit { $0.photo = jpeg }
                }
            }
        }
        .confirmationDialog("Delete \(current.displayName)?", isPresented: $askDelete, titleVisibility: .visible) {
            Button("Delete and Remove from Items", role: .destructive) { store.deletePerson(current.id, untag: true); store.save(); dismiss() }
            Button("Delete, Keep Tags on Items") { store.deletePerson(current.id, untag: false); store.save(); dismiss() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(items.isEmpty ? "Their details and photo are removed." : "They are tagged on \(items.count) item\(items.count == 1 ? "" : "s").")
        }
    }

    @ViewBuilder private func itemRow(_ n: Node) -> some View {
        Button {
            let id = n.id
            sel.open(id)
        } label: {
            HStack {
                Image(systemName: n.state == .done ? "checkmark.circle.fill" : "circle").foregroundStyle(Color.ink.opacity(0.4))
                VStack(alignment: .leading, spacing: 1) {
                    Text(n.title.isEmpty ? "Untitled" : n.title).foregroundStyle(Color.ink).strikethrough(n.state == .done).lineLimit(2)
                    if let due = n.due { Text(due.agendaLabel).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The person as on file (or as tagged), with `patch` applied, saved.
    private func edit(_ patch: (inout Person) -> Void) {
        let dir = store.peopleDirectory()
        var p = draft ?? dir.person(handle) ?? Person(handle: handle)
        patch(&p)
        draft = p
        if !dir.isStored(p.handle) && store.storedPeople().first(where: { $0.id == p.id }) == nil {
            // Tagged only until now: put them on file under the same handle, keeping this person's id.
            store.writeFile(Person.shelfID, p.path, p.json)
        } else {
            store.updatePerson(p)
        }
        store.save()
    }
    private func binding(_ key: WritableKeyPath<Person, String>) -> Binding<String> {
        Binding(get: {
            (draft ?? PeopleDirectory(files: files, nodes: nodes).person(handle) ?? Person(handle: handle))[keyPath: key]
        }, set: { v in edit { $0[keyPath: key] = v } })
    }
    private func commitHandle(_ current: Person) {
        let h = Person.cleanHandle(handleText)
        guard h != current.handle else { handleProblem = nil; return }
        if h.isEmpty { handleProblem = "A tag needs a letter or digit."; return }
        if Tags.holders.contains(h) { handleProblem = "@\(h) sets who holds an item; pick another."; return }
        var p = current
        let wasStored = store.storedPeople().contains { $0.id == p.id }
        if !wasStored {
            // Tagged only: put them on file first, so the rename finds the old tag.
            store.writeFile(Person.shelfID, p.path, p.json)
        }
        p.handle = h
        guard store.updatePerson(p) else { handleProblem = "Someone else has @\(h)."; return }
        store.save()
        draft = p
        handleText = h
        handleProblem = nil
    }
}
