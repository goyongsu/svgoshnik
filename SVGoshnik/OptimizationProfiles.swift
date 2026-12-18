import Foundation

struct OptimizationProfile: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var settings: OptimizationSettings
}

/// Stored separately from the active settings and SVG library. A corrupt
/// profile store is never replaced with an empty list.
struct OptimizationProfiles: Codable, Equatable {
    private(set) var profiles: [OptimizationProfile] = []
    static let storageKey = "optimizer.profiles.v1"

    var sorted: [OptimizationProfile] {
        profiles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    func profile(_ id: UUID) -> OptimizationProfile? { profiles.first { $0.id == id } }

    @discardableResult
    mutating func create(name: String, settings: OptimizationSettings) throws -> UUID {
        let cleaned = try validName(name)
        let profile = OptimizationProfile(id: UUID(), name: cleaned, settings: settings)
        profiles.append(profile)
        return profile.id
    }
    mutating func rename(_ id: UUID, name: String) throws {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else {
            throw SVGError.message("Профиль больше не существует.")
        }
        let cleaned = try validName(name, ignoring: id)
        profiles[index].name = cleaned
    }
    mutating func replaceSettings(_ id: UUID, settings: OptimizationSettings) throws {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else {
            throw SVGError.message("Профиль больше не существует.")
        }
        profiles[index].settings = settings
    }
    mutating func remove(_ id: UUID) { profiles.removeAll { $0.id == id } }

    private func validName(_ input: String, ignoring id: UUID? = nil) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 64,
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw SVGError.message("Введите название профиля (1–64 символа).")
        }
        guard !profiles.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw SVGError.message("Профиль с таким названием уже существует. Используйте обновление профиля.")
        }
        return name
    }

    private func validate() throws {
        guard Set(profiles.map(\.id)).count == profiles.count else {
            throw SVGError.message("Повторяющиеся ID профилей.")
        }
        for profile in profiles { _ = try validName(profile.name, ignoring: profile.id) }
    }
    static func load(defaults: UserDefaults = .standard) throws -> Self {
        guard let bytes = defaults.data(forKey: storageKey) else { return Self() }
        let store = try JSONDecoder().decode(Self.self, from: bytes)
        try store.validate()
        return store
    }
    func save(defaults: UserDefaults = .standard) throws {
        try validate()
        defaults.set(try JSONEncoder().encode(self), forKey: Self.storageKey)
    }
}
