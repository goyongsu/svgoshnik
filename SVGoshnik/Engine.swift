import Foundation
import JavaScriptCore

struct EngineStatus {
    let version: String
    let ready: Bool
    let previousVersion: String?
    let warning: String?
    let storageBlocked: Bool
    let history: [EngineHistoryEntry]
    let compatibility: CompatibilityReport?
}

/// All JS contexts and state mutations are confined to the same private serial queue.
final class SVGEngine: @unchecked Sendable {
    static let shared = SVGEngine()
    static let bundledVersion = "4.1.0"
    private let queue = DispatchQueue(label: "svgoshnik.svgo", qos: .userInitiated)
    private var context: JSContext?
    private var state = EngineUpdateState()
    private var initialized = false
    private var storageBlocked = false
    private var warning: String?
    private var compatibilityReport: CompatibilityReport?

    private func onQueue<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try work()) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    func optimize(source: String, raw: Data, settings: OptimizationSettings) async throws -> (output: EngineOutput, version: String) {
        try await onQueue {
            self.prepare()
            guard let context = self.context else { throw SVGError.message(self.warning ?? "Движок недоступен.") }
            let output = try self.run(context, source, raw: raw, settings: settings)
            return (output, self.state.active?.version ?? Self.bundledVersion)
        }
    }

    func status() async -> EngineStatus {
        (try? await onQueue {
            self.prepare()
            return self.currentStatus()
        }) ?? EngineStatus(version: Self.bundledVersion, ready: false, previousVersion: nil,
                          warning: "Не удалось запустить движок.", storageBlocked: true, history: [], compatibility: nil)
    }

    private func currentStatus() -> EngineStatus {
        EngineStatus(version: state.active?.version ?? Self.bundledVersion, ready: context != nil,
                     previousVersion: state.previous?.version, warning: warning,
                     storageBlocked: storageBlocked, history: state.history, compatibility: compatibilityReport)
    }

    private func prepare() {
        guard !initialized else { return }
        initialized = true
        defer {
            if let context {
                compatibilityReport = checkCompatibility(context, version: state.active?.version ?? Self.bundledVersion)
            }
        }
        do { state = try EngineUpdateState.load() }
        catch {
            storageBlocked = true
            warning = "Не удалось прочитать историю SVGO. Файл сохранён без изменений: \(EngineUpdateState.url.path)"
        }
        if let active = state.active {
            do {
                context = try validatedContext(active)
                return
            } catch {
                warning = "Сохранённый SVGO \(active.version) не прошёл проверку. Выполнен откат: \(error.localizedDescription)"
                state.active = nil
                if let previous = state.previous, let valid = try? validatedContext(previous) {
                    state.active = previous
                    context = valid
                }
                state.previous = nil
                // Keep all history; persist the safe fallback if possible.
                state.history.append(EngineHistoryEntry(date: Date(), action: "Автоматический откат",
                    from: active.version, to: state.active?.version ?? Self.bundledVersion,
                    notes: [], log: [warning ?? ""]))
                do { try state.save() }
                catch { storageBlocked = true; warning = (warning ?? "") + "\nНе удалось сохранить откат: \(error.localizedDescription)" }
                if context != nil { return }
            }
        }
        do { context = try validatedContext(nil) }
        catch { warning = "Встроенный движок не запустился: \(error.localizedDescription)" }
    }

    func install(_ download: DownloadedEngine, notes: [EngineReleaseNote], log: [String]) async throws -> EngineStatus {
        try await onQueue {
            self.prepare()
            guard !self.storageBlocked else { throw SVGError.message("Хранилище SVGO недоступно для записи.") }
            let from = self.state.active?.version ?? Self.bundledVersion
            guard let current = EngineVersion(from), let target = EngineVersion(download.version),
                  target.major == current.major, target > current else {
                throw SVGError.message("Версия изменилась или обновление несовместимо.")
            }
            // Never replace a live engine until the new isolated context passes every test
            // AND the new state (including changelog) has been written atomically.
            let candidate = try self.validatedContext(download)
            let report = self.checkCompatibility(candidate, version: download.version)
            var next = self.state
            next.previous = next.active
            next.active = download
            next.history.append(EngineHistoryEntry(date: Date(), action: "Обновление", from: from,
                to: download.version, notes: notes, log: log + ["JavaScriptCore: версия, API, все плагины и gzip проверены."] + report.log))
            try next.save()
            self.state = next
            self.context = candidate
            self.compatibilityReport = report
            self.warning = nil
            return self.currentStatus()
        }
    }

    func rollback(toBundled: Bool) async throws -> EngineStatus {
        try await onQueue {
            self.prepare()
            guard !self.storageBlocked else { throw SVGError.message("Хранилище SVGO недоступно для записи.") }
            let target = toBundled ? nil : self.state.previous
            let from = self.state.active?.version ?? Self.bundledVersion
            let version = target?.version ?? Self.bundledVersion
            guard from != version else { return self.currentStatus() }
            let candidate = try self.validatedContext(target)
            let report = self.checkCompatibility(candidate, version: version)
            var next = self.state
            next.active = target
            next.previous = nil
            next.history.append(EngineHistoryEntry(date: Date(), action: "Откат", from: from,
                to: version, notes: [], log: ["Целевая версия проверена перед активацией."] + report.log))
            try next.save()
            self.state = next
            self.context = candidate
            self.compatibilityReport = report
            self.warning = nil
            return self.currentStatus()
        }
    }

    /// Re-run the same reviewed regression suite without network access.
    /// Must be called on the engine queue, against the context being activated.
    private func checkCompatibility(_ context: JSContext, version: String) -> CompatibilityReport {
        CompatibilityReport.evaluate(version: version, rules: PluginCatalog.interactions,
                                     probes: PluginCatalog.compatibilityProbes) { probe in
            try self.run(context, probe.input, raw: Data(probe.input.utf8), settings: probe.settings).data
        }
    }

    func recheckCompatibility() async -> EngineStatus {
        (try? await onQueue {
            self.prepare()
            if let context = self.context {
                self.compatibilityReport = self.checkCompatibility(context,
                    version: self.state.active?.version ?? Self.bundledVersion)
            }
            return self.currentStatus()
        }) ?? EngineStatus(version: Self.bundledVersion, ready: false, previousVersion: nil,
                          warning: "Не удалось проверить совместимость.", storageBlocked: true, history: [], compatibility: nil)
    }

    private func makeContext(_ download: DownloadedEngine?) throws -> JSContext {
        guard let context = JSContext() else { throw SVGError.message("Не удалось запустить JavaScriptCore.") }
        context.evaluateScript("globalThis.console={log:function(){},warn:function(){},error:function(){}};")
        for file in ["svgo", "pako", "bridge"] {
            guard let url = Bundle.main.url(forResource: file, withExtension: "js") else {
                throw SVGError.message("В приложении отсутствует \(file).js.")
            }
            let script: String
            if file == "svgo", let download { script = try download.script() }
            else { script = try String(contentsOf: url, encoding: .utf8) }
            context.exception = nil
            context.evaluateScript(script, withSourceURL: url)
            if let exception = context.exception { throw SVGError.message(exception.toString() ?? "Ошибка загрузки SVGO") }
        }
        return context
    }

    private func validatedContext(_ download: DownloadedEngine?) throws -> JSContext {
        let context = try makeContext(download)
        let version = download?.version ?? Self.bundledVersion
        let actual = context.evaluateScript("globalThis.svgo && svgo.VERSION")?.toString()
        guard actual == version, !PluginCatalog.all.isEmpty else {
            throw SVGError.message("Версия или API SVGO не совпадают с ожидаемыми.")
        }
        let expected = PluginCatalog.all.map(\.id)
        let supported = context.evaluateScript("JSON.stringify(svgo.builtinPlugins.map(p=>p.name))")?.toString() ?? ""
        guard let names = try? JSONDecoder().decode([String].self, from: Data(supported.utf8)),
              Set(expected).isSubset(of: Set(names)) else {
            throw SVGError.message("В новом SVGO отсутствуют поддерживаемые приложением плагины.")
        }
        let sample = ##"<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100"><!--test--><g><rect x="1.12345" width="10" height="20" fill="#ff0000"/></g></svg>"##
        let raw = Data(sample.utf8)
        let defaults = OptimizationSettings()
        let result = try run(context, sample, raw: raw, settings: defaults)
        guard result.width == 100, result.height == 100, result.byteCount < raw.count,
              result.originalGzip > 0, result.optimizedGzip > 0, result.data.contains("<svg") else {
            throw SVGError.message("Не пройдена контрольная оптимизация SVG.")
        }
        for name in expected {
            var settings = defaults
            settings.enabled = [name]
            _ = try run(context, sample, raw: raw, settings: settings)
        }
        return context
    }

    private func run(_ context: JSContext, _ source: String, raw: Data, settings: OptimizationSettings) throws -> EngineOutput {
        let config: [String: Any] = [
            "plugins": settings.orderedPlugins, "floatPrecision": settings.floatPrecision,
            "transformPrecision": settings.transformPrecision,
            "multipass": settings.multipass, "pretty": settings.pretty
        ]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: config), as: UTF8.self)
        context.exception = nil
        let result = context.objectForKeyedSubscript("svgoshnik")?.call(withArguments: [source, json, raw.base64EncodedString()])
        if let exception = context.exception {
            let message = exception.toString() ?? "Ошибка SVGO"
            context.exception = nil
            if message.localizedCaseInsensitiveContains("Invalid character entity") {
                throw SVGError.message(message + "\nПроверьте XML-ссылки на символы: SVGO 4.1.0 и новее отклоняет недопустимые коды символов XML.")
            }
            throw SVGError.message(message)
        }
        guard let value = result?.toString(), let data = value.data(using: .utf8) else {
            throw SVGError.message("SVGO не вернул результат.")
        }
        return try JSONDecoder().decode(EngineOutput.self, from: data)
    }
}
