import Foundation

@main
struct OptimizationCacheSmoke {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let libraryURL = directory.appendingPathComponent("library-v1.json")
        let cache = OptimizationCache(libraryURL: libraryURL)
        let raw = Data("<svg/>".utf8)
        let digest = CachedOptimization.digest(raw)
        let a = UUID(), b = UUID(), c = UUID()
        let old = SavedSVG(id: a, name: "original.svg", url: nil, raw: raw, collectionID: nil)
        let original = LibrarySnapshot(files: [old])
        try LocalLibraryStore.save(original, to: libraryURL)
        let legacy = try cache.load(id: a, raw: raw)
        precondition(legacy == nil) // no result exists; not a queued import
        let result = EngineOutput(data: "<svg/>", originalGzip: 12, optimizedGzip: 10, width: 10, height: 10)
        let ready = CachedOptimization(sourceDigest: digest, status: .ready, output: result,
                                       settingsKey: "settings-a", engineVersion: "4.1.0")
        try cache.save(ready, id: a)
        try cache.save(CachedOptimization(sourceDigest: digest, status: .queued), id: b)
        try cache.save(CachedOptimization(sourceDigest: digest, status: .failed, message: "Invalid"), id: c)
        let reopened = OptimizationCache(libraryURL: libraryURL)
        let restored = try reopened.load(id: a, raw: raw)
        precondition(restored == ready)
        let resumed = try [a, b, c].filter { try reopened.load(id: $0, raw: raw)?.status == .queued }
        precondition(resumed == [b])
        let changed = try reopened.load(id: a, raw: Data("<svg id='changed'/>".utf8))
        precondition(changed == nil)
        var moved = original
        let collection = try moved.tree.create(name: "New collection", parentID: nil)
        moved.files = [SavedSVG(id: a, name: "original.svg", url: nil, raw: raw, collectionID: collection)]
        try LocalLibraryStore.save(moved, to: libraryURL)
        let afterMove = try reopened.load(id: a, raw: raw)
        precondition(afterMove == ready)
        try reopened.save(CachedOptimization(sourceDigest: digest, status: .pending), id: b)
        let stopped = try reopened.load(id: b, raw: raw)
        precondition(stopped?.status == .pending)
        try reopened.remove(c)
        let deleted = try reopened.load(id: c, raw: raw)
        precondition(deleted == nil)
        let storedLibrary = try LocalLibraryStore.load(from: libraryURL)
        precondition(storedLibrary == moved)

        var queue = OptimizationQueue()
        precondition(queue.enqueue([a, b, a]) == 2)
        precondition(queue.take() == a)
        precondition(queue.enqueue([a, b, c]) == 1)
        precondition(queue.take() == nil)
        queue.finish()
        precondition(queue.take() == b)
        queue.finish()
        precondition(queue.take() == c)
        queue.reset()
        precondition(queue.take() == nil)

        let filtered = (0..<81).map { _ in UUID() }
        let first = Set(filtered.prefix(25)), last = Set(filtered.suffix(6))
        let all = GallerySelection.all(filtered)
        precondition(all.count == 81)
        precondition(GallerySelection.reconciled(all, pageIDs: first, allIDs: all, acrossPages: false) == first)
        precondition(GallerySelection.reconciled(all, pageIDs: last, allIDs: all, acrossPages: true) == all)
        let reduced = Set(filtered.dropFirst())
        precondition(GallerySelection.reconciled(all, pageIDs: last, allIDs: reduced, acrossPages: true) == reduced)
        // Imagine these 81 items are the Pending section or local search, with
        // 25 on screen and other ready items outside the filtered list.
        let outside = UUID()
        precondition(GallerySelection.actionTargets(visibleIDs: filtered, selected: [], selectionFirst: true) == filtered)
        precondition(GallerySelection.actionTargets(visibleIDs: filtered, selected: [filtered[2], filtered[80], outside], selectionFirst: true) == [filtered[2], filtered[80]])
        precondition(GallerySelection.actionTargets(visibleIDs: filtered, selected: first, selectionFirst: false) == filtered)
        precondition(GallerySelection.actionTargets(visibleIDs: [], selected: [outside], selectionFirst: true).isEmpty)
        print("PASS: manual target snapshot covers only filtered list or selected items, including other pages")
                print("PASS: legacy no auto-queue; cache round-trip, move, digest, failure, interrupted imports, stop, delete; queue deduplication; select across pages")
    }
}
