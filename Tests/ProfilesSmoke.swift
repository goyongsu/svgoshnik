import Foundation

@main
struct ProfilesSmoke {
    static func main() throws {
        let suite = "svgoshnik.profiles.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var profiles = try OptimizationProfiles.load(defaults: defaults)
        precondition(profiles.sorted.isEmpty)
        var settings = OptimizationSettings()
        settings.floatPrecision = 6
        settings.transformPrecision = 7
        settings.enabled = ["cleanupIds", "convertPathData"]
        settings.multipass = true
        settings.pretty = true
        let id = try profiles.create(name: "  Interface  ", settings: settings)
        precondition(profiles.profile(id)?.name == "Interface")
        precondition(profiles.profile(id)?.settings == settings)
        do {
            _ = try profiles.create(name: " interface ", settings: settings)
            fatalError("Duplicate name accepted")
        } catch is SVGError {}
        do {
            _ = try profiles.create(name: "", settings: settings)
            fatalError("Empty name accepted")
        } catch is SVGError {}
        try profiles.save(defaults: defaults)
        let loaded = try OptimizationProfiles.load(defaults: defaults)
        precondition(loaded == profiles)
        var edited = loaded
        try edited.rename(id, name: "Careful")
        var changed = settings
        changed.floatPrecision = 2
        try edited.replaceSettings(id, settings: changed)
        precondition(loaded.profile(id)?.settings == settings)
        precondition(edited.profile(id)?.settings == changed)
        try edited.save(defaults: defaults)
        let secondLoad = try OptimizationProfiles.load(defaults: defaults)
        precondition(secondLoad == edited)
        var normalized = changed
        normalized.floatPrecision = -1
        normalized.transformPrecision = 99
        let safe = normalized.normalized(available: ["cleanupIds"])
        precondition(safe.floatPrecision == 0 && safe.transformPrecision == 8)
        precondition(safe.enabled == ["cleanupIds"])
        edited.remove(id)
        precondition(edited.sorted.isEmpty)
        try edited.save(defaults: defaults)
        let thirdLoad = try OptimizationProfiles.load(defaults: defaults)
        precondition(thirdLoad.sorted.isEmpty)
        defaults.set(Data("corrupted".utf8), forKey: OptimizationProfiles.storageKey)
        do {
            _ = try OptimizationProfiles.load(defaults: defaults)
            fatalError("Corruption accepted")
        } catch {}
        precondition(defaults.data(forKey: OptimizationProfiles.storageKey) == Data("corrupted".utf8))
        print("PASS: named profiles, duplicates, full settings, persistence, independent overwrite/rename/delete, normalization and corrupt store protection")
    }
}
