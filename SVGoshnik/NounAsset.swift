import Foundation

/// Provenance is independent of the display filename. Optional in v1 snapshots
/// so existing manual imports need no migration or rename.
struct NounAssetInfo: Codable, Equatable {
    let iconID: String
    let term: String
    let creator: String?
    let attribution: String?
    let license: String?
    let permalink: URL?
    let downloadedAt: Date
}

enum SVGOrigin: String, CaseIterable, Identifiable {
    case manual = "mnl"
    case nounProject = "tnp"
    var id: String { rawValue }
    var marker: String { "-" + rawValue }
    var title: String { self == .manual ? "Добавлены вручную" : "Из Noun Project" }
    var symbol: String { self == .manual ? "internaldrive" : "globe" }
}

enum NounFilename {
    static func name(_ input: String, fallback: String = "icon") -> String {
        var stem = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.lowercased().hasSuffix(".svg") { stem = String(stem.dropLast(4)) }
        if stem.lowercased().hasSuffix("-tnp") { stem = String(stem.dropLast(4)) }
        let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))
        stem = stem.components(separatedBy: forbidden).joined(separator: "_")
        stem = stem.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        if stem.isEmpty { stem = fallback }
        // Keep beneath the filesystem's 255-byte component limit even with Unicode.
        while stem.utf8.count > 180 { stem.removeLast() }
        return stem + "-tnp.svg"
    }

    static func uniqueName(_ canonical: String, existing: Set<String>) -> String {
        if !existing.contains(canonical.lowercased()) { return canonical }
        let stem = String(canonical.dropLast("-tnp.svg".count))
        var n = 2
        while existing.contains("\(stem)-\(n)-tnp.svg".lowercased()) { n += 1 }
        return "\(stem)-\(n)-tnp.svg"
    }
}

enum NounOriginalStore {
    static var directory: URL {
        LocalLibraryStore.defaultURL.deletingLastPathComponent()
            .appendingPathComponent("Noun Project", isDirectory: true)
            .appendingPathComponent("Originals", isDirectory: true)
    }

    /// One folder per library item; no overwrite, filename is always sanitized.
    static func save(_ data: Data, id: UUID, name: String, root: URL = NounOriginalStore.directory) throws -> URL {
        let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appendingPathComponent(NounFilename.name(name))
        do { try data.write(to: file, options: .withoutOverwriting); return file }
        catch { try? FileManager.default.removeItem(at: folder); throw error }
    }
    static func copy(_ data: Data, name: String, into folder: URL) throws -> URL {
        let existing = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path).map { $0.lowercased() })
        let file = folder.appendingPathComponent(NounFilename.uniqueName(NounFilename.name(name), existing: existing))
        try data.write(to: file, options: .withoutOverwriting)
        return file
    }
}
