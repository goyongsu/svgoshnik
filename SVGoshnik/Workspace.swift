import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct TagWorkRequest: Identifiable {
    enum Kind {
        case assign(Set<UUID>, UUID?)
        case move(Set<UUID>, UUID?)
        case files([URL], UUID?, Bool)
        case definition(UUID?, UUID?) // existing ID, parent ID
    }
    let id = UUID()
    let kind: Kind
}

@MainActor
final class Workspace: ObservableObject {
    @Published var items: [SVGItem] = [] { didSet { invalidateGallery(); reconcilePageSelection() } }
    @Published var selected = Set<UUID>()
    private var selectionSpansPages = false
    @Published var scope: SidebarSelection = .filter(.all) {
        didSet {
            if scope != oldValue {
                invalidateGallery()
                resetGalleryPage()
            }
        }
    }
    @Published private(set) var collections = CollectionTree() { didSet { invalidateGallery(); reconcilePageSelection() } }
    @Published var collapsedCollections: Set<UUID> = []
    @Published private(set) var tags = TagTree() { didSet { invalidateGallery(); reconcilePageSelection() } }
    @Published private(set) var activeTagIDs: Set<UUID> = [] {
        didSet { if activeTagIDs != oldValue { invalidateGallery(); resetGalleryPage() } }
    }
    @Published var collapsedTags: Set<UUID> = []
    @Published var tagRequest: TagWorkRequest?
    private let libraryURL = LocalLibraryStore.defaultURL
    private let optimizationCache = OptimizationCache(libraryURL: LocalLibraryStore.defaultURL)
    private var optimizationQueue = OptimizationQueue()
    private var queuedSettings: [UUID: OptimizationSettings] = [:]
    private var storageBlocked = false
    static let dragType = "app.svgoshnik.svg-selection"

    @Published private(set) var galleryPage = 0
    @Published private(set) var galleryPageSize = GalleryPagination.normalizedSize(
        UserDefaults.standard.object(forKey: "gallery.pageSize") as? Int ?? GalleryPagination.defaultSize)
    @Published var search = "" {
        didSet { if search != oldValue { invalidateGallery(); resetGalleryPage() } }
    }
    @Published var sort: SortMode = .imported {
        didSet { if sort != oldValue { invalidateGallery(); resetGalleryPage() } }
    }
    @Published var sortGzip = true {
        didSet {
            if sortGzip != oldValue {
                invalidateGallery()
                if sort == .savings { resetGalleryPage() }
            }
        }
    }
    @Published var settings = OptimizationSettings.saved() {
        didSet { if settings != oldValue { settings.save() } }
    }
    @Published private(set) var optimizationProfiles = OptimizationProfiles()
    @Published private(set) var activeProfileID: UUID? = UserDefaults.standard.string(forKey: "optimizer.activeProfile.v1").flatMap { UUID(uuidString: $0) }
    private var profileStorageBlocked = false
    @Published var fullPreviewID: UUID?
    
    @Published var progress = 0
    @Published var total = 0
    @Published var busy = false
    @Published var importing = false
    @Published var exporting = false
    @Published private(set) var previewRefreshing = false
    @Published private(set) var previewRevisions: [UUID: Int] = [:]
    @Published var alert: String?
    @Published var pastePresented = false
    @Published var detailPresented = false
    @Published var detailID: UUID?
    private var job: Task<Void, Never>?
    private var generation = UUID()
    private var anchor: UUID?
    init() {
        do { optimizationProfiles = try OptimizationProfiles.load() }
        catch {
            profileStorageBlocked = true
            alert = "Не удалось прочитать пользовательские профили. Исходные данные сохранены. " + error.localizedDescription
        }
        do {
            let snapshot = try LocalLibraryStore.load(from: libraryURL)
            collections = snapshot.tree
            tags = snapshot.tags ?? TagTree()
            var unreadableCache = false
            items = snapshot.files.compactMap { file in
                guard let source = SVGText.decode(file.raw) else { return nil }
                var item = SVGItem(id: file.id, name: file.name, url: file.url, source: source,
                                   raw: file.raw, collectionID: file.collectionID, noun: file.noun, tagIDs: file.tagIDs ?? [])
                do {
                    if let record = try optimizationCache.load(id: file.id, raw: file.raw) {
                        item.output = record.output
                        item.message = record.message
                        item.optimizedWithSettings = record.settingsKey
                        item.optimizedWithEngine = record.engineVersion
                        item.autoQueued = record.status == .queued
                        item.state = record.status == .ready ? .ready : (record.status == .failed ? .failed : .pending)
                    }
                } catch { unreadableCache = true }
                return item
            }
            if unreadableCache { alert = "Часть кэша оптимизации не удалось прочитать. Оригиналы сохранены; запустите оптимизацию вручную." }
            // Only interrupted NEW imports resume. Legacy and completed files are never queued on opening.
            enqueueOptimization(items.filter(\.autoQueued).map(\.id))
        } catch {
            // Never replace an unreadable library with a new empty snapshot.
            storageBlocked = true
            alert = "Не удалось открыть сохранённую библиотеку. Исходный файл сохранён без изменений: \(libraryURL.path)\n\(error.localizedDescription)"
        }
    }

    var matchingProfile: OptimizationProfile? {
        let available = Set(PluginCatalog.all.map(\.id))
        if let activeProfileID, let profile = optimizationProfiles.profile(activeProfileID),
           profile.settings.normalized(available: available) == settings { return profile }
        return optimizationProfiles.sorted.first { $0.settings.normalized(available: available) == settings }
    }
    private func rememberProfile(_ id: UUID?) {
        activeProfileID = id
        if let id { UserDefaults.standard.set(id.uuidString, forKey: "optimizer.activeProfile.v1") }
        else { UserDefaults.standard.removeObject(forKey: "optimizer.activeProfile.v1") }
    }
    private func persistProfiles(_ updated: OptimizationProfiles) throws {
        guard !profileStorageBlocked else {
            throw SVGError.message("Хранилище профилей недоступно. Исходные данные не изменены.")
        }
        try updated.save()
        optimizationProfiles = updated
    }
    private func askProfileName(title: String, initial: String = "") -> String? {
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = "Введите уникальное название профиля оптимизации."
        dialog.addButton(withTitle: "Сохранить")
        dialog.addButton(withTitle: "Отмена")
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        dialog.accessoryView = field
        dialog.window.initialFirstResponder = field
        guard dialog.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }
    func saveOptimizationProfile() {
        guard let name = askProfileName(title: "Сохранить профиль оптимизации") else { return }
        do {
            var updated = optimizationProfiles
            let id = try updated.create(name: name, settings: settings)
            try persistProfiles(updated)
            rememberProfile(id)
        } catch { alert = error.localizedDescription }
    }
    func applyOptimizationProfile(_ id: UUID) {
        guard let profile = optimizationProfiles.profile(id) else { return }
        settings = profile.settings.normalized(available: Set(PluginCatalog.all.map(\.id)))
        rememberProfile(id)
    }
    func renameOptimizationProfile(_ id: UUID) {
        guard let profile = optimizationProfiles.profile(id),
              let name = askProfileName(title: "Переименовать профиль", initial: profile.name) else { return }
        do {
            var updated = optimizationProfiles
            try updated.rename(id, name: name)
            try persistProfiles(updated)
        } catch { alert = error.localizedDescription }
    }
    func replaceOptimizationProfile(_ id: UUID) {
        guard let profile = optimizationProfiles.profile(id) else { return }
        let dialog = NSAlert()
        dialog.messageText = "Обновить профиль «\(profile.name)»?"
        dialog.informativeText = "Сохранённые настройки профиля будут заменены текущими настройками SVGO."
        dialog.addButton(withTitle: "Обновить")
        dialog.addButton(withTitle: "Отмена")
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        do {
            var updated = optimizationProfiles
            try updated.replaceSettings(id, settings: settings)
            try persistProfiles(updated)
            rememberProfile(id)
        } catch { alert = error.localizedDescription }
    }
    func deleteOptimizationProfile(_ id: UUID) {
        guard let profile = optimizationProfiles.profile(id) else { return }
        let dialog = NSAlert()
        dialog.messageText = "Удалить профиль «\(profile.name)»?"
        dialog.informativeText = "SVG и текущие настройки оптимизации не изменятся."
        dialog.addButton(withTitle: "Удалить")
        dialog.addButton(withTitle: "Отмена")
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        do {
            var updated = optimizationProfiles
            updated.remove(id)
            try persistProfiles(updated)
            if activeProfileID == id { rememberProfile(nil) }
        } catch { alert = error.localizedDescription }
    }

    var activeCollection: UUID? {
        if case .collection(let id) = scope { return id }
        return nil
    }
    var scopeTitle: String {
        switch scope {
        case .filter(let filter): return filter.title
        case .unfiled: return "Без коллекции"
        case .origin(let origin): return origin.title
        case .nounSearch: return "Noun Project"
        case .collection(let id): return collections.node(id)?.name ?? "Коллекция"
        }
    }
    // Selection, focus, progress and unrelated UI events do not change the derived lists.
    private var cachedVisible: [SVGItem]?
    private var cachedScoped: [SVGItem]?
    private var cachedTagOrder: [SVGTag]?
    private var cachedCollectionCounts: [UUID: Int] = [:]
    private var cachedTagCounts: [UUID: Int] = [:]
    private var cachedFilterCounts: [GalleryFilter: Int] = [:]
    private var cachedOriginCounts: [SVGOrigin: Int] = [:]
    private var cachedUnfiled: Int?
    private func invalidateGallery() {
        cachedVisible = nil; cachedScoped = nil; cachedTagOrder = nil
        cachedCollectionCounts.removeAll(); cachedTagCounts.removeAll()
        cachedFilterCounts.removeAll(); cachedOriginCounts.removeAll(); cachedUnfiled = nil
    }
    private var baseScopedItems: [SVGItem] {
        switch scope {
        case .filter(let filter): return items.filter { filter.includes($0) }
        case .unfiled: return items.filter { $0.collectionID == nil }
        case .origin(let origin): return items.filter { $0.origin == origin }
        case .nounSearch: return []
        case .collection(let id):
            let ids = collections.branch(id)
            return items.filter { item in item.collectionID.map { ids.contains($0) } ?? false }
        }
    }
    var scopedItems: [SVGItem] {
        if let cachedScoped { return cachedScoped }
        let result = baseScopedItems.filter { matchesTags($0) }
        cachedScoped = result
        return result
    }
    private func matchesTags(_ item: SVGItem) -> Bool { tags.matches(item.tagIDs, filters: activeTagIDs) }
    var tagRows: [CollectionRow] { tags.rows(collapsed: collapsedTags) }
    var activeTags: [SVGTag] { tags.rows().compactMap { activeTagIDs.contains($0.id) ? tags.node($0.id) : nil } }
    func itemTags(_ item: SVGItem) -> [SVGTag] {
        guard !item.tagIDs.isEmpty else { return [] }
        if cachedTagOrder == nil { cachedTagOrder = tags.rows().compactMap { tags.node($0.id) } }
        return (cachedTagOrder ?? []).filter { item.tagIDs.contains($0.id) }
    }
    func tagCount(_ id: UUID) -> Int {
        if let value = cachedTagCounts[id] { return value }
        let branch = tags.branch(id)
        let source = scope == .nounSearch ? items : baseScopedItems
        let value = source.filter { !branch.isDisjoint(with: $0.tagIDs) }.count
        cachedTagCounts[id] = value
        return value
    }
    func toggleTagFilter(_ id: UUID) {
        guard tags.node(id) != nil else { return }
        if scope == .nounSearch { scope = .filter(.all) }
        if activeTagIDs.contains(id) { activeTagIDs.remove(id) } else { activeTagIDs.insert(id) }
        trimSelection()
    }
    func clearTagFilters() { activeTagIDs = []; trimSelection() }
    func toggleTagBranch(_ id: UUID) {
        if collapsedTags.contains(id) { collapsedTags.remove(id) } else { collapsedTags.insert(id) }
    }
    private func trimSelection() {
        guard !selected.isEmpty || detailID != nil || anchor != nil else { return }
        let ids = Set(pageItems.map(\.id))
        let next = GallerySelection.reconciled(selected, pageIDs: ids, allIDs: selectionSpansPages ? Set(visible.map(\.id)) : ids, acrossPages: selectionSpansPages)
        if selected != next { selected = next }
        if let detailID, !ids.contains(detailID) { self.detailID = nil }
        if let anchor, !ids.contains(anchor) { self.anchor = nil }
    }
    private func snapshot(items: [SVGItem], tree: CollectionTree, tags: TagTree) -> LibrarySnapshot {
        LibrarySnapshot(tree: tree, files: items.map {
            SavedSVG(id: $0.id, name: $0.name, url: $0.url, raw: $0.raw, collectionID: $0.collectionID, noun: $0.noun, tagIDs: $0.tagIDs)
        }, tags: tags)
    }
    private func saveSnapshot(items: [SVGItem], tree: CollectionTree, tags: TagTree) throws {
        guard !storageBlocked else { throw SVGError.message("Библиотека недоступна для записи.") }
        try LocalLibraryStore.save(snapshot(items: items, tree: tree, tags: tags), to: libraryURL)
    }
    func commonTags(for ids: Set<UUID>) -> Set<UUID> {
        let sets = items.filter { ids.contains($0.id) }.map(\.tagIDs)
        guard let first = sets.first else { return [] }
        return sets.dropFirst().reduce(first) { $0.intersection($1) }
    }
    func requestTagEdit(_ ids: Set<UUID>, preselect: UUID? = nil) {
        guard !ids.isEmpty, tagRequest == nil else { return }
        tagRequest = TagWorkRequest(kind: .assign(ids, preselect))
    }
    func requestTagDefinition(existing: UUID? = nil, parent: UUID? = nil) {
        guard tagRequest == nil else { return }
        tagRequest = TagWorkRequest(kind: .definition(existing, parent))
    }
    func saveTagDefinition(existing: UUID?, name: String, color: TagColor, parent: UUID?) throws {
        var next = tags
        if let existing { try next.update(existing, name: name, color: color, parentID: parent) }
        else { _ = try next.create(name: name, color: color, parentID: parent) }
        try saveSnapshot(items: items, tree: collections, tags: next)
        tags = next
        if let parent { collapsedTags.remove(parent) }
        trimSelection()
    }
    func deleteTag(_ id: UUID) {
        guard let tag = tags.node(id) else { return }
        let dialog = NSAlert()
        dialog.messageText = "Удалить тег «\(tag.name)»?"
        dialog.informativeText = "Тег будет снят с файлов. Вложенные теги переместятся уровнем выше. SVG и коллекции останутся."
        dialog.addButton(withTitle: "Удалить тег")
        dialog.addButton(withTitle: "Отмена")
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        var next = tags
        next.remove(id)
        var updated = items
        for index in updated.indices { updated[index].tagIDs.remove(id) }
        do {
            try saveSnapshot(items: updated, tree: collections, tags: next)
            tags = next; items = updated; activeTagIDs.remove(id); collapsedTags.remove(id)
            trimSelection()
        } catch { alert = error.localizedDescription }
    }
    func applyTagAssignment(ids: Set<UUID>, original: Set<UUID>, chosen: Set<UUID>,
                            draft: TagTree, move: Bool = false, collectionID: UUID? = nil,
                            collectionDraft: CollectionImportDraft = CollectionImportDraft()) throws {
        let next = try tags.mergingNewTags(from: draft)
        let nextCollections = try (move ? collectionDraft.resolved(in: collections) : collections)
        if move, let collectionID, nextCollections.node(collectionID) == nil {
            throw SVGError.message("Коллекция больше не существует.")
        }
        let added = chosen.subtracting(original).intersection(next.ids)
        let removed = original.subtracting(chosen)
        var updated = items
        for index in updated.indices where ids.contains(updated[index].id) {
            updated[index].tagIDs.subtract(removed)
            updated[index].tagIDs.formUnion(added)
            if move { updated[index].collectionID = collectionID }
        }
        try saveSnapshot(items: updated, tree: nextCollections, tags: next)
        if move && collections != nextCollections { collections = nextCollections }
        tags = next; items = updated
        if move {
            if let collectionID { reveal(collectionID); scope = .collection(collectionID) }
            else { scope = .unfiled }
            search = ""; clearTagFilters()
            selectMatchingIDs(ids)
        } else { trimSelection() }
    }
    var collectionRows: [CollectionRow] { collections.rows(collapsed: collapsedCollections) }
    var allCollectionRows: [CollectionRow] { collections.rows() }
    var unfiledCount: Int {
        if let cachedUnfiled { return cachedUnfiled }
        let value = items.filter { $0.collectionID == nil && matchesTags($0) }.count
        cachedUnfiled = value; return value
    }
    func collectionCount(_ id: UUID) -> Int {
        if let value = cachedCollectionCounts[id] { return value }
        let ids = collections.branch(id)
        let value = items.filter { item in (item.collectionID.map { ids.contains($0) } ?? false) && matchesTags(item) }.count
        cachedCollectionCounts[id] = value; return value
    }
    var visible: [SVGItem] {
        if let cachedVisible { return cachedVisible }
        let result = computeVisible()
        cachedVisible = result
        return result
    }
    var pagination: GalleryPagination {
        GalleryPagination(total: visible.count, size: galleryPageSize, page: galleryPage)
    }
    var pageItems: ArraySlice<SVGItem> { visible[pagination.range] }

    func setGalleryPage(_ page: Int) {
        let next = GalleryPagination(total: visible.count, size: galleryPageSize, page: page).page
        guard galleryPage != next else { return }
        galleryPage = next
        if selectionSpansPages { trimSelection() } else { clearSelection() }
    }
    func setGalleryPageSize(_ size: Int) {
        let next = GalleryPagination.normalizedSize(size)
        guard next != galleryPageSize else { return }
        galleryPageSize = next
        UserDefaults.standard.set(next, forKey: "gallery.pageSize")
        resetGalleryPage()
    }
    private func resetGalleryPage() {
        if galleryPage != 0 { galleryPage = 0 }
        clearSelection()
    }
    private func reconcilePageSelection() {
        // Avoid forcing a full gallery sort on every background optimization update
        // when there is no selection or later page to validate.
        if galleryPage != 0 {
            let next = pagination.page
            if galleryPage != next {
                galleryPage = next
                if !selectionSpansPages { clearSelection() }
            }
        }
        trimSelection()
    }
    private func showPage(containing id: UUID) {
        if let index = visible.firstIndex(where: { $0.id == id }) {
            setGalleryPage(pagination.page(containing: index))
        }
    }
    private func selectOnPage(_ ids: Set<UUID>) {
        selectionSpansPages = false
        if let first = visible.first(where: { ids.contains($0.id) }) {
            showPage(containing: first.id)
        }
        let onPage = pageItems.filter { ids.contains($0.id) }
        selected = Set(onPage.map(\.id))
        detailID = onPage.first?.id
        anchor = detailID
    }
    private func selectMatchingIDs(_ ids: Set<UUID>) {
        selectOnPage(ids)
        let matching = Set(visible.map(\.id)).intersection(ids)
        if matching.count > selected.count {
            selectionSpansPages = true
            selected = matching
        }
    }
    private func computeVisible() -> [SVGItem] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = scopedItems.filter { item in
            if q.isEmpty || item.name.localizedCaseInsensitiveContains(q) || item.origin.marker.localizedCaseInsensitiveContains(q) { return true }
            if item.noun?.term.localizedCaseInsensitiveContains(q) == true { return true }
            if let id = item.collectionID, collections.path(id).localizedCaseInsensitiveContains(q) { return true }
            return item.tagIDs.contains { tags.path($0).localizedCaseInsensitiveContains(q) }
        }
        switch sort {
        case .imported: return result
        case .name: return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size: return result.sorted { $0.bytes > $1.bytes }
        case .savings: return result.sorted { ($0.savings(gzip: sortGzip) ?? -Double.infinity) > ($1.savings(gzip: sortGzip) ?? -Double.infinity) }
        }
    }
    private func persistLibrary() {
        guard !storageBlocked else {
            alert = "Хранилище не было прочитано. Изменения текущего сеанса не записаны, чтобы не потерять прежние данные."
            return
        }
        do { try saveSnapshot(items: items, tree: collections, tags: tags) }
        catch { alert = "Не удалось сохранить библиотеку: \(error.localizedDescription)" }
    }
    func nounItem(_ iconID: String) -> SVGItem? {
        items.first { $0.noun?.iconID == iconID }
    }
    func originCount(_ origin: SVGOrigin) -> Int {
        if let value = cachedOriginCounts[origin] { return value }
        let value = items.filter { $0.origin == origin && matchesTags($0) }.count
        cachedOriginCounts[origin] = value; return value
    }
    func revealItem(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        if let collectionID = item.collectionID {
            reveal(collectionID)
            scope = .collection(collectionID)
        } else { scope = .unfiled }
        search = ""
        clearTagFilters()
        selectOnPage([id])
    }

    /// Persist the original file and metadata before publishing an imported item.
    /// On a failed snapshot write, remove only the newly created managed file.
    func addNoun(data: Data, info: NounAssetInfo, name: String, collectionID: UUID?,
                 tagIDs: Set<UUID> = [], draft: TagTree? = nil,
                 collectionDraft: CollectionImportDraft = CollectionImportDraft()) throws -> SVGItem {
        guard !storageBlocked else { throw SVGError.message("Библиотека недоступна для записи.") }
        guard nounItem(info.iconID) == nil else { throw SVGError.message("Эта иконка уже находится в библиотеке.") }
        let nextCollections = try collectionDraft.resolved(in: collections)
        if let collectionID, nextCollections.node(collectionID) == nil {
            throw SVGError.message("Выбранная коллекция больше не существует.")
        }
        guard let text = SVGText.decode(data) else { throw SVGError.message("Не удалось прочитать SVG.") }
        let next = try draft.map { try tags.mergingNewTags(from: $0) } ?? tags
        let id = UUID()
        let fileName = NounFilename.name(name, fallback: "icon-" + info.iconID)
        let url = try NounOriginalStore.save(data, id: id, name: fileName)
        let item = SVGItem(id: id, name: fileName, url: url, source: text, raw: data, collectionID: collectionID, noun: info, tagIDs: tagIDs.intersection(next.ids))
        do { try saveSnapshot(items: items + [item], tree: nextCollections, tags: next) }
        catch { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()); throw error }
        if collections != nextCollections { collections = nextCollections }
        tags = next
        items.append(item)
        enqueueNew([item.id])
        return item
    }

    func saveOriginal(_ item: SVGItem) {
        let panel = NSSavePanel()
        panel.title = "Сохранить оригинал SVG"
        panel.nameFieldStringValue = item.name
        panel.allowedContentTypes = [.svg]
        if panel.runModal() == .OK, let url = panel.url {
            do { try item.raw.write(to: url, options: .atomic) }
            catch { alert = error.localizedDescription }
        }
    }
    func toggleCollection(_ id: UUID) {
        if collapsedCollections.contains(id) { collapsedCollections.remove(id) }
        else { collapsedCollections.insert(id) }
    }
    private func reveal(_ id: UUID) {
        var current: UUID? = id
        while let key = current, let node = collections.node(key) {
            collapsedCollections.remove(key)
            current = node.parentID
        }
    }
    private func askName(title: String, initial: String = "") -> String? {
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = "Введите название коллекции."
        dialog.addButton(withTitle: "Сохранить")
        dialog.addButton(withTitle: "Отмена")
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        dialog.accessoryView = field
        dialog.window.initialFirstResponder = field
        guard dialog.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }
    func createCollection(parentID: UUID? = nil, adding itemIDs: Set<UUID> = []) {
        guard let name = askName(title: parentID == nil ? "Новая коллекция" : "Новая вложенная коллекция") else { return }
        do {
            var tree = collections
            let id = try tree.create(name: name, parentID: parentID)
            try saveSnapshot(items: items, tree: tree, tags: tags)
            collections = tree
            reveal(id)
            scope = .collection(id)
            search = ""
            if !itemIDs.isEmpty { moveItems(itemIDs, to: id) }
        } catch { alert = error.localizedDescription }
    }
    func renameCollection(_ id: UUID) {
        guard let item = collections.node(id), let name = askName(title: "Переименовать коллекцию", initial: item.name) else { return }
        do {
            var tree = collections
            try tree.rename(id, to: name)
            collections = tree
            persistLibrary()
        } catch { alert = error.localizedDescription }
    }
    func moveCollection(_ id: UUID, to parentID: UUID?) {
        do {
            var tree = collections
            try tree.move(id, to: parentID)
            collections = tree
            reveal(id)
            trimSelection()
            persistLibrary()
        } catch { alert = error.localizedDescription }
    }
    func removeCollection(_ id: UUID) {
        guard let item = collections.node(id) else { return }
        let dialog = NSAlert()
        dialog.messageText = "Удалить коллекцию «\(item.name)»?"
        dialog.informativeText = "SVG и вложенные коллекции останутся в библиотеке: они переместятся на уровень выше. Файлы на диске не удаляются."
        dialog.addButton(withTitle: "Удалить коллекцию")
        dialog.addButton(withTitle: "Отмена")
        dialog.alertStyle = .warning
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        collections.remove(id)
        collapsedCollections.remove(id)
        for index in items.indices where items[index].collectionID == id { items[index].collectionID = item.parentID }
        if scope == .collection(id) {
            if let parentID = item.parentID { scope = .collection(parentID) }
            else { scope = .unfiled }
        }
        persistLibrary()
    }
    func moveItems(_ ids: Set<UUID>, to collectionID: UUID?) {
        guard !ids.isEmpty, tagRequest == nil else { return }
        if let collectionID, collections.node(collectionID) == nil { alert = "Коллекция не найдена."; return }
        tagRequest = TagWorkRequest(kind: .move(ids, collectionID))
    }
    func dragProvider(for id: UUID) -> NSItemProvider {
        let ids: Set<UUID> = selected.contains(id) ? selected : [id]
        let provider = NSItemProvider()
        let data = (try? JSONEncoder().encode(Array(ids))) ?? Data()
        provider.registerDataRepresentation(forTypeIdentifier: Self.dragType, visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }
    func acceptDrop(_ providers: [NSItemProvider], into collectionID: UUID?, reassignExisting: Bool = true) -> Bool {
        let internalItems = providers.filter { $0.hasItemConformingToTypeIdentifier(Self.dragType) }
        if !internalItems.isEmpty {
            let type = Self.dragType
            // A multi-selection is encoded in one provider; accept multiple providers too.
            let group = DispatchGroup()
            let lock = NSLock()
            var dropped = Set<UUID>()
            for provider in internalItems {
                group.enter()
                _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                    defer { group.leave() }
                    guard let data, let ids = try? JSONDecoder().decode([UUID].self, from: data) else { return }
                    lock.lock(); dropped.formUnion(ids); lock.unlock()
                }
            }
            group.notify(queue: .main) { self.moveItems(dropped, to: collectionID) }
            return true
        }
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in files {
            group.enter()
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                if let data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock(); urls.append(url); lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { self.importURLs(urls, into: collectionID, reassignExisting: reassignExisting) }
        return true
    }
    var readyItems: [SVGItem] { items.filter(\.isReady) }
    var selection: [SVGItem] { items.filter { selected.contains($0.id) } }
    var focused: SVGItem? {
        let displayed = pageItems
        if let detailID, selected.contains(detailID),
           let item = displayed.first(where: { $0.id == detailID }) { return item }
        return displayed.first(where: { selected.contains($0.id) })
    }
    func clearSelection() {
        selectionSpansPages = false
        if !selected.isEmpty { selected.removeAll() }
        if detailID != nil { detailID = nil }
        anchor = nil
    }
    func requestFullPreview() {
        guard !detailPresented, !pastePresented, tagRequest == nil,
              let item = focused else { return }
        fullPreviewID = item.id
    }
    func count(_ filter: GalleryFilter) -> Int {
        if let value = cachedFilterCounts[filter] { return value }
        let value = items.filter { filter.includes($0) && matchesTags($0) }.count
        cachedFilterCounts[filter] = value; return value
    }
    func totals(gzip: Bool) -> (Int, Int) {
        visible.filter(\.isReady).reduce((0,0)) { totals, item in
            let (before,after) = item.sizes(gzip: gzip) ?? (0,0)
            return (totals.0+before, totals.1+after)
        }
    }
    func choose(_ id: UUID, modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        let displayed = pageItems
        guard displayed.contains(where: { $0.id == id }) else { return }
        var next = selected
        if modifiers.contains(.shift), let anchor,
           let a = displayed.firstIndex(where: { $0.id == anchor }),
           let b = displayed.firstIndex(where: { $0.id == id }) {
            next.formUnion(displayed[min(a,b)...max(a,b)].map(\.id))
        } else if modifiers.contains(.command) {
            if next.contains(id) { next.remove(id) } else { next.insert(id) }
            anchor = id
        } else { next = [id]; anchor = id; selectionSpansPages = false }
        let nextDetail = next.contains(id) ? id : (
            detailID.flatMap { next.contains($0) ? $0 : nil } ??
            displayed.first(where: { next.contains($0.id) })?.id
        )
        if selected != next { selected = next }
        if detailID != nextDetail { detailID = nextDetail }
    }
    func selectAll() {
        selectionSpansPages = false
        let displayed = pageItems
        let next = Set(displayed.map(\.id))
        if selected != next { selected = next }
        if detailID.map({ next.contains($0) }) != true { detailID = displayed.first?.id }
        if anchor.map({ next.contains($0) }) != true { anchor = detailID }
    }
    func selectAllResults() {
        guard scope != .nounSearch else { return }
        selectionSpansPages = true
        selected = GallerySelection.all(visible.map(\.id))
        detailID = pageItems.first?.id
        anchor = detailID
    }
    var selectionOutsidePage: Int {
        selected.count - pageItems.filter { selected.contains($0.id) }.count
    }
    func openDetail(_ id: UUID) {
        selectionSpansPages = false
        if selected != [id] { selected = [id] }
        if detailID != id { detailID = id }
        detailPresented = true
    }
    func removeSelection() {
        let ids = selected
        guard !ids.isEmpty else { return }
        if selectionOutsidePage > 0 {
            let dialog = NSAlert()
            dialog.messageText = "Удалить выбранные SVG (\(ids.count))?"
            dialog.informativeText = "Будут удалены также выбранные файлы с других страниц. Исходники в Finder не изменятся."
            dialog.alertStyle = .warning
            dialog.addButton(withTitle: "Удалить")
            dialog.addButton(withTitle: "Отмена")
            guard dialog.runModal() == .alertFirstButtonReturn else { return }
        }
        let updated = items.filter { !ids.contains($0.id) }
        do {
            try saveSnapshot(items: updated, tree: collections, tags: tags)
            clearSelection()
            items = updated
            removeCachedResults(ids)
        } catch { alert = error.localizedDescription }
    }
    func clear() {
        guard !importing else { return }
        let dialog = NSAlert()
        dialog.messageText = "Очистить библиотеку SVG?"
        dialog.informativeText = "Из библиотеки будут удалены все загруженные SVG. Коллекции останутся пустыми. Исходные файлы в Finder не изменятся."
        dialog.addButton(withTitle: "Очистить")
        dialog.addButton(withTitle: "Отмена")
        dialog.alertStyle = .warning
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        let ids = Set(items.map(\.id))
        do {
            try saveSnapshot(items: [], tree: collections, tags: tags)
            job?.cancel(); job = nil; generation = UUID(); optimizationQueue.reset(); queuedSettings.removeAll()
            clearSelection(); items = []; busy = false; total = 0; progress = 0
            removeCachedResults(ids)
        } catch { alert = error.localizedDescription }
    }
    func openFiles() {
        let panel = NSOpenPanel()
        panel.title = "Добавить SVG"
        panel.prompt = "Добавить"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        // Folder selection and mixed file types are allowed; import validates extension.
        if panel.runModal() == .OK { importURLs(panel.urls) }
    }
    func addMarkup(_ markup: String, collectionID: UUID?, tagIDs: Set<UUID>, draft: TagTree,
                   collectionDraft: CollectionImportDraft = CollectionImportDraft()) throws {
        let value = markup.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let nextCollections = try collectionDraft.resolved(in: collections)
        if let collectionID, nextCollections.node(collectionID) == nil { throw SVGError.message("Коллекция больше не существует.") }
        let next = try tags.mergingNewTags(from: draft)
        let item = SVGItem(name: "Untitled.svg", url: nil, source: value, raw: Data(value.utf8),
                           collectionID: collectionID, tagIDs: tagIDs.intersection(next.ids))
        try saveSnapshot(items: items + [item], tree: nextCollections, tags: next)
        if collections != nextCollections { collections = nextCollections }
        tags = next; items.append(item)
        if let collectionID { reveal(collectionID); scope = .collection(collectionID) }
        else if scope != .unfiled { scope = .filter(.all) }
        search = ""; clearTagFilters(); selectOnPage([item.id])
        enqueueNew([item.id])
    }
    func importURLs(_ urls: [URL]) {
        importURLs(urls, into: activeCollection, reassignExisting: activeCollection != nil || scope == .unfiled)
    }
    func importURLs(_ urls: [URL], into destination: UUID?, reassignExisting: Bool = false) {
        guard !urls.isEmpty, !importing, tagRequest == nil else { return }
        tagRequest = TagWorkRequest(kind: .files(urls, destination, reassignExisting))
    }
    func performImport(_ urls: [URL], into destination: UUID?, reassignExisting: Bool,
                       tagIDs: Set<UUID>, draft: TagTree,
                       collectionDraft: CollectionImportDraft = CollectionImportDraft()) throws {
        guard !urls.isEmpty, !importing else { return }
        let nextCollections = try collectionDraft.resolved(in: collections)
        if let destination, nextCollections.node(destination) == nil { throw SVGError.message("Коллекция больше не существует.") }
        let next = try tags.mergingNewTags(from: draft)
        // Commit confirmed definitions before asynchronous I/O so later edits are never overwritten.
        try saveSnapshot(items: items, tree: nextCollections, tags: next)
        if collections != nextCollections { collections = nextCollections }
        tags = next
        importing = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { Self.readURLs(urls) }.value
            importing = false
            let known = Set(items.compactMap { $0.url?.standardizedFileURL.resolvingSymlinksInPath() })
            var batch = Set<URL>()
            let added = result.items.filter { item in
                guard let url = item.url?.standardizedFileURL.resolvingSymlinksInPath() else { return true }
                return !known.contains(url) && batch.insert(url).inserted
            }
            let target: UUID? = destination.flatMap { collections.node($0) == nil ? nil : $0 }
            let validTags = tagIDs.intersection(tags.ids)
            let incomingURLs = Set(result.items.compactMap { $0.url?.standardizedFileURL.resolvingSymlinksInPath() })
            var updated = items
            var moved = Set<UUID>()
            for index in updated.indices {
                if let url = updated[index].url?.standardizedFileURL.resolvingSymlinksInPath(), incomingURLs.contains(url),
                   reassignExisting || !validTags.isEmpty {
                    if reassignExisting { updated[index].collectionID = target }
                    updated[index].tagIDs.formUnion(validTags)
                    moved.insert(updated[index].id)
                }
            }
            let placed = added.map { item -> SVGItem in
                var copy = item
                copy.collectionID = target
                copy.tagIDs = validTags
                return copy
            }
            updated.append(contentsOf: placed)
            if !placed.isEmpty || !moved.isEmpty {
                do { try saveSnapshot(items: updated, tree: collections, tags: tags) }
                catch { alert = error.localizedDescription; return }
                items = updated
                if let target { reveal(target); scope = .collection(target) }
                else if reassignExisting { scope = .unfiled }
                else { scope = .filter(.all) }
                search = ""; clearTagFilters()
                selectOnPage(Set(placed.map(\.id)).union(moved))
                enqueueNew(placed.map(\.id))
            }
            if !result.errors.isEmpty { alert = result.errors.prefix(8).joined(separator: "\n") }
            else if result.items.isEmpty { alert = "В выбранных файлах или папках нет SVG." }
            else if placed.isEmpty && moved.isEmpty { alert = "Эти SVG уже есть в библиотеке." }
        }
    }
    private nonisolated static func readURLs(_ urls: [URL]) -> (items: [SVGItem], errors: [String]) {
        var files: [URL] = []
        var items: [SVGItem] = []
        var errors: [String] = []
        for url in urls {
            var directory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &directory), directory.boolValue {
                let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
                guard let enumerator else { continue }
                for case let file as URL in enumerator {
                    if file.pathExtension.lowercased() == "svg",
                       (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { files.append(file) }
                }
            } else if url.pathExtension.lowercased() == "svg" { files.append(url) }
        }
        for file in files {
            do {
                let data = try Data(contentsOf: file)
                guard let text = SVGText.decode(data) else {
                    throw SVGError.message("Поддерживаются SVG в UTF-8/UTF-16/UTF-32 с BOM.")
                }
                items.append(SVGItem(name: file.lastPathComponent, url: file, source: text, raw: data))
            } catch { errors.append("\(file.lastPathComponent): \(error.localizedDescription)") }
        }
        return (items, errors)
    }
    private func removeCachedResults(_ ids: Set<UUID>) {
        GalleryPreviewCache.shared.remove(ids)
        previewRevisions = previewRevisions.filter { !ids.contains($0.key) }
        for id in ids {
            do { try optimizationCache.remove(id) }
            catch { alert = "Не удалось удалить часть кэша: " + error.localizedDescription }
        }
    }
    private func cache(_ record: CachedOptimization, id: UUID, replacesQueuedMarker: Bool = false) {
        do { try optimizationCache.save(record, id: id) }
        catch {
            // Do not leave an old "queued" marker after a failed result write.
            if replacesQueuedMarker { try? optimizationCache.remove(id) }
            alert = "Не удалось сохранить результат оптимизации: " + error.localizedDescription
        }
    }
    private func enqueueNew(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let newIDs = Set(ids)
        var updated = items
        for index in updated.indices where newIDs.contains(updated[index].id) {
            let item = updated[index]
            cache(CachedOptimization(sourceDigest: CachedOptimization.digest(item.raw), status: .queued), id: item.id)
            updated[index].autoQueued = true
        }
        items = updated
        enqueueOptimization(ids)
    }
    /// Capture the current filtered list before processing; a pending item may
    /// leave the list as soon as its state changes. Never expand to the library.
    var manualOptimizationIDs: [UUID] {
        GallerySelection.actionTargets(visibleIDs: visible.map(\.id), selected: selected, selectionFirst: true)
    }
    var manualOptimizationCount: Int { selected.isEmpty ? visible.count : selected.count }
    var canOptimizeCurrentTarget: Bool { !busy && scope != .nounSearch && manualOptimizationCount > 0 }
    var manualOptimizationTitle: String {
        selected.isEmpty ? "Оптимизировать текущий список" : "Оптимизировать выбранные"
    }
    func restart() {
        guard !busy else { return }
        enqueueOptimization(manualOptimizationIDs)
    }
    func optimizeCurrentScope() {
        guard !busy else { return }
        enqueueOptimization(visible.map(\.id))
    }
    func optimizeSelection() { optimize(ids: selected) }
    func optimize(ids: Set<UUID>) {
        guard !busy, scope != .nounSearch, !ids.isEmpty else { return }
        enqueueOptimization(items.filter { ids.contains($0.id) }.map(\.id))
    }
    func previewSource(_ item: SVGItem, original: Bool) -> String {
        original ? item.source : (item.output?.data ?? item.source)
    }
    func refreshPreviews(ids: Set<UUID>, original: Bool = UserDefaults.standard.bool(forKey: "gallery.original")) {
        guard !previewRefreshing, !busy, scope != .nounSearch else { return }
        let targets = items.filter { ids.contains($0.id) }.map(\.id)
        guard !targets.isEmpty else { return }
        previewRefreshing = true
        Task {
            var refreshed = Set<UUID>()
            for id in targets {
                guard let item = items.first(where: { $0.id == id }) else { continue }
                let slot = GalleryThumbnailSlot(itemID: id, original: original)
                _ = await GalleryPreviewCache.shared.preview(slot: slot, source: previewSource(item, original: original),
                                                              refreshIfChanged: true, force: true)
                refreshed.insert(id)
            }
            // One publication for the batch, and only its affected tiles reload.
            var revisions = previewRevisions
            let existing = Set(items.map(\.id))
            for id in refreshed.intersection(existing) { revisions[id, default: 0] += 1 }
            previewRevisions = revisions
            previewRefreshing = false
        }
    }
    func outdatedCount(engineVersion: String) -> Int {
        let key = settings.cacheKey
        return visible.filter { item in
            item.isReady && (item.optimizedWithSettings != key || item.optimizedWithEngine != engineVersion)
        }.count
    }
    private func enqueueOptimization(_ ids: [UUID]) {
        let count = optimizationQueue.enqueue(ids)
        guard count > 0 else { return }
        // Keep the configuration in force when the job was explicitly queued.
        for id in optimizationQueue.waiting.suffix(count) { queuedSettings[id] = settings }
        if busy { total += count; return }
        total = count; progress = 0; busy = true
        let token = UUID(); generation = token
        job = Task {
            while !Task.isCancelled, generation == token, let id = optimizationQueue.take() {
                let settings = queuedSettings.removeValue(forKey: id) ?? self.settings
                guard let index = items.firstIndex(where: { $0.id == id }) else {
                    optimizationQueue.finish(); progress += 1; continue
                }
                let source = items[index].source, raw = items[index].raw
                items[index].state = .working
                let result: Result<(output: EngineOutput, version: String), Error>
                do { result = .success(try await SVGEngine.shared.optimize(source: source, raw: raw, settings: settings)) }
                catch { result = .failure(error) }
                guard !Task.isCancelled, generation == token else { return }
                if let current = items.firstIndex(where: { $0.id == id }) {
                    var item = items[current]
                    let digest = CachedOptimization.digest(raw)
                    let record: CachedOptimization
                    switch result {
                    case let .success(value):
                        record = CachedOptimization(sourceDigest: digest, status: .ready, output: value.output,
                                                    settingsKey: settings.cacheKey, engineVersion: value.version)
                        item.output = value.output; item.message = nil; item.state = .ready
                        item.optimizedWithSettings = settings.cacheKey; item.optimizedWithEngine = value.version
                    case let .failure(error):
                        record = CachedOptimization(sourceDigest: digest, status: .failed, message: error.localizedDescription)
                        item.output = nil; item.message = error.localizedDescription; item.state = .failed
                        item.optimizedWithSettings = nil; item.optimizedWithEngine = nil
                    }
                    cache(record, id: id, replacesQueuedMarker: item.autoQueued)
                    item.autoQueued = false
                    items[current] = item
                }
                optimizationQueue.finish()
                progress += 1
            }
            if generation == token { busy = false; job = nil }
        }
    }
    func stop() {
        job?.cancel(); job = nil; generation = UUID(); optimizationQueue.reset(); queuedSettings.removeAll()
        busy = false
        var updated = items
        for index in updated.indices {
            if updated[index].autoQueued {
                cache(CachedOptimization(sourceDigest: CachedOptimization.digest(updated[index].raw), status: .pending), id: updated[index].id, replacesQueuedMarker: true)
                updated[index].autoQueued = false
            }
            if updated[index].state == .working {
                // A cancelled manual run keeps its previous result.
                updated[index].state = updated[index].output != nil ? .ready : (updated[index].message != nil ? .failed : .pending)
            }
        }
        items = updated
    }
    func copy(_ item: SVGItem, original: Bool = false) {
        guard let text = original ? item.source : item.output?.data else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
    }
    func export(selectedOnly: Bool, zip: Bool, collectionID: UUID? = nil) {
        let source: [SVGItem]
        if selectedOnly { source = selection }
        else if let collectionID {
            let ids = collections.branch(collectionID)
            source = items.filter { item in (item.collectionID.map { ids.contains($0) } ?? false) && matchesTags(item) }
        } else { source = items }
        let candidates = source.filter(\.isReady)
        guard !candidates.isEmpty, !exporting else { return }
        let destination: URL?
        if zip {
            let panel = NSSavePanel(); panel.title = "Экспорт ZIP"; panel.nameFieldStringValue = "svgoshnik-export.zip"
            panel.allowedContentTypes = [.zip]
            destination = panel.runModal() == .OK ? panel.url : nil
        } else {
            let panel = NSOpenPanel(); panel.title = "Папка экспорта"; panel.prompt = "Экспортировать"
            panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
            destination = panel.runModal() == .OK ? panel.url : nil
        }
        guard let destination else { return }
        exporting = true
        Task {
            let message = await Task.detached(priority: .userInitiated) {
                do { try Exporter.write(candidates, destination: destination, zip: zip); return "Экспортировано файлов: \(candidates.count)." }
                catch { return "Ошибка экспорта: \(error.localizedDescription)" }
            }.value
            exporting = false
            alert = message
        }
    }
}

enum Exporter {
    static func write(_ items: [SVGItem], destination: URL, zip: Bool) throws {
        let manager = FileManager.default
        let temp = manager.temporaryDirectory.appendingPathComponent("svgoshnik-\(UUID().uuidString)", isDirectory: true)
        let folder = zip ? temp : destination
        if zip { try manager.createDirectory(at: temp, withIntermediateDirectories: true) }
        defer { if zip { try? manager.removeItem(at: temp) } }
        var used = Set((try manager.contentsOfDirectory(atPath: folder.path)).map { $0.lowercased() })
        for item in items {
            guard let output = item.output else { continue }
            let stem = (item.name as NSString).deletingPathExtension
            let safe = stem.isEmpty ? "Untitled" : stem.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
            var candidate = safe + ".svg"
            var suffix = 2
            if item.origin == .nounProject {
                candidate = NounFilename.uniqueName(NounFilename.name(item.name), existing: used)
            } else {
                while used.contains(candidate.lowercased()) { candidate = "\(safe)-\(suffix).svg"; suffix += 1 }
            }
            used.insert(candidate.lowercased())
            // No overwriting of original or existing files.
            try Data(output.data.utf8).write(to: folder.appendingPathComponent(candidate), options: .withoutOverwriting)
        }
        if zip {
            let archive = manager.temporaryDirectory.appendingPathComponent("svgoshnik-\(UUID().uuidString).zip")
            defer { try? manager.removeItem(at: archive) }
            let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-c","-k","--norsrc",folder.path,archive.path]
            try process.run(); process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw SVGError.message("Не удалось создать ZIP.") }
            if manager.fileExists(atPath: destination.path) { _ = try manager.replaceItemAt(destination, withItemAt: archive) }
            else { try manager.moveItem(at: archive, to: destination) }
        }
    }
}
