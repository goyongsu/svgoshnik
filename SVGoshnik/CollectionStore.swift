import Foundation
import CryptoKit

struct SVGCollection: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var parentID: UUID?

    init(id: UUID = UUID(), name: String, parentID: UUID? = nil) {
        self.id = id
        self.name = name
        self.parentID = parentID
    }
}

struct CollectionRow: Identifiable {
    let collection: SVGCollection
    let depth: Int
    var id: UUID { collection.id }
}

enum CollectionError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let value): return value }
    }
}

/// Flat records with parent IDs permit arbitrary nesting and stable identities.
/// This model is Foundation-only, so its hierarchy and disk behavior can be tested independently.
struct CollectionTree: Codable, Equatable {
    private(set) var nodes: [SVGCollection] = []

    func node(_ id: UUID) -> SVGCollection? { nodes.first { $0.id == id } }
    func children(of parentID: UUID?) -> [SVGCollection] {
        nodes.filter { $0.parentID == parentID }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    func branch(_ id: UUID) -> Set<UUID> {
        guard node(id) != nil else { return [] }
        var result: Set<UUID> = [id]
        var pending: [UUID] = [id]
        while let parent = pending.popLast() {
            for child in children(of: parent) where result.insert(child.id).inserted {
                pending.append(child.id)
            }
        }
        return result
    }
    func path(_ id: UUID) -> String {
        var names: [String] = []
        var seen = Set<UUID>()
        var current: UUID? = id
        while let key = current, seen.insert(key).inserted, let item = node(key) {
            names.append(item.name)
            current = item.parentID
        }
        return names.reversed().joined(separator: " / ")
    }
    func rows(collapsed: Set<UUID> = []) -> [CollectionRow] {
        var result: [CollectionRow] = []
        var seen = Set<UUID>()
        func append(parent: UUID?, depth: Int) {
            for collection in children(of: parent) where seen.insert(collection.id).inserted {
                result.append(CollectionRow(collection: collection, depth: depth))
                if !collapsed.contains(collection.id) { append(parent: collection.id, depth: depth + 1) }
            }
        }
        append(parent: nil, depth: 0)
        return result
    }
    @discardableResult
    mutating func create(name: String, parentID: UUID?, id: UUID = UUID()) throws -> UUID {
        let cleaned = try validName(name, parentID: parentID, ignoring: nil)
        guard node(id) == nil else { throw CollectionError.message("Повторяющийся ID.") }
        let item = SVGCollection(id: id, name: cleaned, parentID: parentID)
        nodes.append(item)
        return item.id
    }
    mutating func rename(_ id: UUID, to name: String) throws {
        guard let index = nodes.firstIndex(where: { $0.id == id }) else { return }
        let cleaned = try validName(name, parentID: nodes[index].parentID, ignoring: id)
        nodes[index].name = cleaned
    }
    mutating func move(_ id: UUID, to parentID: UUID?) throws {
        guard let index = nodes.firstIndex(where: { $0.id == id }) else { return }
        if let parentID, branch(id).contains(parentID) {
            throw CollectionError.message("Нельзя переместить коллекцию внутрь самой себя или её потомка.")
        }
        _ = try validName(nodes[index].name, parentID: parentID, ignoring: id)
        nodes[index].parentID = parentID
    }
    /// Deletes the named collection only; children are promoted instead of discarded.
    /// If promotion would collide with a sibling name, add a numeric suffix.
    mutating func remove(_ id: UUID) {
        guard let item = node(id) else { return }
        let childrenIDs = children(of: id).map(\.id)
        nodes.removeAll { $0.id == id }
        for childID in childrenIDs {
            guard let index = nodes.firstIndex(where: { $0.id == childID }) else { continue }
            let original = nodes[index].name
            var candidate = original
            var suffix = 2
            while nodes.contains(where: {
                $0.id != childID && $0.parentID == item.parentID && $0.name.caseInsensitiveCompare(candidate) == .orderedSame
            }) {
                candidate = "\(original) (\(suffix))"
                suffix += 1
            }
            nodes[index].name = candidate
            nodes[index].parentID = item.parentID
        }
    }
    func validate() throws {
        let ids = Set(nodes.map(\.id))
        guard ids.count == nodes.count else { throw CollectionError.message("Повторяющиеся ID коллекций.") }
        for item in nodes {
            guard !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  item.parentID.map({ ids.contains($0) }) ?? true else {
                throw CollectionError.message("Повреждённая структура коллекций.")
            }
            var seen: Set<UUID> = [item.id]
            var parent = item.parentID
            while let id = parent {
                guard seen.insert(id).inserted, let record = node(id) else {
                    throw CollectionError.message("Обнаружена циклическая вложенность коллекций.")
                }
                parent = record.parentID
            }
        }
    }
    private func validName(_ input: String, parentID: UUID?, ignoring id: UUID?) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw CollectionError.message("Введите название коллекции.") }
        if let parentID, node(parentID) == nil { throw CollectionError.message("Родительская коллекция не найдена.") }
        if nodes.contains(where: {
            $0.id != id && $0.parentID == parentID && $0.name.caseInsensitiveCompare(name) == .orderedSame
        }) { throw CollectionError.message("Коллекция с таким названием уже существует на этом уровне.") }
        return name
    }
}

/// Import dialogs stage new collections until the user actually confirms.
/// Merge only the new records onto the current tree, never resurrect or
/// overwrite existing collections that may have changed in another workflow.
struct CollectionImportDraft: Equatable {
    private(set) var pending: [SVGCollection] = []

    func resolved(in current: CollectionTree) throws -> CollectionTree {
        guard !pending.isEmpty else { return current }
        var result = current
        for collection in pending {
            try result.create(name: collection.name, parentID: collection.parentID, id: collection.id)
        }
        try result.validate()
        return result
    }

    mutating func create(name: String, parentID: UUID?, in current: CollectionTree) throws -> UUID {
        var tree = try resolved(in: current)
        let id = try tree.create(name: name, parentID: parentID)
        guard let record = tree.node(id) else { throw CollectionError.message("Не удалось создать коллекцию.") }
        pending.append(record)
        return id
    }
}

struct SavedSVG: Codable, Equatable {
    let id: UUID
    let name: String
    let url: URL?
    let raw: Data
    let collectionID: UUID?
    var noun: NounAssetInfo? = nil
    var tagIDs: Set<UUID>? = nil
}

struct LibrarySnapshot: Codable, Equatable {
    var tree = CollectionTree()
    var files: [SavedSVG] = []
    var tags: TagTree? = nil

    func validate() throws {
        try tree.validate()
        let tagTree = tags ?? TagTree()
        try tagTree.validate()
        guard Set(files.map(\.id)).count == files.count else {
            throw CollectionError.message("Повторяющиеся ID SVG.")
        }
        for file in files {
            if let id = file.collectionID, tree.node(id) == nil {
                throw CollectionError.message("Не найдена коллекция файла \(file.name).")
            }
            guard (file.tagIDs ?? []).isSubset(of: tagTree.ids) else {
                throw CollectionError.message("Не найдены теги файла \(file.name).")
            }
            guard SVGText.decode(file.raw) != nil else { throw CollectionError.message("Не удалось прочитать \(file.name).") }
        }
    }
}

enum SVGText {
    static func decode(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(4))
        let encoding: String.Encoding
        if bytes.starts(with: [0xff,0xfe,0,0]) || bytes.starts(with: [0,0,0xfe,0xff]) { encoding = .utf32 }
        else if bytes.starts(with: [0xff,0xfe]) || bytes.starts(with: [0xfe,0xff]) { encoding = .utf16 }
        else { encoding = .utf8 }
        return String(data: data, encoding: encoding)?.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}"))
    }
}

enum LocalLibraryStore {
    static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("app.svgoshnik.mac", isDirectory: true)
            .appendingPathComponent("library-v1.json")
    }
    static func load(from url: URL) throws -> LibrarySnapshot {
        guard FileManager.default.fileExists(atPath: url.path) else { return LibrarySnapshot() }
        let snapshot = try JSONDecoder().decode(LibrarySnapshot.self, from: Data(contentsOf: url))
        try snapshot.validate()
        return snapshot
    }
    static func save(_ snapshot: LibrarySnapshot, to url: URL) throws {
        try snapshot.validate()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
    }
}


/// A tag can be applied to multiple SVGs, independently of collection membership.
enum TagColor: String, CaseIterable, Codable, Identifiable {
    case red, orange, amber, yellow, lime, green, teal, cyan, blue, indigo, purple, pink
    var id: String { rawValue }
    var title: String {
        switch self {
        case .red: "Красный"; case .orange: "Оранжевый"; case .amber: "Янтарный"
        case .yellow: "Жёлтый"; case .lime: "Лайм"; case .green: "Зелёный"
        case .teal: "Бирюзовый"; case .cyan: "Голубой"; case .blue: "Синий"
        case .indigo: "Индиго"; case .purple: "Фиолетовый"; case .pink: "Розовый"
        }
    }
}

struct SVGTag: Identifiable, Equatable {
    let id: UUID
    let name: String
    let parentID: UUID?
    let color: TagColor
    let path: String
}

struct TagTree: Codable, Equatable {
    private(set) var hierarchy = CollectionTree()
    private(set) var colors: [UUID: TagColor] = [:]
    var ids: Set<UUID> { Set(hierarchy.nodes.map(\.id)) }
    func node(_ id: UUID) -> SVGTag? {
        guard let item = hierarchy.node(id), let color = colors[id] else { return nil }
        return SVGTag(id: id, name: item.name, parentID: item.parentID, color: color, path: hierarchy.path(id))
    }
    func path(_ id: UUID) -> String { hierarchy.path(id) }
    func rows(collapsed: Set<UUID> = []) -> [CollectionRow] { hierarchy.rows(collapsed: collapsed) }
    func children(of id: UUID?) -> [SVGCollection] { hierarchy.children(of: id) }
    func branch(_ id: UUID) -> Set<UUID> { hierarchy.branch(id) }

    @discardableResult
    mutating func create(name: String, color: TagColor, parentID: UUID? = nil, id: UUID = UUID()) throws -> UUID {
        let cleaned = try Self.checkedName(name)
        if let parentID, node(parentID) == nil { throw CollectionError.message("Родительский тег не найден.") }
        guard !children(of: parentID).contains(where: { $0.name.caseInsensitiveCompare(cleaned) == .orderedSame }) else {
            throw CollectionError.message("Тег с таким названием уже существует на этом уровне.")
        }
        let newID = try hierarchy.create(name: cleaned, parentID: parentID, id: id)
        colors[newID] = color
        return newID
    }
    mutating func update(_ id: UUID, name: String, color: TagColor, parentID: UUID?) throws {
        guard node(id) != nil else { throw CollectionError.message("Тег больше не существует.") }
        // Work on a copy: a failed move or duplicate name must not partly change a tag.
        var next = hierarchy
        let cleaned = try Self.checkedName(name)
        if let parentID, node(parentID) == nil { throw CollectionError.message("Родительский тег не найден.") }
        if let parentID, branch(id).contains(parentID) { throw CollectionError.message("Нельзя вложить тег в самого себя или его потомка.") }
        guard !children(of: parentID).contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(cleaned) == .orderedSame }) else {
            throw CollectionError.message("Тег с таким названием уже существует на этом уровне.")
        }
        if next.node(id)?.parentID != parentID {
            // Validate the final name in the destination without being blocked by
            // an unrelated duplicate at the original level.
            var detached = next
            var temporary = "tag-" + UUID().uuidString
            while detached.children(of: detached.node(id)?.parentID).contains(where: { $0.name == temporary }) {
                temporary = "tag-" + UUID().uuidString
            }
            try detached.rename(id, to: temporary)
            try detached.move(id, to: parentID)
            try detached.rename(id, to: cleaned)
            next = detached
        } else {
            try next.rename(id, to: cleaned)
        }
        hierarchy = next
        colors[id] = color
    }
    mutating func remove(_ id: UUID) {
        hierarchy.remove(id)
        colors.removeValue(forKey: id)
    }
    /// AND across selected branches, OR within a branch (parent includes descendants).
    func matches(_ itemTags: Set<UUID>, filters: Set<UUID>) -> Bool {
        filters.allSatisfy { !branch($0).isDisjoint(with: itemTags) }
    }
    /// Import forms may add tags to a draft, but never overwrite edits to existing tags.
    func mergingNewTags(from draft: TagTree) throws -> TagTree {
        var result = self
        for row in draft.rows() where result.node(row.id) == nil {
            guard let tag = draft.node(row.id) else { continue }
            _ = try result.create(name: tag.name, color: tag.color, parentID: tag.parentID, id: tag.id)
        }
        try result.validate()
        return result
    }
    func validate() throws {
        try hierarchy.validate()
        guard Set(colors.keys) == ids else { throw CollectionError.message("Повреждённая палитра тегов.") }
    }
    private static func checkedName(_ input: String) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 64,
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw CollectionError.message("Введите название тега (1–64 символа).")
        }
        guard !["-mnl", "-tnp"].contains(name.lowercased()) else {
            throw CollectionError.message("Это название зарезервировано для системной метки источника.")
        }
        return name
    }
}

// Independent, atomic records: optimization never rewrites the original library
// or invalidates results when collections/tags change.
struct EngineOutput: Codable, Equatable {
    let data: String
    let originalGzip: Int
    let optimizedGzip: Int
    let width: Double
    let height: Double
    var byteCount: Int { data.utf8.count }
}
struct CachedOptimization: Codable, Equatable {
    enum Status: String, Codable { case queued, pending, ready, failed }
    let sourceDigest: String
    let status: Status
    var output: EngineOutput? = nil
    var message: String? = nil
    var settingsKey: String? = nil
    var engineVersion: String? = nil

    static func digest(_ raw: Data) -> String {
        SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
    }
    var valid: Bool {
        switch status {
        case .ready: return output != nil && settingsKey != nil && engineVersion != nil
        case .failed: return output == nil && message != nil
        case .queued, .pending: return output == nil && message == nil
        }
    }
}
struct OptimizationCache {
    let directory: URL
    init(libraryURL: URL) {
        directory = libraryURL.deletingLastPathComponent()
            .appendingPathComponent("optimization-cache-v1", isDirectory: true)
    }
    private func url(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".json")
    }
    func load(id: UUID, raw: Data) throws -> CachedOptimization? {
        let file = url(id)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let record = try JSONDecoder().decode(CachedOptimization.self, from: Data(contentsOf: file))
        guard record.valid, record.sourceDigest == CachedOptimization.digest(raw) else { return nil }
        return record
    }
    func save(_ record: CachedOptimization, id: UUID) throws {
        guard record.valid else { throw CollectionError.message("Некорректная запись кэша.") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: url(id), options: .atomic)
    }
    func remove(_ id: UUID) throws {
        let file = url(id)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
}

/// A queue accepts imports during an active run without duplicating existing work.
struct OptimizationQueue {
    private(set) var waiting: [UUID] = []
    private(set) var active: UUID?
    mutating func enqueue(_ ids: [UUID]) -> Int {
        var known = Set(waiting)
        if let active { known.insert(active) }
        let added = ids.filter { known.insert($0).inserted }
        waiting.append(contentsOf: added)
        return added.count
    }
    mutating func take() -> UUID? {
        guard active == nil, !waiting.isEmpty else { return nil }
        let id = waiting.removeFirst()
        active = id
        return id
    }
    mutating func finish() { active = nil }
    mutating func reset() { waiting.removeAll(); active = nil }
}

/// Selection may be restricted to a page or all matching local results.
enum GallerySelection {
    /// Scope is the entire filtered list, not just its paginated slice.
    static func actionTargets(visibleIDs: [UUID], selected: Set<UUID>, selectionFirst: Bool) -> [UUID] {
        guard selectionFirst, !selected.isEmpty else { return visibleIDs }
        return visibleIDs.filter { selected.contains($0) }
    }
    static func all(_ ids: [UUID]) -> Set<UUID> { Set(ids) }
    static func reconciled(_ selected: Set<UUID>, pageIDs: Set<UUID>,
                           allIDs: Set<UUID>, acrossPages: Bool) -> Set<UUID> {
        selected.intersection(acrossPages ? allIDs : pageIDs)
    }
}
