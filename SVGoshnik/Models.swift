import Foundation
import SwiftUI

struct PluginDescriptor: Codable, Identifiable {
    let id: String
    let name: String
    let enabledByDefault: Bool
    let description: String
    let recommendation: String
    let warning: String?
    var caution: Bool { warning != nil }
}
/// Documented interactions depend on plugin order and the actual SVGO version.
enum InteractionKind: String, Codable, CaseIterable {
    case conflict, risk, overlap, dependency
    var priority: Int {
        switch self { case .conflict: 0; case .risk: 1; case .overlap: 2; case .dependency: 3 }
    }
}

/// A curated alternative changes only the participants of its own rule;
/// precision recommendations are minimums, never a request to lower precision.
struct InteractionResolution: Codable, Identifiable {
    let id: String
    let title: String
    let detail: String
    let recommended: Bool?
    let disablePlugins: [String]?
    let minimumFloatPrecision: Int?
    let minimumTransformPrecision: Int?
    let disableMultipass: Bool?

    var isRecommended: Bool { recommended == true }

    func applying(to current: OptimizationSettings, for rule: OptimizationInteraction) -> OptimizationSettings? {
        guard rule.isActive(in: current) else { return nil }
        let disabled = disablePlugins ?? []
        guard disabled.allSatisfy({ !$0.hasPrefix("@") && rule.participants.contains($0) }) else { return nil }
        var result = current
        result.enabled.subtract(disabled)
        if let minimumFloatPrecision {
            guard rule.participants.contains("@floatPrecision"), (0...8).contains(minimumFloatPrecision) else { return nil }
            result.floatPrecision = max(current.floatPrecision, minimumFloatPrecision)
        }
        if let minimumTransformPrecision {
            guard rule.participants.contains("@transformPrecision"), (0...8).contains(minimumTransformPrecision) else { return nil }
            result.transformPrecision = max(current.transformPrecision, minimumTransformPrecision)
        }
        if disableMultipass == true {
            guard rule.participants.contains("@multipass") else { return nil }
            result.multipass = false
        }
        // Never present a broken/no-op patch as a solution.
        guard result != current, !rule.isActive(in: result) else { return nil }
        return result
    }
}

struct OptimizationInteraction: Codable, Identifiable {
    let id: String
    let kind: InteractionKind
    let title: String
    /// Plugin IDs or general settings prefixed with @.
    let participants: [String]
    let explanation: String
    let recommendation: String
    let maxFloatPrecision: Int?
    let maxTransformPrecision: Int?
    let resolutions: [InteractionResolution]?

    func isActive(in settings: OptimizationSettings) -> Bool {
        guard participants.allSatisfy({ participant in
            switch participant {
            case "@multipass": return settings.multipass
            case "@floatPrecision": return maxFloatPrecision != nil
            case "@transformPrecision": return maxTransformPrecision != nil
            default: return settings.enabled.contains(participant)
            }
        }) else { return false }
        if let maxFloatPrecision, settings.floatPrecision > maxFloatPrecision { return false }
        if let maxTransformPrecision, settings.transformPrecision > maxTransformPrecision { return false }
        return true
    }

    static func participantName(_ id: String) -> String {
        switch id {
        case "@multipass": return "Многопроходная оптимизация"
        case "@floatPrecision": return "Точность чисел"
        case "@transformPrecision": return "Точность трансформаций"
        default: return PluginCatalog.all.first(where: { $0.id == id })?.name ?? id
        }
    }

    var names: [String] {
        participants.map { participant in
            switch participant {
            case "@floatPrecision": return "Точность чисел ≤ \(maxFloatPrecision ?? 8)"
            case "@transformPrecision": return "Точность трансформаций ≤ \(maxTransformPrecision ?? 8)"
            default: return Self.participantName(participant)
            }
        }
    }

    /// The manual editor may have been open while unrelated settings changed.
    /// Merge the visible participants into the latest settings, not the whole draft.
    func applyingSelection(_ draft: OptimizationSettings, to current: OptimizationSettings) -> OptimizationSettings {
        var result = current
        for participant in participants {
            switch participant {
            case "@multipass": result.multipass = draft.multipass
            case "@floatPrecision": result.floatPrecision = max(0, min(8, draft.floatPrecision))
            case "@transformPrecision": result.transformPrecision = max(0, min(8, draft.transformPrecision))
            default:
                guard !participant.hasPrefix("@") else { continue }
                if draft.enabled.contains(participant) { result.enabled.insert(participant) }
                else { result.enabled.remove(participant) }
            }
        }
        return result
    }

    func changes(from current: OptimizationSettings, to result: OptimizationSettings) -> [String] {
        participants.compactMap { participant in
            let name = Self.participantName(participant)
            switch participant {
            case "@multipass":
                guard current.multipass != result.multipass else { return nil }
                return name + ": " + (result.multipass ? "вкл." : "выкл.")
            case "@floatPrecision":
                guard current.floatPrecision != result.floatPrecision else { return nil }
                return "\(name): \(current.floatPrecision) → \(result.floatPrecision)"
            case "@transformPrecision":
                guard current.transformPrecision != result.transformPrecision else { return nil }
                return "\(name): \(current.transformPrecision) → \(result.transformPrecision)"
            default:
                guard current.enabled.contains(participant) != result.enabled.contains(participant) else { return nil }
                return name + ": " + (result.enabled.contains(participant) ? "вкл." : "выкл.")
            }
        }
    }

}

/// A small, synthetic SVG regression case captured after the semantic tests
/// passed on the reviewed release. No user SVGs and no network are involved.
struct CompatibilityProbe: Codable {
    let ruleID: String
    let resolutionID: String?
    let input: String
    let plugins: [String]
    let floatPrecision: Int
    let transformPrecision: Int
    let multipass: Bool
    let pretty: Bool
    let expected: String

    var settings: OptimizationSettings {
        var result = OptimizationSettings()
        result.enabled = Set(plugins)
        result.floatPrecision = floatPrecision
        result.transformPrecision = transformPrecision
        result.multipass = multipass
        result.pretty = pretty
        return result
    }
}

struct CompatibilityRuleResult {
    let verified: Bool
    let verifiedResolutions: Set<String>
    let failures: [String]
}

/// A report is generated for the actual loaded JS context, not inferred from
/// the version string. Missing tests or changed output fail closed per rule/option.
struct CompatibilityReport {
    let version: String
    let checkedAt: Date
    let results: [String: CompatibilityRuleResult]
    let passedProbes: Int
    let totalProbes: Int
    let totalRules: Int
    let totalResolutions: Int

    var verifiedRules: Int { results.values.filter(\.verified).count }
    var verifiedResolutions: Int { results.values.reduce(0) { $0 + $1.verifiedResolutions.count } }
    var allVerified: Bool {
        totalRules > 0 && verifiedRules == totalRules && verifiedResolutions == totalResolutions && passedProbes == totalProbes
    }
    var summary: String {
        "Совместимость SVGO \(version): правил \(verifiedRules)/\(totalRules), решений \(verifiedResolutions)/\(totalResolutions), тестов \(passedProbes)/\(totalProbes)."
    }
    var log: [String] {
        [summary] + results.keys.sorted().flatMap { id in
            (results[id]?.failures ?? []).map { "\(id): \($0)" }
        }
    }

    func allows(ruleID: String, resolutionID: String) -> Bool {
        guard let result = results[ruleID], result.verified else { return false }
        return result.verifiedResolutions.contains(resolutionID)
    }

    static func evaluate(version: String, rules: [OptimizationInteraction],
                         probes: [CompatibilityProbe], run: (CompatibilityProbe) throws -> String) -> Self {
        var results: [String: CompatibilityRuleResult] = [:]
        var passed = 0
        var attempted = 0
        for rule in rules {
            let ruleProbes = probes.filter { $0.ruleID == rule.id }
            var failures: [String] = []
            // Check every test rather than short-circuiting; option-specific
            // failures must not hide an unrelated, still valid solution.
            func test(_ cases: [CompatibilityProbe], label: String) -> Bool {
                guard !cases.isEmpty else {
                    failures.append(label + ": отсутствуют контрольные примеры.")
                    return false
                }
                var matched = true
                for probe in cases {
                    attempted += 1
                    do {
                        if try run(probe) == probe.expected { passed += 1 }
                        else {
                            matched = false
                            failures.append(label + ": SVG-результат отличается от эталона.")
                        }
                    } catch {
                        matched = false
                        failures.append(label + ": " + String(error.localizedDescription.prefix(180)))
                    }
                }
                return matched
            }
            let verified = test(ruleProbes.filter { $0.resolutionID == nil }, label: "Правило")
            var options: Set<String> = []
            for option in rule.resolutions ?? [] {
                let matches = test(ruleProbes.filter { $0.resolutionID == option.id }, label: option.title)
                if verified && matches { options.insert(option.id) }
            }
            results[rule.id] = CompatibilityRuleResult(verified: verified,
                                                        verifiedResolutions: options, failures: failures)
        }
        // Unknown/unused probes are not treated as passing; mismatched
        // catalogue coverage needs a reviewed application update.
        let unresolved = max(0, probes.count - attempted)
        return Self(version: version, checkedAt: Date(), results: results, passedProbes: passed,
                    totalProbes: attempted + unresolved, totalRules: rules.count,
                    totalResolutions: rules.reduce(0) { $0 + ($1.resolutions?.count ?? 0) })
    }
}

enum PluginCatalog {
    struct Catalog: Decodable {
        let plugins: [PluginDescriptor]
        let interactionVersion: String?
        let interactions: [OptimizationInteraction]?
        let compatibilityProbes: [CompatibilityProbe]?
    }
    private static let catalog: Catalog? = {
        guard let url = Bundle.main.url(forResource: "plugins", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Catalog.self, from: data)
    }()
    static let all = catalog?.plugins ?? []
    static let interactionVersion = catalog?.interactionVersion
    static let compatibilityProbes = catalog?.compatibilityProbes ?? []
    static let interactions = (catalog?.interactions ?? []).sorted {
        $0.kind.priority < $1.kind.priority
    }
}

struct OptimizationSettings: Codable, Equatable {
    var floatPrecision = 3
    var transformPrecision = 5
    var multipass = false
    var pretty = false
    var enabled = Set(PluginCatalog.all.filter(\.enabledByDefault).map(\.id))
    var orderedPlugins: [String] { PluginCatalog.all.map(\.id).filter { enabled.contains($0) } }
    // Deterministic identity for cached results; plugin order is significant.
    var cacheKey: String {
        [String(floatPrecision), String(transformPrecision), String(multipass), String(pretty),
         orderedPlugins.joined(separator: ",")].joined(separator: "|")
    }
    static func saved() -> Self {
        guard let data = UserDefaults.standard.data(forKey: "optimizer.settings.v1"),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value.normalized(available: Set(PluginCatalog.all.map(\.id)))
    }
    func normalized(available: Set<String>) -> Self {
        var value = self
        value.floatPrecision = max(0, min(8, value.floatPrecision))
        value.transformPrecision = max(0, min(8, value.transformPrecision))
        value.enabled.formIntersection(available)
        return value
    }
    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: "optimizer.settings.v1")
        }
    }
}

struct SVGItem: Identifiable {
    var id = UUID()
    let name: String
    let url: URL?
    let source: String
    let raw: Data
    var collectionID: UUID? = nil
    var noun: NounAssetInfo? = nil
    var tagIDs: Set<UUID> = []
    var origin: SVGOrigin { noun == nil ? .manual : .nounProject }
    var output: EngineOutput?
    var state: ItemState = .pending
    var message: String?
    var autoQueued = false
    var optimizedWithSettings: String?
    var optimizedWithEngine: String?
    var bytes: Int { raw.count }
    var isReady: Bool { state == .ready && output != nil }
    func sizes(gzip: Bool) -> (Int, Int)? {
        guard let output, isReady else { return nil }
        return gzip ? (output.originalGzip, output.optimizedGzip) : (bytes, output.byteCount)
    }
    func savings(gzip: Bool) -> Double? {
        guard let (before, after) = sizes(gzip: gzip), before > 0 else { return nil }
        return 100 * (1 - Double(after) / Double(before))
    }
}
enum ItemState: String { case pending, working, ready, failed }
enum GalleryFilter: String, CaseIterable, Identifiable {
    case all, ready, pending, failed
    var id: String { rawValue }
    var title: String {
        switch self { case .all: "Все файлы"; case .ready: "Оптимизированные"; case .pending: "Ожидают обработки"; case .failed: "Ошибки" }
    }
    var symbol: String {
        switch self { case .all: "square.grid.2x2"; case .ready: "checkmark.circle"; case .pending: "clock"; case .failed: "exclamationmark.triangle" }
    }
    func includes(_ item: SVGItem) -> Bool {
        switch self { case .all: true; case .ready: item.isReady; case .pending: item.state == .pending || item.state == .working; case .failed: item.state == .failed }
    }
}
enum SidebarSelection: Hashable {
    case filter(GalleryFilter)
    case unfiled
    case collection(UUID)
    case origin(SVGOrigin)
    case nounSearch
}
enum PanelLayout {
    static let headerHeight: CGFloat = 60
    static let footerHeight: CGFloat = 44
}
enum SortMode: String, CaseIterable {
    case imported, name, size, savings
    var title: String {
        switch self { case .imported: "Порядок добавления"; case .name: "Имя"; case .size: "Исходный размер"; case .savings: "Экономия" }
    }
}
enum ViewMode: String, CaseIterable { case grid, list }

/// Pagination is applied after filtering and sorting, not to the underlying library.
struct GalleryPagination: Equatable {
    static let sizes = [15, 25, 50, 100, 150]
    static let defaultSize = 25
    let total: Int
    let size: Int
    let page: Int // zero based

    static func normalizedSize(_ value: Int) -> Int {
        sizes.contains(value) ? value : defaultSize
    }

    init(total: Int, size: Int, page: Int) {
        self.total = max(0, total)
        self.size = Self.normalizedSize(size)
        let count = max(1, self.total / self.size + (self.total % self.size == 0 ? 0 : 1))
        self.page = min(max(0, page), count - 1)
    }

    var pageCount: Int { max(1, total / size + (total % size == 0 ? 0 : 1)) }
    var range: Range<Int> {
        let start = page * size
        return start..<(start + min(size, total - start))
    }
    func page(containing index: Int) -> Int {
        guard total > 0 else { return 0 }
        return min(max(0, index), total - 1) / size
    }
}

/// Recognize a second click ourselves, so the first click is never deferred
/// by SwiftUI's competing single/double tap recognizers.
struct GalleryClickTracker {
    private var previous: (id: UUID, time: TimeInterval, position: CGPoint)?
    init() {}
    mutating func reset() { previous = nil }
    mutating func record(id: UUID, time: TimeInterval, position: CGPoint,
                         interval: TimeInterval, modified: Bool) -> Bool {
        guard !modified else { reset(); return false }
        if let last = previous, last.id == id,
           time >= last.time, time - last.time <= interval,
           abs(position.x - last.position.x) <= 6,
           abs(position.y - last.position.y) <= 6 {
            reset()
            return true
        }
        previous = (id, time, position)
        return false
    }
}

enum PreviewBackground: String, CaseIterable {
    case checker, white, black
    var title: String { switch self { case .checker: "Шахматный (авто)"; case .white: "Белый"; case .black: "Чёрный" } }
    func css(dark: Bool) -> String {
        switch self {
        case .checker:
            // Mid-gray squares for black AND white artwork in Dark Mode.
            // No inversion, tint, filter or modification of the SVG itself.
            if dark {
                return "background-color:#747679;background-image:conic-gradient(#66686b 25%,#808285 0 50%,#66686b 0 75%,#808285 0);background-size:16px 16px;"
            }
            return "background-color:#fff;background-image:conic-gradient(#e9e9eb 25%,#fff 0 50%,#e9e9eb 0 75%,#fff 0);background-size:16px 16px;"
        case .white: return "background:#fff;"
        case .black: return "background:#1b1b1b;"
        }
    }
}
enum SVGError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(value) = self { return value }; return nil }
}
func byteText(_ bytes: Int) -> String {
    if bytes < 1000 { return "\(bytes) Б" }
    return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}
func percentText(_ value: Double) -> String {
    value >= 0 ? String(format: "−%.1f%%", value) : String(format: "+%.1f%%", -value)
}
