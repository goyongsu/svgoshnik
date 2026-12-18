import Foundation
import CoreGraphics
import JavaScriptCore

@main
struct InteractionsSmoke {
    static func main() throws {
        var clicks = GalleryClickTracker()
        let a = UUID(), b = UUID()
        let origin = CGPoint(x: 10, y: 10)
        func record(_ id: UUID, _ time: TimeInterval, _ position: CGPoint = CGPoint(x: 10, y: 10), modified: Bool = false) -> Bool {
            clicks.record(id: id, time: time, position: position, interval: 0.5, modified: modified)
        }
        precondition(!record(a, 1)) // immediate selection
        precondition(record(a, 1.2)) // second click opens detail
        precondition(!record(a, 2))
        precondition(!record(b, 2.1)) // different card
        precondition(!record(b, 2.2, CGPoint(x: 50, y: 10))) // moved pointer
        precondition(!record(b, 2.3, modified: true)) // Cmd/Shift never open detail
        precondition(!record(b, 2.4))
        precondition(!record(b, 3.1)) // outside system click interval
        clicks.reset()
        precondition(!record(a, 3.2, origin))
        print("PASS: immediate click, double click, modifier/position/time disambiguation")
        // The same pagination model drives grid, list, keyboard selection and reveals.
        precondition(GalleryPagination.defaultSize == 25)
        precondition(GalleryPagination.sizes == [15, 25, 50, 100, 150])
        precondition(GalleryPagination.normalizedSize(0) == 25)
        precondition(GalleryPagination.normalizedSize(200) == 25)
        let empty = GalleryPagination(total: 0, size: 25, page: 10)
        precondition(empty.page == 0 && empty.pageCount == 1 && empty.range.isEmpty)
        let pageIDs = Array(0..<29)
        let first = GalleryPagination(total: pageIDs.count, size: 25, page: 0)
        let last = GalleryPagination(total: pageIDs.count, size: 25, page: 1)
        precondition(first.range == 0..<25 && last.range == 25..<29)
        precondition(Set(pageIDs[first.range]).isDisjoint(with: Set(pageIDs[last.range])))
        precondition(last.page(containing: 28) == 1)
        precondition(GalleryPagination(total: 25, size: 25, page: 1).page == 0)
        precondition(GalleryPagination(total: 29, size: 15, page: -1).range == 0..<15)
        for size in GalleryPagination.sizes {
            for total in [1, 15, 25, 29, 50, 100, 150, 151, 1001] {
                let initial = GalleryPagination(total: total, size: size, page: 0)
                let allIndices = (0..<initial.pageCount).flatMap {
                    Array(GalleryPagination(total: total, size: size, page: $0).range)
                }
                precondition(allIndices == Array(0..<total))
                let final = GalleryPagination(total: total, size: size, page: Int.max)
                precondition(final.range.upperBound == total && final.range.count > 0 && final.range.count <= size)
            }
        }
        print("PASS: page sizes, partial last page, zero results, deletion clamp, disjoint page selection and reveal index")
        let data = try Data(contentsOf: URL(fileURLWithPath: "SVGoshnik/Resources/plugins.json"))
        let catalog = try JSONDecoder().decode(PluginCatalog.Catalog.self, from: data)
        let rules = catalog.interactions ?? []
        precondition(catalog.interactionVersion == "4.1.0")
        precondition(rules.count == 19)
        let ids = Set(catalog.plugins.map(\.id))
        var optionCount = 0
        var recommendedCount = 0
        for rule in rules {
            let selected = Set(rule.participants.filter { ids.contains($0) })
            precondition(selected.count >= 2)
            var settings = OptimizationSettings()
            settings.enabled = selected
            settings.multipass = rule.participants.contains("@multipass")
            settings.floatPrecision = rule.maxFloatPrecision ?? 3
            settings.transformPrecision = rule.maxTransformPrecision ?? 5
            precondition(rule.isActive(in: settings), "Expected active rule: " + rule.id)
            var all = settings
            all.enabled = ids
            all.pretty = true
            let options = rule.resolutions ?? []
            precondition(!options.isEmpty)
            precondition(Set(options.map(\.id)).count == options.count)
            precondition(options.filter(\.isRecommended).count <= 1)
            for option in options {
                optionCount += 1
                if option.isRecommended { recommendedCount += 1 }
                guard let applied = option.applying(to: all, for: rule) else {
                    fatalError("Invalid resolution " + rule.id + "/" + option.id)
                }
                precondition(applied != all && !rule.isActive(in: applied))
                precondition(applied.pretty)
                for id in ids.subtracting(selected) {
                    precondition(applied.enabled.contains(id))
                }
                precondition(applied.floatPrecision >= all.floatPrecision)
                precondition(applied.transformPrecision >= all.transformPrecision)
                precondition(!rule.changes(from: all, to: applied).isEmpty)
                precondition(option.applying(to: applied, for: rule) == nil)
                precondition(rule.applyingSelection(applied, to: all) == applied)
            }
            // Manual editing must merge participants only, even when the draft
            // was based on an older profile.
            var draft = all
            draft.pretty = false
            draft.enabled.removeAll()
            draft.floatPrecision = 8
            draft.transformPrecision = 7
            draft.multipass = false
            let edited = rule.applyingSelection(draft, to: all)
            precondition(edited.pretty && edited.enabled.isDisjoint(with: selected))
            precondition(ids.subtracting(selected).isSubset(of: edited.enabled))
            precondition(edited.floatPrecision == (rule.participants.contains("@floatPrecision") ? 8 : all.floatPrecision))
            precondition(edited.transformPrecision == (rule.participants.contains("@transformPrecision") ? 7 : all.transformPrecision))
            precondition(edited.multipass == (rule.participants.contains("@multipass") ? false : all.multipass))
            for id in selected {
                var disabled = settings
                disabled.enabled.remove(id)
                precondition(!rule.isActive(in: disabled), rule.id + " missing " + id)
            }
            if rule.participants.contains("@multipass") {
                var disabled = settings
                disabled.multipass = false
                precondition(!rule.isActive(in: disabled), rule.id)
            }
            if let maximum = rule.maxFloatPrecision {
                var increased = settings
                increased.floatPrecision = maximum + 1
                precondition(!rule.isActive(in: increased), rule.id)
            }
            if let maximum = rule.maxTransformPrecision {
                var increased = settings
                increased.transformPrecision = maximum + 1
                precondition(!rule.isActive(in: increased), rule.id)
            }
        }
        precondition(optionCount == 45 && recommendedCount == 10)
        let probes = catalog.compatibilityProbes ?? []
        precondition(probes.count == 102)
        guard let context = JSContext() else { fatalError("JavaScriptCore unavailable") }
        context.evaluateScript("globalThis.console={log(){},warn(){},error(){}}")
        for file in ["svgo", "pako", "bridge"] {
            context.evaluateScript(try String(contentsOfFile: "SVGoshnik/Resources/" + file + ".js", encoding: .utf8))
            precondition(context.exception == nil)
        }
        precondition(context.evaluateScript("svgo.VERSION").toString() == catalog.interactionVersion)
        let actual = CompatibilityReport.evaluate(version: "4.1.0", rules: rules, probes: probes) { probe in
            let settings: [String: Any] = [
                "plugins": catalog.plugins.map(\.id).filter { probe.settings.enabled.contains($0) },
                "floatPrecision": probe.floatPrecision, "transformPrecision": probe.transformPrecision,
                "multipass": probe.multipass, "pretty": probe.pretty
            ]
            let json = String(decoding: try JSONSerialization.data(withJSONObject: settings), as: UTF8.self)
            context.exception = nil
            let value = context.objectForKeyedSubscript("svgoshnik")?.call(withArguments: [
                probe.input, json, Data(probe.input.utf8).base64EncodedString()
            ])
            if let error = context.exception { throw SVGError.message(error.toString()) }
            guard let output = value?.toString() else { throw SVGError.message("Empty result") }
            return try JSONDecoder().decode(EngineOutput.self, from: Data(output.utf8)).data
        }
        precondition(actual.allVerified, actual.log.joined(separator: "\n"))
        precondition(actual.passedProbes == 102 && actual.verifiedRules == 19 && actual.verifiedResolutions == 45)
        // No version-string gate: a future engine with matching test outputs
        // is allowed, but only for the options whose tests actually pass.
        let future = CompatibilityReport.evaluate(version: "4.9.0", rules: rules, probes: probes) { $0.expected }
        precondition(future.allVerified && future.allows(ruleID: "viewbox-dimensions", resolutionID: "preserve"))
        let changedOption = CompatibilityReport.evaluate(version: "4.9.0", rules: rules, probes: probes) {
            $0.ruleID == "viewbox-dimensions" && $0.resolutionID == "preserve" ? "<svg/>" : $0.expected
        }
        precondition(changedOption.verifiedRules == 19 && changedOption.verifiedResolutions == 44)
        precondition(!changedOption.allows(ruleID: "viewbox-dimensions", resolutionID: "preserve"))
        precondition(changedOption.allows(ruleID: "viewbox-dimensions", resolutionID: "responsive"))
        let changedRule = CompatibilityReport.evaluate(version: "4.9.0", rules: rules, probes: probes) {
            if $0.ruleID == "viewbox-dimensions" && $0.resolutionID == nil { throw SVGError.message("Changed parser") }
            return $0.expected
        }
        precondition(changedRule.verifiedRules == 18 && changedRule.verifiedResolutions == 42)
        precondition(!changedRule.allows(ruleID: "viewbox-dimensions", resolutionID: "fixed"))
        precondition(changedRule.allows(ruleID: "round-hidden", resolutionID: "precision"))
        let missing = CompatibilityReport.evaluate(version: "4.9.0", rules: rules, probes: []) { $0.expected }
        precondition(!missing.allVerified && missing.verifiedRules == 0 && missing.verifiedResolutions == 0)

        var settings = OptimizationSettings()
        settings.enabled = Set(catalog.plugins.filter(\.enabledByDefault).map(\.id))
        precondition(!rules.contains { $0.kind == .conflict && $0.isActive(in: settings) })
        settings.enabled = ids
        precondition(rules.contains { $0.kind == .conflict && $0.isActive(in: settings) })
        settings.enabled = []
        precondition(rules.allSatisfy { !$0.isActive(in: settings) })
        print("PASS: native activation, all resolution patches, JSC regression suite, future-version partial failure and missing-probe handling.")
    }
}
