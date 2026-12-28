import SwiftUI
import SwiftData

struct DepsPicker: View {
    @Environment(\.modelContext) private var ctx
    @Bindable var node: Node
    var body: some View {
        let s = Store(ctx)
        let candidates = s.descendants(of: s.project(of: node).id).filter { $0.id != node.id }
        DisclosureGroup("Depends on (\(node.deps.count))") {
            ForEach(candidates) { c in
                Toggle(c.title.isEmpty ? "(untitled)" : c.title, isOn: Binding(get: { node.deps.contains(c.id) }, set: { on in
                    s.update(node) { n in if on { n.deps.append(c.id) } else { n.deps.removeAll { $0 == c.id } } }; s.save()
                }))
            }
        }
    }
}

struct CalendarLinkPicker: View {
    @Environment(\.modelContext) private var ctx
    @Bindable var node: Node
    @State private var calendars: [(id: String, title: String)] = []
    var body: some View {
        DisclosureGroup("Calendars that propose prep tasks (\(node.calendarIDs.count))") {
            ForEach(calendars, id: \.id) { c in
                Toggle(c.title, isOn: Binding(get: { node.calendarIDs.contains(c.id) }, set: { on in
                    Store(ctx).update(node) { n in if on { n.calendarIDs.append(c.id) } else { n.calendarIDs.removeAll { $0 == c.id } } }; Store(ctx).save()
                }))
            }
        }
        .task { if await CalendarService.shared.requestAccess() { calendars = await CalendarService.shared.calendars() } }
    }
}

struct ActivityLine: View {
    @Environment(\.modelContext) private var ctx
    let entry: ActivityEntry
    var body: some View {
        HStack(alignment: .top) {
            Text(entry.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
            Text("\(entry.actorRaw) \(entry.action) \(entry.detail)").font(.caption)
            Spacer()
            if entry.undo != nil && entry.action != HistoryAction.delete { Button("undo") { try? Store(ctx).applyUndo(entry); Store(ctx).save() }.font(.caption2) }
        }
    }
}

// MARK: - Batch by tag

struct BatchView: View {
    @Environment(\.modelContext) private var ctx
    var sel: Selection
    @Query private var all: [Node]   // observed so the view refreshes
    @State private var assignee: Assignee? = nil
    var body: some View {
        let groups = Store(ctx).byTag(assignee: assignee)
        List {
            if groups.isEmpty { Text("No open tasks match.").foregroundStyle(.secondary) }
            ForEach(groups, id: \.tag) { g in
                Section("\(g.tag)  \(g.tasks.count)") {
                    ForEach(g.tasks, id: \.0.id) { t, project in
                        HStack {
                            TodoBox(node: t, touch: 24)
                            VStack(alignment: .leading) { Text(t.title); Text(project.title).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Chip(text: t.assignee.label, color: t.assignee == .ai ? .blue : t.assignee == .shared ? .purple : .green)
                            if let d = t.due { Text(d.dayString).font(.caption).foregroundStyle(d < Date() ? .red : .secondary) }
                        }
                        .contentShape(Rectangle()).onTapGesture { sel.nodeID = t.id }
                    }
                }
            }
        }
        .navigationTitle("Batch by tag")
        .toolbar { Picker("Who", selection: $assignee) { Text("All").tag(Assignee?.none); Text("Mine").tag(Assignee?.some(.human)); Text("AI's").tag(Assignee?.some(.ai)) } }
    }
}

// MARK: - Inbox

struct InboxView: View {
    @Environment(\.modelContext) private var ctx
    var sel: Selection
    @Query(filter: #Predicate<Proposal> { $0.statusRaw == "open" }, sort: [SortDescriptor(\Proposal.createdAt, order: .reverse)]) private var open: [Proposal]
    var body: some View {
        let s = Store(ctx)
        // Recommended tasks are answered in the outline itself, where they would go; the Inbox holds the notices.
        // Items flagged for deletion have their own box at the bottom of the outline.
        let open = self.open.filter { $0.type != .new_task && $0.type != .delete }
        List {
            if open.isEmpty { Text("Nothing pending. Suggestions you ask for on an item appear here.").foregroundStyle(.secondary) }
            ForEach(open) { p in
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(p.typeRaw.replacingOccurrences(of: "_", with: " ")) · \(s.node(p.projectID)?.title ?? "")").font(.caption).foregroundStyle(.secondary).textCase(.uppercase)
                    Text(p.summary)
                    if p.type == .decompose, let subs = p.payload["subtasks"] as? [[String: Any]] {
                        Text(subs.map { "• \($0["title"] ?? "") (\($0["assignee"] ?? "ai"))" }.joined(separator: "\n")).font(.caption.monospaced())
                    }
                    HStack {
                        Button(p.isInformational ? "Acknowledge" : "Accept") { try? s.accept(p); s.save() }.buttonStyle(.borderedProminent)
                        Button("Dismiss") { s.dismiss(p); s.save() }
                        if let id = p.nodeID { Button("Show task") { sel.open(id) } }
                    }
                }.padding(.vertical, 4)
            }
        }
        .navigationTitle("Inbox")
        .toolbar {
            // Dismisses everything in the Inbox at once. Dismissed suggestions are not raised again.
            ToolbarItem(placement: .cancellationAction) {
                Button("Clear All", role: .destructive) { withAnimation { s.dismissAll(open); s.save() } }
                    .disabled(open.isEmpty)
            }
        }
    }
}

// MARK: - Calendar

struct CalendarView: View {
    @Environment(\.modelContext) private var ctx
    var sel: Selection
    @Query private var all: [Node]
    @State private var events: [CalendarEvent] = []
    @State private var denied = false
    var body: some View {
        let dueSoon = all.filter { !$0.isProject && $0.state != .done && ($0.due.map { $0 < Date().addingTimeInterval(14 * 86400) } ?? false) }
        let items: [(Date, String, String, UUID?)] = (events.map { ($0.start, $0.allDay ? "all day" : $0.start.formatted(date: .omitted, time: .shortened), $0.title + ($0.location.isEmpty ? "" : " · " + $0.location), nil) }
            + dueSoon.map { ($0.due!, "due", $0.title, $0.id) }).sorted { $0.0 < $1.0 }
        List {
            if denied { Text("Calendar access denied. Enable it in Settings → Privacy → Calendars.").foregroundStyle(.red) }
            if items.isEmpty { Text("No events or due tasks in the next two weeks.").foregroundStyle(.secondary) }
            ForEach(Dictionary(grouping: items, by: { $0.0.dayString }).keys.sorted(), id: \.self) { day in
                Section(day) {
                    ForEach(Array(items.filter { $0.0.dayString == day }.enumerated()), id: \.offset) { _, it in
                        HStack { Text(it.1).font(.caption.weight(.semibold)).frame(width: 60, alignment: .leading); Text(it.2) }
                            .contentShape(Rectangle()).onTapGesture { if let id = it.3 { sel.open(id) } }
                    }
                }
            }
            Section { Text("Tasks with due dates can be added to your calendar from their details. Calendars linked to a project (in the project's details) generate prep-task proposals for upcoming events.").font(.caption).foregroundStyle(.secondary) }
        }
        .navigationTitle("Calendar")
        .task { denied = !(await CalendarService.shared.requestAccess()); events = await CalendarService.shared.events() }
        .refreshable { events = await CalendarService.shared.events() }
    }
}

// MARK: - Digest, Activity, Settings

struct DigestView: View {
    @Environment(\.modelContext) private var ctx
    var sel: Selection
    @Query(filter: #Predicate<Node> { $0.parentID == nil }, sort: [SortDescriptor(\Node.position)]) private var projects: [Node]
    var body: some View {
        let s = Store(ctx)
        List {
            ForEach(projects) { p in
                Section(p.title) {
                    if let d = s.digests(for: p.id).first { Text(d.body).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
                    else { Text("No digest yet.").foregroundStyle(.secondary) }
                }
            }
        }.navigationTitle("Digest")
        // Written when this panel is opened (no model call); nothing writes it in the background.
        .task { for p in projects { try? await ProjectAgent(container: ctx.container, projectID: p.id, provider: AppSettings.shared.makeProvider()).writeDigest() } }
    }
}

struct ActivityView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: [SortDescriptor(\ActivityEntry.createdAt, order: .reverse)]) private var entries: [ActivityEntry]
    var body: some View {
        let s = Store(ctx)
        List(entries.prefix(200)) { a in
            VStack(alignment: .leading) { Text(s.node(a.nodeID)?.title ?? "(deleted)").font(.caption.weight(.semibold)); ActivityLine(entry: a) }
        }.navigationTitle("Activity")
    }
}

struct SettingsView: View {
    @State private var settings = AppSettings.shared
    @State private var key: String = AppSettings.shared.anthropicKey
    var body: some View {
        Form {
            AppearanceSection()
            Section {
                Picker("Provider", selection: $settings.provider) { ForEach(ProviderKind.offered) { Text($0.label).tag($0) } }
                switch settings.provider {
                case .claude:
                    SecureField("Anthropic API key", text: $key).onChange(of: key) { _, v in settings.anthropicKey = v }
                    ClaudeModelSettings(key: key)
                case .local:
                    LocalModelSettings()
                case .apple:
                    EmptyView()
                }
                Toggle("Design guidance for design prompts", isOn: $settings.designGuidance)
            } header: {
                Text("AI")
            } footer: {
                Text(aiFooter)
            }
            RemindersSection()
            CalendarSyncSection()
            Section {
                Toggle("Sync via iCloud", isOn: $settings.iCloudSync)
                SyncStatusView()
            } header: {
                Text("Data")
            } footer: {
                Text("Data stays on this device and, with sync on, in your private iCloud database. Turn sync on on each device; changes take effect at next launch.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .frame(minWidth: 420)
    }

    /// One short note under the AI section, for the chosen provider.
    private var aiFooter: String {
        let common = "The AI acts only on items you hand off or when you choose Recommend tasks. An item\u{2019}s attachments go with it."
        switch settings.provider {
        case .claude:
            return common + " The key is kept in the Keychain and shared through iCloud Keychain. Hand-offs finish even with the app closed."
        case .apple:
            let av = AppleIntelligenceProvider.availability
            return common + " " + (av.available ? "Works on hand-offs while the app is open." : "Apple Intelligence unavailable: \(av.reason)")
        case .local:
            return common + " Runs on this Mac while the app is open; nothing leaves the computer."
        }
    }
}

/// The Claude model to use: the models the key can use, asked of Anthropic, or the built-in list until then.
struct ClaudeModelSettings: View {
    let key: String
    @State private var settings = AppSettings.shared
    @State private var models = ClaudeModels.builtIn
    @State private var status = ""
    var body: some View {
        Picker("Model", selection: $settings.claudeModel) {
            if !models.contains(where: { $0.id == settings.claudeModel }) { Text(settings.claudeModel).tag(settings.claudeModel) }
            ForEach(models) { Text($0.name).tag($0.id) }
        }
        // Asked again when the key changes, once typing has paused.
        .task(id: key) { await load() }
        if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
    }
    private func load() async {
        guard !key.isEmpty else { models = ClaudeModels.builtIn; status = ""; return }
        try? await Task.sleep(for: .milliseconds(600))
        if Task.isCancelled { return }
        do {
            let found = try await ClaudeModels.fetch(apiKey: key)
            if Task.isCancelled { return }
            models = found.isEmpty ? ClaudeModels.builtIn : found
            status = ""
        } catch {
            if Task.isCancelled { return }
            models = ClaudeModels.builtIn
            status = "Could not load the model list: \(error.localizedDescription)"
        }
    }
}

/// The local model server on this Mac: its address, the model to use, and whether it answers.
struct LocalModelSettings: View {
    @State private var settings = AppSettings.shared
    @State private var models: [String] = []
    @State private var status = ""
    @State private var failed = false
    var body: some View {
        TextField("Server", text: $settings.localBaseURL, prompt: Text(LocalProvider.defaultBaseURL))
            .autocorrectionDisabled()
            .onSubmit { Task { await check() } }
        if models.isEmpty {
            TextField("Model", text: $settings.localModel, prompt: Text("e.g. qwen3:14b"))
                .autocorrectionDisabled()
        } else {
            Picker("Model", selection: $settings.localModel) {
                if !models.contains(settings.localModel) { Text(settings.localModel.isEmpty ? "Choose\u{2026}" : settings.localModel).tag(settings.localModel) }
                ForEach(models, id: \.self) { Text($0).tag($0) }
            }
        }
        Button("Check server") { Task { await check() } }
        if !status.isEmpty { Text(status).font(.caption).foregroundStyle(failed ? Color.red : .secondary).fixedSize(horizontal: false, vertical: true) }
        Text("Ollama, or LM Studio at http://localhost:1234/v1.").font(.caption).foregroundStyle(.secondary)
            .task { await check() }
    }
    private func check() async {
        do {
            models = try await LocalProvider.models(baseURL: settings.localBaseURL)
            failed = models.isEmpty
            status = models.isEmpty ? "The server answered but has no models. Download one first (for Ollama: ollama pull <model>)." : "Server found: \(models.count) model\(models.count == 1 ? "" : "s")."
            if settings.localModel.isEmpty, let first = models.first { settings.localModel = first }
        } catch { models = []; failed = true; status = error.localizedDescription }
    }
}

/// Whether iCloud sync is working on this device: the account, the last exchange each way, and the last error.
struct SyncStatusView: View {
    @State private var sync = CloudSync.shared
    @State private var settings = AppSettings.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            switch sync.mode {
            case .off where settings.iCloudSync: line("Sync turns on at next launch.")
            case .off: EmptyView()
            case .failed(let why): line("Sync could not start; this device is using local data only. \(why)", bad: true)
            case .on:
                line(sync.account)
                line("Last sent: " + (sync.lastExport.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "not yet"))
                line("Last received: " + (sync.lastImport.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "not yet"))
                if let e = sync.lastError { line("Error: " + e, bad: true) }
            }
            if !settings.iCloudSync && sync.mode != .off { line("Sync turns off at next launch.") }
        }
        .task { if sync.mode == .on { await sync.refreshAccount() } }
    }
    private func line(_ s: String, bad: Bool = false) -> some View {
        Text(s).font(.caption).foregroundStyle(bad ? Color.red : .secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}

/// Choose the calendar that calendared items are added to. Access is asked for here, when the user connects one.
struct CalendarSyncSection: View {
    @State private var settings = AppSettings.shared
    @State private var calendars: [(id: String, title: String)] = []
    @State private var connected = CalendarService.authorized
    @State private var denied = false
    var body: some View {
        Section {
            if connected {
                Picker("Add calendared items to", selection: $settings.syncCalendarID) {
                    Text("None").tag("")
                    ForEach(calendars, id: \.id) { Text($0.title).tag($0.id) }
                }
            } else {
                Button("Connect a calendar\u{2026}") {
                    Task { if await CalendarService.shared.requestAccess() { connected = true; calendars = await CalendarService.shared.writableCalendars() } else { denied = true } }
                }
                if denied { Text("Calendar access was not granted. Allow it in Settings \u{2192} Privacy \u{2192} Calendars.").font(.caption).foregroundStyle(.red) }
            }
        } header: {
            Text("Calendar")
        } footer: {
            Text("Dated items are added to this calendar and kept up to date. Nothing else is changed.")
        }
        .task { if connected { calendars = await CalendarService.shared.writableCalendars() } }
    }
}

/// Notifications for dated items. Permission is asked for here, when the user turns them on.
struct RemindersSection: View {
    @State private var settings = AppSettings.shared
    @State private var denied = false
    var body: some View {
        Section {
            Toggle("Notify when dated items are due", isOn: Binding(get: { settings.remindersOn }, set: { on in
                guard on else { settings.remindersOn = false; return }
                Task { @MainActor in if await Reminders.requestAccess() { settings.remindersOn = true; denied = false } else { denied = true } }
            }))
            if settings.remindersOn {
                Picker("Items with a time", selection: $settings.reminderLeadMinutes) {
                    Text("At the time").tag(0)
                    ForEach([5, 15, 30, 60, 120], id: \.self) { m in Text(m < 60 ? "\(m) min before" : "\(m / 60) hr before").tag(m) }
                }
                Picker("All-day items", selection: $settings.allDayReminderHour) {
                    ForEach(5...12, id: \.self) { h in Text(Self.hourLabel(h)).tag(h) }
                }
            }
            if denied { Text("Notifications are off for Schrodinger's Tasks. Allow them in Settings \u{2192} Notifications.").font(.caption).foregroundStyle(.red) }
        } header: {
            Text("Notifications")
        } footer: {
            Text("One notification per undone dated item. The app icon shows how many are due today or overdue.")
        }
    }
    private static func hourLabel(_ h: Int) -> String {
        (Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date()) ?? Date()).formatted(date: .omitted, time: .shortened)
    }
}

/// Color scheme, typeface, tile shape and outline sounds. Outline or Console is not chosen here: the nav and the menu
/// switch it.
struct AppearanceSection: View {
    @State private var look = Appearance.shared
    /// The list of color schemes is open under the Colors row.
    @State private var choosingColors = false
    /// The palettes to start the custom colors from are listed.
    @State private var choosingStart = false
    var body: some View {
        Section {
            if look.displayMode == .console {
                Picker("Tile shape", selection: $look.tileShape) { ForEach(ConsoleTileShape.allCases) { Text($0.label).tag($0) } }
            }
            Toggle("Suggest short titles", isOn: $look.suggestTitles)
            HStack(spacing: 4) {
                colorsRow
                // The palette showing can be kept from here, without opening the list.
                if let s = look.suite { heart(s) }
            }
            .task { await look.loadWebPalettes() }
            Toggle("New palette every day", isOn: $look.rotates).disabled(look.palette == .custom)
            if choosingColors {
                paletteList(id: "use") { s in paletteRow(s) }
                listTitle("Your own")
                schemeRow("Custom", colors: look.customPalette.contexts, canvas: nil, on: look.palette == .custom) { look.palette = .custom }
                if look.webPalettes.isEmpty {
                    Text("Built-in palettes, until the list from the web is downloaded.").font(.caption).foregroundStyle(.secondary)
                } else if let source = URL(string: WebPalettes.source) {
                    Link("Palettes: top of COLOURlovers, by nice-color-palettes", destination: source).font(.caption)
                }
            }
            if look.palette == .custom {
                // Rows with swatches, not a menu: made-up names repeat, and a menu can't show which are hearted.
                Button { withAnimation { choosingStart.toggle() } } label: {
                    HStack {
                        Text("Start from a palette")
                        Spacer()
                        Image(systemName: "chevron.down").font(.caption).foregroundStyle(.secondary)
                            .rotationEffect(.degrees(choosingStart ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(choosingStart ? "Hides the palettes" : "Shows the palettes")
                if choosingStart {
                    paletteList(id: "start") { s in
                        schemeRow(s.name, colors: Palette(s).contexts, canvas: s.canvas, on: false) { look.copyToCustom(s) }
                    }
                }
                ForEach(0..<Palette.contextCount, id: \.self) { i in
                    ColorPicker("Level \(i + 1) color", selection: contextBinding(i), supportsOpacity: false)
                }
                // The color a tag or focus (Mine, AI, Review…) takes in the search bar while it is on.
                ColorPicker("Selected tag or focus color", selection: selectedBinding, supportsOpacity: false)
                if look.customSelected != nil {
                    Button("Use the level 2 color for selections") { look.customSelected = nil }
                }
            }
            Picker("Font", selection: $look.font) {
                ForEach(AppFontFamily.allCases) { f in Text(f.label).font(f.font(.body)).tag(f) }
            }
            Toggle("Sounds when moving items", isOn: $look.sounds)
        } header: {
            Text("Appearance")
        } footer: {
            if look.colorScheme == .dark { Text("This palette keeps the app dark.") }
            else if look.colorScheme == .light { Text("This palette keeps the app light.") }
        }
    }
    /// The current scheme; a tap opens or closes the list of schemes below it. A list in the page rather than a pop-up
    /// menu, because a menu shows only text and symbols and the schemes are chosen by their swatches.
    private var colorsRow: some View {
        Button { withAnimation { choosingColors.toggle() } } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Colors")
                    Spacer()
                    Text(look.paletteLabel).foregroundStyle(.secondary)
                    Image(systemName: "chevron.down").font(.caption).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(choosingColors ? 180 : 0))
                }
                HStack(spacing: 8) {
                    SchemeSwatches(colors: look.current.contexts, canvas: look.suite?.canvas)
                    // Set apart at the end: the color of a selected tag or focus.
                    Capsule().fill(look.selectedColor).frame(width: 28, height: 16)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Colors")
        .accessibilityValue(look.paletteLabel)
        .accessibilityHint(choosingColors ? "Hides the color schemes" : "Shows the color schemes")
        .accessibilityAddTraits(.isButton)
    }
    private func listTitle(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }
    /// Every palette on offer: all the hearted ones first, then the day's five (a hearted one of those is in both, so
    /// the hearted group is always whole). `id` keeps the rows of two such lists apart.
    @ViewBuilder
    private func paletteList<Row: View>(id: String, @ViewBuilder row: @escaping (ColorSuite) -> Row) -> some View {
        if !look.hearts.isEmpty {
            listTitle("Hearted")
            ForEach(look.hearts.map { PaletteEntry(id: id + " hearted " + $0.id, suite: $0) }) { row($0.suite) }
        }
        listTitle("New today")
        ForEach(look.newPalettes.map { PaletteEntry(id: id + " new " + $0.id, suite: $0) }) { row($0.suite) }
    }
    private struct PaletteEntry: Identifiable { let id: String; let suite: ColorSuite }
    /// A palette in the list, with its heart.
    private func paletteRow(_ s: ColorSuite) -> some View {
        HStack(spacing: 4) {
            schemeRow(s.name, colors: Palette(s).contexts, canvas: s.canvas, on: look.suite?.id == s.id) { look.choose(s) }
            heart(s)
        }
    }
    /// Keeps the palette in the list for good; tapped again, lets it go.
    private func heart(_ s: ColorSuite) -> some View {
        let on = look.isHearted(s)
        return Button { withAnimation { look.toggleHeart(s) } } label: {
            Image(systemName: on ? "heart.fill" : "heart")
                .foregroundStyle(on ? Color.red : Color.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Heart \(s.name)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
    /// One scheme in the list: its name and its colors. The list stays open after a choice, so schemes can be compared.
    private func schemeRow(_ name: String, colors: [Color], canvas: String?, on: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.caption.weight(.semibold)).opacity(on ? 1 : 0)
                // Large text: the swatches go under the name.
                ViewThatFits(in: .horizontal) {
                    HStack { Text(name).fixedSize(); Spacer(minLength: 8); SchemeSwatches(colors: colors, canvas: canvas) }
                    VStack(alignment: .leading, spacing: 4) { Text(name); SchemeSwatches(colors: colors, canvas: canvas) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
    private var selectedBinding: Binding<Color> {
        Binding(get: { look.selectedColor }, set: { look.customSelected = $0.resolve(in: EnvironmentValues()) })
    }
    private func contextBinding(_ i: Int) -> Binding<Color> {
        Binding(get: { Color(look.customContexts[i]) }, set: { look.customContexts[i] = $0.resolve(in: EnvironmentValues()) })
    }
}

/// A color scheme's colors in level order, on the scheme's own page color when it has one.
struct SchemeSwatches: View {
    let colors: [Color]
    var canvas: String?
    var body: some View {
        HStack(spacing: 1) {
            ForEach(colors.indices, id: \.self) { i in Rectangle().fill(colors[i]).frame(width: 14, height: 16) }
        }
        .padding(4)
        .background(canvas.map(Color.init(hex:)) ?? .clear, in: RoundedRectangle(cornerRadius: 4))
        .accessibilityHidden(true)
    }
}
