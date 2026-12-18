import Foundation
import CryptoKit

/// Only canonical, stable SemVer releases; never accept arbitrary URL/path components.
struct EngineVersion: Comparable {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ value: String) {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap { part -> Int? in
            guard part.utf8.count <= 8, let n = Int(part), n >= 0, String(n) == part else { return nil }
            return n
        }
        guard numbers.count == 3 else { return nil }
        major = numbers[0]
        minor = numbers[1]
        patch = numbers[2]
    }
    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

struct EngineReleaseNote: Codable, Identifiable {
    var id: String { version }
    let version: String
    let body: String
    let url: URL
    let publishedAt: Date?
}

struct EngineHistoryEntry: Codable, Identifiable {
    var id = UUID()
    let date: Date
    let action: String
    let from: String
    let to: String
    let notes: [EngineReleaseNote]
    let log: [String]
}

struct DownloadedEngine: Codable {
    let version: String
    let module: Data
    let sha256: String
    let license: String

    init(version: String, module: Data, license: String) {
        self.version = version
        self.module = module
        self.license = license
        self.sha256 = Self.digest(module)
    }
    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    func script() throws -> String {
        guard let version = EngineVersion(version), version.major == 4,
              module.count <= 12 * 1024 * 1024,
              Self.digest(module) == sha256,
              let source = String(data: module, encoding: .utf8) else {
            throw SVGError.message("Сохранённый движок повреждён или несовместим.")
        }
        return try Self.wrapModule(source)
    }

    /// Convert just the terminal ESM export declaration into a private global API.
    /// No Node, npm, eval of external metadata, or installation scripts.
    static func wrapModule(_ source: String) throws -> String {
        let regex = try NSRegularExpression(pattern: #"\bexport\s*\{([^{}]+)\}\s*;?\s*(?://[#@]\s*sourceMappingURL=[^\r\n]*\s*)?\z"#)
        guard let match = regex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
              let declaration = Range(match.range(at: 1), in: source),
              let whole = Range(match.range, in: source) else {
            throw SVGError.message("Неизвестный формат браузерной сборки SVGO.")
        }
        var exports: [String: String] = [:]
        let identifier = try NSRegularExpression(pattern: #"^[A-Za-z_$][A-Za-z0-9_$]*$"#)
        func valid(_ value: String) -> Bool {
            identifier.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
        }
        for item in source[declaration].split(separator: ",") {
            let parts = item.split(whereSeparator: \.isWhitespace).map(String.init)
            guard (parts.count == 1 || (parts.count == 3 && parts[1] == "as")),
                  let local = parts.first, let exported = parts.last, valid(local), valid(exported) else {
                throw SVGError.message("Неизвестный формат экспорта SVGO.")
            }
            exports[exported] = local
        }
        let names = ["VERSION", "builtinPlugins", "optimize"]
        guard names.allSatisfy({ exports[$0] != nil }) else {
            throw SVGError.message("Новый SVGO не предоставляет необходимый API.")
        }
        let properties = names.compactMap { name in exports[name].map { "\(name):\($0)" } }.joined(separator: ",")
        return "(function(){\n" + String(source[..<whole.lowerBound]) + "\n;globalThis.svgo={" + properties + "};\n})();\n"
    }
}

struct EngineUpdateState: Codable {
    var active: DownloadedEngine?
    var previous: DownloadedEngine?
    var history: [EngineHistoryEntry] = []

    static var directory: URL {
        LocalLibraryStore.defaultURL.deletingLastPathComponent().appendingPathComponent("SVGO", isDirectory: true)
    }
    static var url: URL { directory.appendingPathComponent("engine-v1.json") }
    static func load(from url: URL = Self.url) throws -> Self {
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
    func save(to url: URL = Self.url) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

struct EngineCheckRecord: Codable {
    let date: Date
    let notes: [EngineReleaseNote]
    let log: [String]
    static var url: URL { EngineUpdateState.directory.appendingPathComponent("last-check-v1.json") }
    static func load() -> Self? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
    func save() throws {
        try FileManager.default.createDirectory(at: EngineUpdateState.directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: Self.url, options: .atomic)
    }
}
