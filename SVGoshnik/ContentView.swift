import SwiftUI
import AppKit

@MainActor
struct ContentView: View {
    @ObservedObject var workspace: Workspace
    @Binding var theme: AppTheme
    let appUpdater: AppUpdateStore
    @StateObject private var engineUpdater = EngineUpdater()
    @StateObject private var nounModel = NounProjectModel()
    @StateObject private var fullPreview = FullPreviewController()
    @AppStorage("gallery.mode") private var mode: ViewMode = .grid
    @AppStorage("gallery.tileSize") private var tileSize = 176.0
    @AppStorage("gallery.background") private var background: PreviewBackground = .checker
    @AppStorage("gallery.original") private var showOriginal = false
    @AppStorage("gallery.gzip") private var gzip = true
    @AppStorage("inspector.visible") private var showInspector = true
    @State private var visibility: NavigationSplitViewVisibility = .all
    @AppStorage("inspector.width") private var inspectorWidth = 320.0
    @State private var resizeStart: Double?
    @State private var dropTarget: SidebarSelection?


    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            sidebar.navigationSplitViewColumnWidth(min: 160, ideal: 190, max: 250)
        } detail: {
            if workspace.scope == .nounSearch {
                NounProjectView(model: nounModel, workspace: workspace)
            } else {
                detailPane
                    .searchable(text: $workspace.search, placement: .toolbar, prompt: "Поиск SVG")
            }
        }
        .navigationTitle("svgoshnik")
        .toolbar {
            // A standalone two-segment control, separate from the file actions.
            ToolbarItem(placement: .primaryAction) {
                ThemeControl(theme: $theme)
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: workspace.openFiles) { Label("Добавить", systemImage: "plus") }.help("Добавить файлы или папки (⌘O)")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { workspace.pastePresented = true } label: { Label("Вставить SVG", systemImage: "clipboard") }.help("Вставить SVG-код")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { workspace.restart() } label: { Label("Оптимизировать", systemImage: "wand.and.stars") }
                    .disabled(!workspace.canOptimizeCurrentTarget)
                    .help("\(workspace.manualOptimizationTitle) (\(workspace.manualOptimizationCount)) — ⌘R")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    if let first = workspace.focused { workspace.openDetail(first.id) }
                } label: { Label("Просмотр", systemImage: "eye") }.disabled(workspace.focused == nil).help("Подробный просмотр (⌘Y)")
            }
            ToolbarItem(placement: .primaryAction) {
                // A native split control: each segment has its own action,
                // accessibility label and enabled state. The system draws the group.
                ControlGroup {
                    Button {
                        workspace.export(selectedOnly: true, zip: false)
                    } label: {
                        Label("Экспорт выбранных в папку", systemImage: "square.and.arrow.up")
                            .labelStyle(.iconOnly)
                            .imageScale(.large)
                            .padding(.horizontal, 4)
                    }
                    .disabled(!workspace.selection.contains(where: \.isReady))
                    .help("Экспорт выбранных готовых SVG в папку…")
                    .accessibilityLabel("Экспорт выбранных SVG в папку")
                    Menu {
                        Button("Все готовые → папка…") { workspace.export(selectedOnly: false, zip: false) }
                        Button("Все готовые → ZIP…") { workspace.export(selectedOnly: false, zip: true) }
                        if let id = workspace.activeCollection {
                            Divider()
                            Button("Коллекция → папка…") { workspace.export(selectedOnly: false, zip: false, collectionID: id) }
                                .disabled(!workspace.scopedItems.contains(where: \.isReady))
                            Button("Коллекция → ZIP…") { workspace.export(selectedOnly: false, zip: true, collectionID: id) }
                                .disabled(!workspace.scopedItems.contains(where: \.isReady))
                        }
                        Divider()
                        Button("Выбранные → папка…") { workspace.export(selectedOnly: true, zip: false) }.disabled(!workspace.selection.contains(where: \.isReady))
                        Button("Выбранные → ZIP…") { workspace.export(selectedOnly: true, zip: true) }.disabled(!workspace.selection.contains(where: \.isReady))
                    } label: {
                        Label("Варианты экспорта", systemImage: "chevron.down")
                            .labelStyle(.iconOnly)
                            .imageScale(.small)
                    }
                    // The segment already has an explicit down-chevron.
                    .menuIndicator(.hidden)
                    .help("Все варианты экспорта SVG")
                    .accessibilityLabel("Варианты экспорта")
                } label: {
                    Label("Экспорт", systemImage: "square.and.arrow.up")
                }
                .disabled(workspace.readyItems.isEmpty || workspace.exporting || workspace.busy)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { showInspector.toggle() } label: { Label("Инспектор", systemImage: "sidebar.right") }
                    .help("Показать или скрыть настройки").disabled(workspace.scope == .nounSearch)
            }
        }
        .frame(minWidth: 930, minHeight: 610)
        .task { await engineUpdater.refresh() }
        .task {
            // The updater never automatically downloads or installs a release.
            await appUpdater.check()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 60 * 60 * 1_000_000_000) }
                catch { break }
                await appUpdater.check()
            }
        }
        .sheet(isPresented: $engineUpdater.presented) { EngineUpdateSheet(updater: engineUpdater, workspace: workspace) }
        .sheet(item: $workspace.tagRequest) { request in TagWorkflowSheet(workspace: workspace, request: request) }
        .sheet(isPresented: $workspace.pastePresented) { PasteSheet(workspace: workspace) }
        .sheet(isPresented: $workspace.detailPresented) {
            DetailView(workspace: workspace, original: showOriginal, background: background)
        }
        .alert("svgoshnik", isPresented: Binding(get: { workspace.alert != nil }, set: { if !$0 { workspace.alert = nil } })) {
            Button("OK") { workspace.alert = nil }
        } message: { Text(workspace.alert ?? "") }
        .onOpenURL { workspace.importURLs([$0]) }
        .onChange(of: gzip, initial: true) { _, value in workspace.sortGzip = value }
        .onChange(of: workspace.fullPreviewID) { _, id in
            guard let id else { return }
            workspace.fullPreviewID = nil
            fullPreview.show(workspace: workspace, id: id, original: showOriginal, background: background)
        }
    }

    private var detailPane: some View {
        // A content-only divider, not an NSSplitView separator extending into the toolbar.
        GeometryReader { geometry in
            let maxInspector = min(390.0, max(270.0, Double(geometry.size.width) - 381.0))
            let width = min(max(inspectorWidth, 270.0), maxInspector)
            HStack(spacing: 0) {
                GalleryView(workspace: workspace, mode: $mode, tileSize: $tileSize, background: $background,
                            showOriginal: showOriginal, gzip: gzip)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // Constrain the gallery to its allocated split-view column.
                    .clipped()
                if showInspector {
                    Color(nsColor: .separatorColor)
                        .frame(width: 1)
                        .clipped()
                        .overlay {
                            Color.clear
                                .frame(width: 9)
                                .contentShape(Rectangle())
                                .onHover { hovering in
                                    (hovering ? NSCursor.resizeLeftRight : NSCursor.arrow).set()
                                }
                                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                    .onChanged { value in
                                        if resizeStart == nil { resizeStart = width }
                                        inspectorWidth = min(max((resizeStart ?? width) - Double(value.translation.width), 270), maxInspector)
                                    }
                                    .onEnded { _ in resizeStart = nil })
                                .help("Изменить ширину параметров")
                        }
                        .zIndex(1)
                    InspectorView(workspace: workspace, engineUpdater: engineUpdater, showOriginal: $showOriginal, gzip: $gzip)
                        .frame(width: CGFloat(width))
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: Binding<SidebarSelection?>(get: { workspace.scope }, set: {
                if let value = $0 { workspace.scope = value }
            })) {
                Section("Библиотека") {
                    ForEach(GalleryFilter.allCases) { filter in
                        HStack {
                            Label(filter.title, systemImage: filter.symbol)
                            Spacer()
                            countText(workspace.count(filter))
                        }.tag(SidebarSelection.filter(filter))
                    }
                }
                Section("Источники") {
                    HStack {
                        Label("Noun Project", systemImage: "globe")
                        Spacer(minLength: 4)
                        if nounModel.searching { ProgressView().controlSize(.mini) }
                    }.tag(SidebarSelection.nounSearch)
                    ForEach(SVGOrigin.allCases) { origin in
                        HStack(spacing: 5) {
                            Label(origin == .manual ? "Вручную" : "Из Noun Project", systemImage: origin == .manual ? "tray.and.arrow.down" : "square.and.arrow.down")
                                .lineLimit(1)
                            Spacer(minLength: 3)
                            countText(workspace.originCount(origin))
                        }.tag(SidebarSelection.origin(origin))
                    }
                }
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "tray")
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 22)
                        Text("Без коллекции").lineLimit(1)
                        Spacer(minLength: 2)
                        countText(workspace.unfiledCount)
                    }
                    .tag(SidebarSelection.unfiled)
                    .background(dropTarget == .unfiled ? Color.accentColor.opacity(0.18) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5))
                    .onDrop(of: [Workspace.dragType, "public.file-url"], isTargeted: targetBinding(.unfiled)) {
                        workspace.acceptDrop($0, into: nil)
                    }
                    .contextMenu {
                        Button("Переместить выбранные сюда") { workspace.moveItems(workspace.selected, to: nil) }
                            .disabled(workspace.selected.isEmpty)
                    }
                    ForEach(workspace.collectionRows) { row in
                        collectionRow(row)
                            .tag(SidebarSelection.collection(row.id))
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text("Коллекции")
                        Spacer(minLength: 4)
                        Button { workspace.createCollection() } label: {
                            Label("Новая коллекция", systemImage: "plus")
                                .labelStyle(.iconOnly)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        // Section headers have a smaller trailing inset than sidebar rows.
                        // Account for that difference so the plus sits near the count column.
                        .padding(.trailing, 8)
                        .help("Создать коллекцию верхнего уровня (⌘⇧N)")
                        .accessibilityLabel("Новая коллекция верхнего уровня")
                    }
                }
                Section {
                    Button { workspace.clearTagFilters() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: workspace.activeTagIDs.isEmpty ? "checkmark.circle.fill" : "tag")
                                .foregroundStyle(workspace.activeTagIDs.isEmpty ? Color.accentColor : Color.secondary)
                                .frame(width: 22)
                            Text("Все теги").lineLimit(1)
                            Spacer(minLength: 2)
                            if !workspace.activeTagIDs.isEmpty {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .help("Сбросить фильтр тегов, не меняя выбранную коллекцию или раздел")
                    ForEach(workspace.tagRows) { row in
                        tagRow(row)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text("Теги")
                        Spacer(minLength: 4)
                        Button { workspace.requestTagDefinition() } label: {
                            Image(systemName: "plus").font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 22).contentShape(Rectangle())
                        }.buttonStyle(.borderless).controlSize(.small).padding(.trailing, 8)
                            .help("Создать новый тег").accessibilityLabel("Новый тег")
                    }
                }
            }
            // NavigationSplitView supplies the native translucent sidebar.
            // Keep gallery selection clipping in the detail pane instead.
            .listStyle(.sidebar)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                AppUpdateLauncher(updater: appUpdater)
                Divider()
                Button { workspace.createCollection(parentID: workspace.activeCollection) } label: {
                    Label(workspace.activeCollection == nil ? "Новая коллекция…" : "Вложенная коллекция…", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.plain)
                Button { workspace.openFiles() } label: { Label("Добавить SVG…", systemImage: "plus.circle") }
                    .buttonStyle(.plain)
                Button { workspace.pastePresented = true } label: { Label("Вставить код…", systemImage: "doc.on.clipboard") }
                    .buttonStyle(.plain)
                Button { workspace.removeSelection() } label: { Label("Удалить выбранные", systemImage: "trash") }
                    .buttonStyle(.plain).disabled(workspace.selected.isEmpty)
                Button { workspace.clear() } label: { Label("Очистить библиотеку", systemImage: "xmark.circle") }
                    .buttonStyle(.plain).disabled(workspace.items.isEmpty || workspace.importing)
            }.font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading).padding(14)
        }
    }

    @ViewBuilder private func tagRow(_ row: CollectionRow) -> some View {
        if let tag = workspace.tags.node(row.id) {
            let selected = workspace.activeTagIDs.contains(tag.id)
            let hasChildren = !workspace.tags.children(of: row.id).isEmpty
            let collapsed = workspace.collapsedTags.contains(row.id)
            HStack(spacing: 8) {
                Button { workspace.toggleTagFilter(row.id) } label: {
                    HStack(spacing: 8) {
                        SidebarTagSymbol(tag: tag, selected: selected).frame(width: 22)
                        Text(verbatim: tag.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 2)
                        if selected { Image(systemName: "checkmark").font(.caption2.weight(.semibold)).foregroundStyle(Color.accentColor) }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                if hasChildren {
                    sidebarDisclosure(collapsed: collapsed, title: "тег") { workspace.toggleTagBranch(row.id) }
                }
                countText(workspace.tagCount(row.id))
            }
            .padding(.leading, CGFloat(min(row.depth, 7)) * 11)
            .padding(.vertical, 2)
            .background(selected ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            .help(workspace.tags.path(row.id) + " · Нажмите для фильтрации; несколько тегов сочетаются по И. Родитель включает вложенные теги.")
            .contextMenu {
                Button("Новый вложенный тег…") { workspace.requestTagDefinition(parent: row.id) }
                Button("Редактировать…") { workspace.requestTagDefinition(existing: row.id) }
                Button("Назначить выбранным SVG…") { workspace.requestTagEdit(workspace.selected, preselect: row.id) }
                    .disabled(workspace.selected.isEmpty)
                Divider()
                Button("Удалить тег…", role: .destructive) { workspace.deleteTag(row.id) }
            }
        }
    }

    private func targetBinding(_ target: SidebarSelection) -> Binding<Bool> {
        Binding(get: { dropTarget == target }, set: { active in
            if active { dropTarget = target }
            else if dropTarget == target { dropTarget = nil }
        })
    }

    private func countText(_ count: Int) -> some View {
        Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }

    private func sidebarDisclosure(collapsed: Bool, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((collapsed ? "Раскрыть " : "Свернуть ") + title)
        .help((collapsed ? "Раскрыть " : "Свернуть ") + title)
    }

    private func collectionRow(_ row: CollectionRow) -> some View {
        let hasChildren = !workspace.collections.children(of: row.id).isEmpty
        let collapsed = workspace.collapsedCollections.contains(row.id)
        return HStack(spacing: 8) {
            Image(systemName: workspace.scope == .collection(row.id) ? "folder.fill" : "folder")
                .foregroundStyle(.secondary).frame(width: 22)
            Text(verbatim: row.collection.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 2)
            if hasChildren {
                sidebarDisclosure(collapsed: collapsed, title: "коллекцию") { workspace.toggleCollection(row.id) }
            }
            countText(workspace.collectionCount(row.id))
        }
        .padding(.leading, CGFloat(min(row.depth, 7)) * 11)
        .contentShape(Rectangle())
        .help(workspace.collections.path(row.id))
        .background(dropTarget == .collection(row.id) ? Color.accentColor.opacity(0.18) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 5))
        .onDrop(of: [Workspace.dragType, "public.file-url"], isTargeted: targetBinding(.collection(row.id))) {
            workspace.acceptDrop($0, into: row.id)
        }
        .contextMenu {
            Button("Новая вложенная коллекция…") { workspace.createCollection(parentID: row.id) }
            Button("Переименовать…") { workspace.renameCollection(row.id) }
            Button("Переместить выбранные сюда") { workspace.moveItems(workspace.selected, to: row.id) }
                .disabled(workspace.selected.isEmpty)
            Menu("Переместить коллекцию") {
                Button("На верхний уровень") { workspace.moveCollection(row.id, to: nil) }
                    .disabled(row.collection.parentID == nil)
                Divider()
                ForEach(workspace.allCollectionRows.filter { !workspace.collections.branch(row.id).contains($0.id) }) { target in
                    Button(workspace.collections.path(target.id)) { workspace.moveCollection(row.id, to: target.id) }
                        .disabled(row.collection.parentID == target.id)
                }
            }
            Divider()
            Button("Удалить коллекцию…", role: .destructive) { workspace.removeCollection(row.id) }
        }
    }

}

@MainActor
struct PasteSheet: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var markup = ""
    @State private var destination: UUID?
    @State private var collectionDraft = CollectionImportDraft()
    @State private var draft: TagTree
    @State private var chosen: Set<UUID>
    @State private var error: String?
    init(workspace: Workspace) {
        self.workspace = workspace
        _destination = State(initialValue: workspace.activeCollection)
        _draft = State(initialValue: workspace.tags)
        _chosen = State(initialValue: workspace.activeTagIDs)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Вставить SVG").font(.title2.weight(.semibold))
            Text("Вставьте разметку SVG из буфера обмена или редактора.").foregroundStyle(.secondary)
            TextEditor(text: $markup).font(.system(.body, design: .monospaced)).frame(minHeight: 210)
                .border(Color(nsColor: .separatorColor))
            CollectionDestinationPicker(workspace: workspace, selected: $destination, draft: $collectionDraft)
            TagSelectionEditor(tree: $draft, chosen: $chosen)
            if let error { Text(error).font(.caption).foregroundStyle(AppPalette.warning) }
            HStack {
                Button("Из буфера обмена") { markup = NSPasteboard.general.string(forType: .string) ?? "" }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Добавить") {
                    do {
                        try workspace.addMarkup(markup, collectionID: destination, tagIDs: chosen, draft: draft, collectionDraft: collectionDraft)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(markup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(22).frame(width: 560).onAppear {
            let value = NSPasteboard.general.string(forType: .string) ?? ""
            if value.contains("<svg") { markup = value }
        }
    }
}

struct DetailView: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var code = false
    @State var original: Bool
    @State private var compare = true
    let background: PreviewBackground

    var body: some View {
        VStack(spacing: 0) {
            if let item = workspace.focused {
                HStack {
                    VStack(alignment: .leading) {
                        HStack(spacing: 6) {
                            Text(item.name).font(.headline).lineLimit(1)
                            OriginTag(origin: item.origin)
                        }
                        if let id = item.collectionID { CollectionLabel(path: workspace.collections.path(id)) }
                        TagStrip(tags: workspace.itemTags(item))
                        if let info = item.noun {
                            Text(verbatim: [info.attribution, info.license].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                .help([info.attribution, info.license].compactMap { $0 }.joined(separator: "\n"))
                        }
                        if let output = item.output {
                            Text("\(output.width.formatted(.number.precision(.fractionLength(0)))) × \(output.height.formatted(.number.precision(.fractionLength(0))))   ·   \(byteText(item.bytes)) → \(byteText(output.byteCount))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Picker("Режим", selection: $code) { Text("Изображение").tag(false); Text("Код").tag(true) }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 166)
                    Toggle("Сравнить", isOn: $compare).toggleStyle(.switch).controlSize(.small)
                    if !compare { Toggle("Оригинал", isOn: $original).toggleStyle(.switch).controlSize(.small) }
                    Button("Готово") { dismiss() }.keyboardShortcut(.cancelAction)
                }.padding(16)
                Divider()
                if compare {
                    HSplitView {
                        pane(item, original: true).frame(minWidth: 250)
                        pane(item, original: false).frame(minWidth: 250)
                    }
                } else { pane(item, original: original) }
                Divider()
                HStack {
                    if let message = item.message { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(AppPalette.error).lineLimit(2) }
                    if let page = item.noun?.permalink { Link("Источник", destination: page).font(.caption) }
                    Spacer()
                    Button("Сохранить оригинал…") { workspace.saveOriginal(item) }
                    Button("Копировать оригинал") { workspace.copy(item, original: true) }
                    Button("Копировать результат") { workspace.copy(item) }.disabled(!item.isReady)
                }.padding(12)
            } else {
                ContentUnavailableView("Файл не выбран", systemImage: "doc")
                Button("Закрыть") { dismiss() }.padding()
            }
        }.frame(minWidth: 770, idealWidth: 920, minHeight: 500, idealHeight: 620)
    }
    private func pane(_ item: SVGItem, original: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(original ? "Оригинал" : "Результат").font(.subheadline.weight(.semibold)).padding(12)
            Divider()
            if !original && !item.isReady {
                ContentUnavailableView(item.state == .failed ? "Ошибка оптимизации" : "Результат ещё не готов",
                    systemImage: item.state == .failed ? "exclamationmark.triangle" : "clock",
                    description: Text(item.message ?? "Дождитесь обработки файла."))
            } else if code {
                ScrollView([.horizontal, .vertical]) {
                    Text(original ? item.source : item.output?.data ?? "")
                        .font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
            } else {
                SVGArtwork(item: item, original: original, background: background, inset: 30)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
