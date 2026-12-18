import Foundation

@main
struct CollectionsSmoke {
    static func main() throws {
        var tree = CollectionTree()
        let root = try tree.create(name: "Icons", parentID: nil)
        let child = try tree.create(name: "UI", parentID: root)
        let grandchild = try tree.create(name: "Navigation", parentID: child)
        let leaf = try tree.create(name: "Arrows", parentID: grandchild)
        precondition(tree.branch(root) == Set([root, child, grandchild, leaf]))
        precondition(tree.path(leaf) == "Icons / UI / Navigation / Arrows")
        precondition(tree.rows().map(\.depth) == [0, 1, 2, 3])
        precondition(tree.rows(collapsed: [child]).map(\.id) == [root, child])

        do {
            try tree.move(root, to: leaf)
            fatalError("Cycle was accepted")
        } catch is CollectionError {}
        do {
            _ = try tree.create(name: " UI ", parentID: root)
            fatalError("Duplicate was accepted")
        } catch is CollectionError {}
        try tree.rename(child, to: "Interface")
        precondition(tree.path(leaf).contains("Interface"))
        try tree.move(grandchild, to: root)
        precondition(tree.path(leaf) == "Icons / Navigation / Arrows")
        precondition(tree.branch(child) == [child])

        // Deleting a collection promotes its children and resolves name collisions.
        let conflicting = try tree.create(name: "Arrows", parentID: root)
        tree.remove(grandchild)
        precondition(tree.node(leaf)?.parentID == root)
        precondition(tree.node(leaf)?.name == "Arrows (2)")
        precondition(tree.node(conflicting)?.name == "Arrows")
        try tree.validate()

        // A cancelled import changes no persisted collection records.
        var collectionDraft = CollectionImportDraft()
        let newRoot = try collectionDraft.create(name: "New import", parentID: nil, in: tree)
        let newChild = try collectionDraft.create(name: "Nested", parentID: newRoot, in: tree)
        precondition(tree.node(newRoot) == nil && tree.node(newChild) == nil)
        let createdTree = try collectionDraft.resolved(in: tree)
        precondition(createdTree.path(newChild) == "New import / Nested")
        var concurrentlyEdited = tree
        let unrelated = try concurrentlyEdited.create(name: "Other", parentID: nil)
        let mergedCollections = try collectionDraft.resolved(in: concurrentlyEdited)
        precondition(mergedCollections.node(unrelated) != nil && mergedCollections.node(newChild) != nil)
        _ = try concurrentlyEdited.create(name: "New import", parentID: nil)
        do {
            _ = try collectionDraft.resolved(in: concurrentlyEdited)
            fatalError("Duplicate collection name accepted")
        } catch is CollectionError {}
        var nestedDraft = CollectionImportDraft()
        _ = try nestedDraft.create(name: "New nested", parentID: root, in: tree)
        var deletedParent = tree
        deletedParent.remove(root)
        do {
            _ = try nestedDraft.resolved(in: deletedParent)
            fatalError("Deleted parent resurrected")
        } catch is CollectionError {}
        precondition(deletedParent.node(root) == nil)

        let raw = Data("<svg xmlns=\"http://www.w3.org/2000/svg\"/>".utf8)
        let stored = SavedSVG(id: UUID(), name: "test.svg", url: nil, raw: raw, collectionID: leaf)
        let snapshot = LibrarySnapshot(tree: tree, files: [stored])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("svgoshnik-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("library.json")
        try LocalLibraryStore.save(snapshot, to: url)
        let roundTrip = try LocalLibraryStore.load(from: url)
        precondition(roundTrip == snapshot)
        precondition(roundTrip.files.first?.collectionID == leaf)
        precondition(SVGText.decode(raw) != nil)
        let utf16 = " test".data(using: .utf16)!
        precondition(SVGText.decode(utf16) == " test")
        let invalid = LibrarySnapshot(tree: tree, files: [SavedSVG(id: UUID(), name: "lost.svg", url: nil, raw: raw, collectionID: UUID())])
        do {
            try LocalLibraryStore.save(invalid, to: url)
            fatalError("Invalid collection reference accepted")
        } catch is CollectionError {}
        let afterFailure = try LocalLibraryStore.load(from: url)
        precondition(afterFailure == snapshot)

        // Original v1 JSON has neither tags nor tagIDs.
        let oldBytes = try JSONEncoder().encode(snapshot)
        let oldJSON = try JSONSerialization.jsonObject(with: oldBytes) as! [String: Any]
        precondition(oldJSON["tags"] == nil)
        let legacy = try JSONDecoder().decode(LibrarySnapshot.self, from: oldBytes)
        precondition(legacy.tags == nil && legacy.files.first?.tagIDs == nil)
        precondition(legacy.files.first?.raw == raw)

        var tags = TagTree()
        precondition(TagColor.allCases.count == 12)
        let theme = try tags.create(name: "Theme", color: .blue)
        let arrows = try tags.create(name: "Arrows", color: .teal, parentID: theme)
        let left = try tags.create(name: "Left", color: .pink, parentID: arrows)
        let filled = try tags.create(name: "Filled", color: .orange)
        precondition(tags.path(left) == "Theme / Arrows / Left")
        precondition(tags.rows(collapsed: [theme]).allSatisfy { $0.id != arrows && $0.id != left })
        precondition(tags.matches([left, filled], filters: [theme, filled]))
        precondition(!tags.matches([left], filters: [theme, filled]))
        precondition(!tags.matches([theme], filters: [left]))
        precondition(tags.matches([], filters: []))
        precondition(!tags.matches([], filters: [theme]))
        do {
            _ = try tags.create(name: " arrows ", color: .red, parentID: theme)
            fatalError("Duplicate tag accepted")
        } catch is CollectionError {}
        do {
            _ = try tags.create(name: "-tnp", color: .green)
            fatalError("Reserved source marker accepted")
        } catch is CollectionError {}
        let beforeCycle = tags
        do {
            try tags.update(theme, name: "Cycle", color: .red, parentID: left)
            fatalError("Tag cycle accepted")
        } catch is CollectionError {}
        precondition(tags == beforeCycle)
        try tags.update(left, name: "Leftwards", color: .purple, parentID: theme)
        precondition(tags.node(left)?.color == .purple && tags.node(left)?.parentID == theme)
        var draft = tags
        let drafted = try draft.create(name: "Draft", color: .cyan, parentID: theme)
        precondition(tags.node(drafted) == nil)
        let merged = try tags.mergingNewTags(from: draft)
        precondition(merged.node(drafted)?.color == .cyan)
        var tagged = stored
        tagged.tagIDs = [left, filled, drafted]
        let taggedSnapshot = LibrarySnapshot(tree: tree, files: [tagged], tags: merged)
        try LocalLibraryStore.save(taggedSnapshot, to: url)
        let restored = try LocalLibraryStore.load(from: url)
        precondition(restored == taggedSnapshot)
        precondition(restored.files.first?.collectionID == leaf && restored.files.first?.raw == raw)
        var invalidTags = taggedSnapshot
        invalidTags.files[0].tagIDs = [UUID()]
        do {
            try LocalLibraryStore.save(invalidTags, to: url)
            fatalError("Invalid tag reference accepted")
        } catch is CollectionError {}
        let afterTagFailure = try LocalLibraryStore.load(from: url)
        precondition(afterTagFailure == taggedSnapshot)
        var deleted = merged
        deleted.remove(theme)
        precondition(deleted.node(theme) == nil && deleted.node(left)?.parentID == nil)
        precondition(deleted.node(drafted)?.parentID == nil && deleted.node(left)?.color == .purple)
        try deleted.validate()

        try Data("invalid json".utf8).write(to: url)
        do {
            _ = try LocalLibraryStore.load(from: url)
            fatalError("Corrupt storage accepted")
        } catch {}
        print("PASS: nested collection tree, collapse, rename, cycle/duplicate rejection, move, safe deletion, persisted originals, legacy snapshots, 12 tag colors, hierarchy, AND filter, drafts, tag deletion, and corruption detection")
    }
}
