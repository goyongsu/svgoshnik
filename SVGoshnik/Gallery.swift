import SwiftUI
import AppKit

@MainActor
struct GalleryView: View {
    @ObservedObject var workspace: Workspace
    @Binding var mode: ViewMode
    @Binding var tileSize: Double
    @Binding var background: PreviewBackground
    let showOriginal: Bool
    let gzip: Bool
    @State private var targeted = false
    @FocusState private var galleryFocused: Bool
    @State private var clickTracker = GalleryClickTracker()

    var body: some View {
        VStack(spacing: 0) {
            galleryBar
            Divider()
            if !workspace.activeTagIDs.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "tag").foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(workspace.activeTags) { tag in
                                Button { workspace.toggleTagFilter(tag.id) } label: {
                                    HStack(spacing: 3) {
                                        TagChip(tag: tag)
                                        Image(systemName: "xmark").font(.system(size: 8)).foregroundStyle(.secondary)
                                    }
                                }.buttonStyle(.plain).help("Снять фильтр: " + workspace.tags.path(tag.id))
                            }
                        }
                    }
                    Button("Сбросить") { workspace.clearTagFilters() }.controlSize(.small)
                }.padding(.horizontal, 14).padding(.vertical, 7)
                Divider()
            }
            if workspace.items.isEmpty { empty }
            else if workspace.visible.isEmpty {
                ContentUnavailableView("Нет файлов", systemImage: "magnifyingglass", description: Text(!workspace.activeTagIDs.isEmpty ? "Нет SVG с выбранными тегами. Измените фильтр или сбросьте его." : (workspace.activeCollection != nil ? "Добавьте SVG или перетащите файлы в коллекцию." : "Попробуйте изменить фильтр или поиск.")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Group {
                    if mode == .grid { grid }
                    else { list }
                }
                // A new page starts at the top in either presentation.
                .id(workspace.galleryPage)
                .id(workspace.galleryPageSize)
                .id(workspace.scope)
                .id(workspace.search)
                .id(workspace.activeTagIDs)
                .id(workspace.sort)
                .clipped()
            }
            Divider()
            paginationBar
            Divider()
            statusBar
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipped()
        .background {
            GallerySelectAllMonitor {
                guard workspace.scope != .nounSearch else { return }
                clickTracker.reset()
                workspace.selectAll()
                galleryFocused = true
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .onChange(of: workspace.galleryPage) { _, _ in clickTracker.reset() }
        .onChange(of: workspace.galleryPageSize) { _, _ in clickTracker.reset() }
        .onChange(of: mode) { _, _ in clickTracker.reset() }
        .onChange(of: workspace.scope) { _, _ in clickTracker.reset() }
        .focusable()
        .focusEffectDisabled()
        .focused($galleryFocused)
        .onKeyPress(.space, phases: .down) { press in
            guard galleryFocused, press.modifiers.isEmpty, workspace.focused != nil else { return .ignored }
            workspace.requestFullPreview()
            return .handled
        }
        .onKeyPress(.escape) {
            guard galleryFocused, !workspace.selected.isEmpty else { return .ignored }
            clickTracker.reset()
            workspace.clearSelection()
            return .handled
        }
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 5]))
                    .padding(6).allowsHitTesting(false)
            }
        }
        .onDrop(of: ["public.file-url"], isTargeted: $targeted) {
            workspace.acceptDrop($0, into: workspace.activeCollection, reassignExisting: workspace.activeCollection != nil || workspace.scope == .unfiled)
        }
    }
    private var galleryBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: workspace.scopeTitle).font(.title2.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                Text("\(workspace.visible.count) файлов").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if mode == .grid {
                Slider(value: $tileSize, in: 116...280, step: 8).frame(width: 86).help("Размер миниатюр: 116–280 пунктов, шаг 8. Меньше — больше файлов на экране; больше — проще рассмотреть детали. Не влияет на SVG.").accessibilityLabel("Размер миниатюр")
            }
            Picker("Вид", selection: $mode) {
                Image(systemName: "square.grid.2x2").tag(ViewMode.grid)
                Image(systemName: "list.bullet").tag(ViewMode.list)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 74).help("Сетка — миниатюры, список — строки с размерами файлов. Только внешний вид галереи.")
            Menu {
                Picker("Сортировка", selection: $workspace.sort) {
                    ForEach(SortMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Divider()
                Picker("Фон предпросмотра", selection: $background) {
                    ForEach(PreviewBackground.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } label: { Image(systemName: "line.3.horizontal.decrease") }
                .menuStyle(.borderlessButton).fixedSize().help("Сортировка: порядок добавления, имя, исходный размер в байтах, экономия (по SVG или gzip). Фон: шахматный автоматически подстраивается под светлые SVG, белый или чёрный — фиксированные варианты. Не меняет SVG.")
        }
        .padding(.horizontal, 18)
        .frame(height: PanelLayout.headerHeight)
    }
    private var empty: some View {
        VStack(spacing: 13) {
            Image(systemName: "scribble.variable").font(.system(size: 54, weight: .light)).foregroundStyle(Color.accentColor)
            Text("Ваши SVG").font(.title2.weight(.semibold))
            Text("Перетащите SVG или папки с файлами сюда.\nОптимизация начнётся автоматически.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            HStack {
                Button("Добавить файлы…", action: workspace.openFiles).buttonStyle(.borderedProminent).controlSize(.large)
                Button("Вставить SVG…") { workspace.pastePresented = true }.controlSize(.large)
            }.padding(.top, 5)
            if workspace.importing { ProgressView().controlSize(.small) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var blankCanvas: some View {
        Rectangle().fill(Color.clear).contentShape(Rectangle())
            .onTapGesture {
                clickTracker.reset()
                workspace.clearSelection()
                if !galleryFocused { galleryFocused = true }
            }
    }
    private var grid: some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: tileSize), spacing: 12)], alignment: .leading, spacing: 13) {
                    ForEach(workspace.pageItems) { item in card(item) }
                }
                .padding(18)
                .frame(minHeight: geometry.size.height, alignment: .top)
                .background { blankCanvas }
            }
        }
    }
    private func previewSource(_ item: SVGItem) -> String {
        workspace.previewSource(item, original: showOriginal)
    }
    private func thumbnail(_ item: SVGItem, inset: CGFloat = 18) -> some View {
        SVGThumbnail(itemID: item.id, source: previewSource(item), name: item.name,
                     background: background, original: showOriginal,
                     focused: workspace.detailID == item.id && workspace.selected.contains(item.id),
                     revision: workspace.previewRevisions[item.id, default: 0], inset: inset)
    }
    private func card(_ item: SVGItem) -> some View {
        let isSelected = workspace.selected.contains(item.id)
        return VStack(alignment: .leading, spacing: 7) {
            thumbnail(item)
                .frame(height: tileSize * 0.72)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(alignment: .topTrailing) {
                    status(item).padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5)).padding(5)
                }
            HStack(spacing: 5) {
                Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle).help(item.name)
                Spacer(minLength: 0)
                OriginTag(origin: item.origin)
            }
            if let id = item.collectionID {
                CollectionLabel(path: workspace.collections.path(id))
            }
            TagStrip(tags: workspace.itemTags(item))
            HStack(spacing: 4) {
                Text(byteText(item.sizes(gzip: gzip)?.0 ?? item.bytes)).foregroundStyle(.secondary)
                if let sizes = item.sizes(gzip: gzip) {
                    Image(systemName: "arrow.right").font(.system(size: 8)).foregroundStyle(.tertiary)
                    Text(byteText(sizes.1)).foregroundStyle(.primary)
                }
                Spacer(minLength: 2)
                if let savings = item.savings(gzip: gzip) {
                    Text(percentText(savings)).fontWeight(.medium).foregroundStyle(savings >= 0 ? AppPalette.success : AppPalette.warning)
                }
            }.font(.system(size: 10)).lineLimit(1).monospacedDigit()
        }
        .padding(8)
        .background {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(nsColor: .windowBackgroundColor))
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.10))
                    }
                }
        }
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isSelected ? Color.accentColor : Color(nsColor: .separatorColor).opacity(0.45), lineWidth: isSelected ? 2 : 1))
        .contentShape(Rectangle())
        .onTapGesture { handleCardClick(item.id) }
        .onDrag { workspace.dragProvider(for: item.id) }
        .contextMenu { contextMenu(item) }
    }
    private var list: some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(workspace.pageItems) { item in
                        listRow(item)
                        Divider().padding(.horizontal, 10)
                    }
                }
                .frame(minHeight: geometry.size.height, alignment: .top)
                .background { blankCanvas }
            }
        }
    }
    private func listRow(_ item: SVGItem) -> some View {
                HStack(spacing: 12) {
                    thumbnail(item, inset: 3)
                        .frame(width: 43, height: 40).clipShape(RoundedRectangle(cornerRadius: 4))
                    VStack(alignment: .leading) {
                        HStack(spacing: 5) {
                            Text(item.name).lineLimit(1)
                            OriginTag(origin: item.origin)
                        }
                        if let id = item.collectionID { CollectionLabel(path: workspace.collections.path(id)) }
                        TagStrip(tags: workspace.itemTags(item))
                        if let message = item.message { Text(message).font(.caption).foregroundStyle(AppPalette.error).lineLimit(1) }
                    }
                    Spacer()
                    Text(byteText(item.sizes(gzip: gzip)?.0 ?? item.bytes)).foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                    Text(item.sizes(gzip: gzip).map { byteText($0.1) } ?? "—").frame(width: 80, alignment: .trailing)
                    Text(item.savings(gzip: gzip).map(percentText) ?? "—").foregroundStyle((item.savings(gzip: gzip) ?? 0) >= 0 ? AppPalette.success : AppPalette.warning).frame(width: 64, alignment: .trailing)
                    status(item).frame(width: 22)
                }
                .font(.system(size: 12)).monospacedDigit().padding(.vertical, 3).padding(.horizontal, 14).contentShape(Rectangle())
                .background {
                    if workspace.selected.contains(item.id) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.accentColor.opacity(0.15))
                            .padding(.horizontal, 4)
                    }
                }
                .onTapGesture { handleCardClick(item.id) }
                .onDrag { workspace.dragProvider(for: item.id) }
                .contextMenu { contextMenu(item) }
    }
    private func handleCardClick(_ id: UUID) {
        let modifiers = NSEvent.modifierFlags.intersection([.command, .shift, .option, .control])
        let second = clickTracker.record(id: id, time: ProcessInfo.processInfo.systemUptime,
                                        position: NSEvent.mouseLocation,
                                        interval: NSEvent.doubleClickInterval, modified: !modifiers.isEmpty)
        // The highlight is applied on the first click, not after a timer.
        if second { workspace.openDetail(id) }
        else { workspace.choose(id, modifiers: modifiers) }
        if !galleryFocused { galleryFocused = true }
    }
    @ViewBuilder private func status(_ item: SVGItem) -> some View {
        switch item.state {
        case .working: ProgressView().controlSize(.mini)
        case .pending: Image(systemName: "clock").foregroundStyle(.secondary).font(.caption)
        case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(AppPalette.success).font(.caption)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(AppPalette.error).font(.caption).help(item.message ?? "Ошибка")
        }
    }
    @ViewBuilder private func contextMenu(_ item: SVGItem) -> some View {
        Button("Просмотреть") { workspace.openDetail(item.id) }
        Button("Полноэкранный просмотр") {
            workspace.choose(item.id, modifiers: [])
            workspace.requestFullPreview()
        }
        Divider()
        let targets = itemIDs(for: item)
        Button(targets.count == 1 ? "Оптимизировать SVG" : "Оптимизировать выбранные (\(targets.count))") {
            workspace.optimize(ids: targets)
        }.disabled(workspace.busy)
        Button(targets.count == 1 ? "Обновить превью" : "Обновить превью выбранных (\(targets.count))") {
            workspace.refreshPreviews(ids: targets, original: showOriginal)
        }.disabled(workspace.previewRefreshing || workspace.busy)
        Divider()
        Button("Копировать оптимизированный SVG") { workspace.copy(item) }.disabled(!item.isReady)
        Button("Копировать исходный SVG") { workspace.copy(item, original: true) }
        Button("Сохранить оригинал…") { workspace.saveOriginal(item) }
        if let info = item.noun {
            if let url = info.permalink { Link("Открыть в Noun Project", destination: url) }
            if let attribution = info.attribution {
                Button("Копировать атрибуцию") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(attribution, forType: .string)
                }
            }
        }
        if let url = item.url { Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
        Divider()
        Button("Теги…") { workspace.requestTagEdit(itemIDs(for: item)) }
        Menu("Переместить в коллекцию") {
            Button("Без коллекции") { workspace.moveItems(itemIDs(for: item), to: nil) }
            Button("Новая коллекция…") {
                workspace.createCollection(parentID: workspace.activeCollection, adding: itemIDs(for: item))
            }
            if !workspace.allCollectionRows.isEmpty { Divider() }
            ForEach(workspace.allCollectionRows) { row in
                Button(workspace.collections.path(row.id)) { workspace.moveItems(itemIDs(for: item), to: row.id) }
            }
        }
        Divider()
        Button("Удалить из проекта", role: .destructive) { workspace.selected = [item.id]; workspace.removeSelection() }
    }
    private func itemIDs(for item: SVGItem) -> Set<UUID> {
        workspace.selected.contains(item.id) ? workspace.selected : [item.id]
    }

    private var paginationBar: some View {
        let pages = workspace.pagination
        let range = pages.range
        return HStack(spacing: 8) {
            Text(range.isEmpty ? "0 из 0" : "\(range.lowerBound + 1)–\(range.upperBound) из \(pages.total)")
                .monospacedDigit()
                .lineLimit(1)
                .help("Диапазон файлов текущей страницы после фильтрации и сортировки")
            Button {
                workspace.selectAllResults()
                galleryFocused = true
            } label: {
                ViewThatFits(in: .horizontal) {
                    Text("Выбрать все").fixedSize()
                    Image(systemName: "checkmark.circle")
                }
            }
            .controlSize(.small)
            .disabled(pages.total == 0)
            .accessibilityLabel("Выбрать все результаты")
            .help("Выбрать все \(pages.total) SVG текущего списка, включая остальные страницы (⌘⇧A)")
            Spacer(minLength: 4)
            HStack(spacing: 3) {
                pageButton("backward.end", help: "Первая страница", page: 0, disabled: pages.page == 0)
                pageButton("chevron.left", help: "Предыдущая страница", page: pages.page - 1, disabled: pages.page == 0)
                Text("\(pages.page + 1) / \(pages.pageCount)")
                    .monospacedDigit().fixedSize()
                    .accessibilityLabel("Страница \(pages.page + 1) из \(pages.pageCount)")
                pageButton("chevron.right", help: "Следующая страница", page: pages.page + 1, disabled: pages.page >= pages.pageCount - 1)
                pageButton("forward.end", help: "Последняя страница", page: pages.pageCount - 1, disabled: pages.page >= pages.pageCount - 1)
            }
            Spacer(minLength: 4)
            Text("На стр.").fixedSize()
            Picker("На странице", selection: Binding(
                get: { workspace.galleryPageSize },
                set: { workspace.setGalleryPageSize($0) }
            )) {
                ForEach(GalleryPagination.sizes, id: \.self) { size in
                    Text("\(size)").tag(size)
                }
            }
            .controlSize(.small)
            .labelsHidden()
            .fixedSize()
            .help("Количество SVG на странице. ⌘A — текущая страница; ⌘⇧A — все результаты текущего списка.")
            .accessibilityLabel("Количество SVG на странице")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .frame(height: 34)
    }

    private func pageButton(_ symbol: String, help: String, page: Int, disabled: Bool) -> some View {
        Button {
            workspace.setGalleryPage(page)
            galleryFocused = true
        } label: {
            Image(systemName: symbol).frame(width: 20, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(disabled)
        .help(help)
        .accessibilityLabel(help)
    }

    private var statusBar: some View {
        let (before, after) = workspace.totals(gzip: gzip)
        return HStack(spacing: 9) {
            if workspace.previewRefreshing && !workspace.busy {
                ProgressView().controlSize(.mini)
                Text("Обновление превью…")
            } else if workspace.busy {
                ProgressView(value: Double(workspace.progress), total: Double(max(1, workspace.total))).frame(width: 90)
                Text("\(workspace.progress)/\(workspace.total)")
                Button { workspace.stop() } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain).help("Остановить очередь")
            } else {
                Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
                Text("\(workspace.visible.filter(\.isReady).count) готово")
            }
            if !workspace.selected.isEmpty {
                Text("·  \(workspace.selected.count) выбрано")
                    .help(workspace.selectionOutsidePage > 0
                          ? "Включая \(workspace.selectionOutsidePage) SVG с других страниц"
                          : "Выбранные SVG текущей страницы")
                if workspace.selectionOutsidePage > 0 {
                    Image(systemName: "square.stack").help("Выделение включает другие страницы")
                        .accessibilityLabel("Выделение включает другие страницы")
                }
            }
            Spacer()
            if before > 0 {
                Text(gzip ? "gzip" : "SVG").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Text("\(byteText(before)) → \(byteText(after))").monospacedDigit()
                Text(percentText(100 * (1 - Double(after)/Double(before)))).fontWeight(.semibold)
                    .foregroundStyle(after <= before ? AppPalette.success : AppPalette.warning)
            }
        }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: PanelLayout.footerHeight)
    }
}


/// Intercept Select All before AppKit's sidebar list can handle it. Text editing,
/// other windows, and sheets retain their native Cmd+A behavior.
@MainActor
private struct GallerySelectAllMonitor: NSViewRepresentable {
    let select: () -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.select = select
        return view
    }
    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.select = select
    }
    static func dismantleNSView(_ nsView: MonitorView, coordinator: ()) {
        nsView.stop()
    }

    final class MonitorView: NSView {
        var select: (() -> Void)?
        private var token: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      window.isKeyWindow, NSApp.modalWindow == nil, window.attachedSheet == nil,
                      !self.isHiddenOrHasHiddenAncestor,
                      !(window.firstResponder is NSTextView), !(window.firstResponder is NSTextField),
                      event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
                      let key = event.charactersIgnoringModifiers?.lowercased(),
                      key == "a" || key == "ф" else { return event }
                self.select?()
                return nil
            }
        }

        func stop() {
            if let token { NSEvent.removeMonitor(token); self.token = nil }
        }
    }
}

struct OriginTag: View {
    let origin: SVGOrigin
    var body: some View {
        Text(origin.marker)
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .foregroundStyle(origin == .nounProject ? TagColor.blue.ink : AppPalette.manualInk)
            .padding(.horizontal, 4).padding(.vertical, 2)
            .background(origin == .nounProject ? TagColor.blue.fill : AppPalette.manualFill, in: RoundedRectangle(cornerRadius: 4))
            .fixedSize()
            .help(origin.title)
            .accessibilityLabel(origin.title)
    }
}
