import SwiftUI
import AppKit

@MainActor
final class EngineUpdater: ObservableObject {
    @Published var presented = false
    @Published private(set) var version = SVGEngine.bundledVersion
    @Published private(set) var compatibility: CompatibilityReport?
    @Published private(set) var recheckingCompatibility = false
    @Published private(set) var ready = false
    @Published private(set) var loaded = false
    @Published private(set) var warning: String?
    @Published private(set) var storageBlocked = false
    @Published private(set) var previous: String?
    @Published private(set) var history: [EngineHistoryEntry] = []
    @Published private(set) var notes: [EngineReleaseNote] = []
    @Published private(set) var log: [String] = []
    @Published private(set) var offer: EngineUpdateOffer?
    @Published private(set) var status = "Готов к проверке"
    @Published private(set) var busy = false
    @Published private(set) var failed = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var lastChecked: Date?
    private let client = EngineUpdateClient()

    init() {
        if let saved = EngineCheckRecord.load() {
            notes = saved.notes
            log = saved.log
            lastChecked = saved.date
        }
    }
    private func apply(_ value: EngineStatus) {
        version = value.version
        compatibility = value.compatibility
        ready = value.ready
        previous = value.previousVersion
        history = value.history
        warning = value.warning
        storageBlocked = value.storageBlocked
        loaded = true
    }
    func refresh() async { apply(await SVGEngine.shared.status()) }

    func recheckRecommendations() async {
        guard !busy, !recheckingCompatibility else { return }
        recheckingCompatibility = true
        compatibility = nil
        defer { recheckingCompatibility = false }
        apply(await SVGEngine.shared.recheckCompatibility())
    }
    private func append(_ text: String) {
        let stamp = Date().formatted(date: .omitted, time: .standard)
        log.append("[\(stamp)] \(text)")
    }
    private func persistCheck() {
        let date = Date()
        do {
            try EngineCheckRecord(date: date, notes: notes, log: log).save()
            lastChecked = date
        } catch {
            append("Не удалось сохранить журнал: \(error.localizedDescription)")
            failed = true
            status += " · журнал не сохранён"
        }
    }

    func check() async {
        guard !busy, !recheckingCompatibility else { return }
        busy = true; failed = false; offer = nil; progress = 0.1
        status = "Проверка обновлений…"
        log = []
        append("Проверка официального реестра npm и GitHub.")
        defer { busy = false; persistCheck() }
        await refresh()
        append("Текущий движок: SVGO \(version)")
        if let compatibility { append(compatibility.summary) }
        if let warning { append(warning) }
        do {
            progress = 0.25
            let (candidate, latest, releaseNotes) = try await client.check(current: version) { self.append($0) }
            offer = candidate
            // Do not discard cached notes when a later check finds nothing newer.
            if !releaseNotes.isEmpty { notes = releaseNotes }
            progress = 1
            if let candidate {
                status = "Доступно обновление SVGO \(candidate.release.version)"
                append(status)
                if storageBlocked { append("Установка заблокирована: хранилище движка недоступно.") }
            } else if let latest, let latestVersion = EngineVersion(latest), let current = EngineVersion(version),
                      latestVersion.major > current.major {
                status = "SVGO \(latest) требует новой версии приложения"
                append(status)
            } else {
                status = "Установлена актуальная совместимая версия"
                append(status)
            }
        } catch {
            failed = true; progress = 0; status = "Не удалось проверить обновления"
            append(error.localizedDescription)
        }
    }

    func install(workspace: Workspace) async {
        guard !busy, !recheckingCompatibility, !storageBlocked, let offer else { return }
        busy = true; failed = false; progress = 0.2
        status = "Загрузка официального пакета…"
        defer { busy = false; persistCheck() }
        do {
            let download = try await client.download(offer) { self.append($0) }
            progress = 0.7
            status = "Проверка совместимости и сохранение…"
            append("JavaScriptCore: проверка версии, API, 47 плагинов, gzip и контрольных примеров рекомендаций.")
            let result = try await SVGEngine.shared.install(download, notes: offer.notes, log: log)
            apply(result)
            append("SVGO \(version) активирован. Changelog и предыдущая версия сохранены.")
            if let compatibility { for line in compatibility.log { append(line) } }
            self.offer = nil
            progress = 1
            status = "Обновление установлено"
            append("Сохранённые результаты не изменены. Для перерасчёта откройте нужный список или выберите SVG, затем нажмите ⌘R.")
        } catch {
            failed = true; progress = 0
            status = "Обновление не установлено"
            append(error.localizedDescription)
            append("Действующая версия не изменена.")
            await refresh()
        }
    }

    func rollback(workspace: Workspace, toBundled: Bool) async {
        guard !busy, !recheckingCompatibility, !storageBlocked else { return }
        busy = true; failed = false; progress = 0.6
        status = "Проверка версии для отката…"
        log = []
        append("Откат SVGO \(version)")
        defer { busy = false; persistCheck() }
        do {
            apply(try await SVGEngine.shared.rollback(toBundled: toBundled))
            offer = nil
            progress = 1; status = "Восстановлен SVGO \(version)"
            append(status)
            if let compatibility { for line in compatibility.log { append(line) } }
            append("Сохранённые результаты не изменены. Для перерасчёта откройте нужный список или выберите SVG, затем нажмите ⌘R.")
        } catch {
            failed = true; progress = 0; status = "Не удалось выполнить откат"
            append(error.localizedDescription)
        }
    }
}

@MainActor
struct EngineUpdateSheet: View {
    @ObservedObject var updater: EngineUpdater
    @ObservedObject var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0
    @State private var confirmRollback = false
    @State private var rollbackBundled = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Обновление SVGO").font(.title2.weight(.semibold))
                        Text("Движок оптимизации SVG").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link("Релизы", destination: URL(string: "https://github.com/svg/svgo/releases")!)
                        .font(.caption)
                }
                HStack(spacing: 18) {
                    versionBlock("Текущая версия", updater.version)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    versionBlock("Доступная версия", updater.offer?.release.version ?? "—")
                    Spacer()
                }
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        if updater.busy {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: updater.failed ? "exclamationmark.triangle.fill" :
                                    (updater.progress == 1 ? "checkmark.circle.fill" : "info.circle"))
                                .foregroundStyle(updater.failed ? AppPalette.warning :
                                                    (updater.progress == 1 ? AppPalette.success : Color.secondary))
                        }
                        Text(updater.status).font(.subheadline.weight(.medium))
                        Spacer()
                    }
                    ProgressView(value: updater.progress).progressViewStyle(.linear)
                    if let report = updater.compatibility {
                        Label(report.summary, systemImage: report.allVerified ? "checkmark.circle" : "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(report.allVerified ? AppPalette.success : AppPalette.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let warning = updater.warning {
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(AppPalette.warning).textSelection(.enabled)
                    }
                }
                Picker("Раздел", selection: $tab) {
                    Text("Журнал операций").tag(0)
                    Text("Changelog").tag(1)
                    Text("История версий").tag(2)
                }.pickerStyle(.segmented).labelsHidden()
            }.padding(20)
            Divider()
            Group {
                if tab == 0 { operations }
                else if tab == 1 { changelog }
                else { history }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            Divider()
            HStack(spacing: 10) {
                Menu {
                    if let value = updater.previous {
                        Button("Вернуть SVGO \(value)…") { rollbackBundled = false; confirmRollback = true }
                    }
                    Button("Вернуть встроенный SVGO \(SVGEngine.bundledVersion)…") {
                        rollbackBundled = true; confirmRollback = true
                    }
                    .disabled(updater.version == SVGEngine.bundledVersion)
                } label: { Label("Откат", systemImage: "arrow.uturn.backward") }
                .disabled(updater.busy || updater.recheckingCompatibility || updater.storageBlocked || (updater.previous == nil && updater.version == SVGEngine.bundledVersion))
                Spacer()
                Button("Закрыть") { dismiss() }
                    .keyboardShortcut(.cancelAction).disabled(updater.busy || updater.recheckingCompatibility)
                Button("Проверить") { tab = 0; Task { await updater.check() } }
                    .disabled(updater.busy || updater.recheckingCompatibility)
                Button("Установить обновление") {
                    tab = 0
                    Task { await updater.install(workspace: workspace) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(updater.busy || updater.recheckingCompatibility || updater.offer == nil || updater.storageBlocked)
            }.padding(16)
        }
        .frame(width: 620, height: 550)
        .interactiveDismissDisabled(updater.busy)
        .confirmationDialog("Вернуть предыдущую версию SVGO?", isPresented: $confirmRollback) {
            Button("Выполнить откат") { tab = 0; Task { await updater.rollback(workspace: workspace, toBundled: rollbackBundled) } }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Сохранённые результаты SVG не изменятся. Повторный расчёт запускается вручную. Исходники и история обновлений сохранятся.") }
        .task { await updater.check() }
    }

    private func versionBlock(_ title: String, _ version: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(version).font(.title.weight(.semibold).monospacedDigit())
        }.frame(minWidth: 140, alignment: .leading)
    }

    private var operations: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if let date = updater.lastChecked {
                    Text("Последнее сохранение: \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(updater.log.joined(separator: "\n"), forType: .string)
                } label: { Label("Копировать", systemImage: "doc.on.doc") }
                .controlSize(.small).disabled(updater.log.isEmpty)
            }.padding(.horizontal, 14).padding(.vertical, 8)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(updater.log.enumerated()), id: \.offset) { _, line in
                            Text(verbatim: line).font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }.padding(14)
                }.onChange(of: updater.log.count, initial: true) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    private var changelog: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if updater.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("SVGO 4.1.0 · встроенный движок").font(.headline)
                            Spacer()
                            Link("GitHub", destination: URL(string: "https://github.com/svg/svgo/releases/tag/v4.1.0")!)
                                .font(.caption)
                        }
                        Text("Строже проверяются числовые ссылки XML на символы, усилена обработка скриптов и HTML внутри foreignObject, обновлены зависимости CSS-селекторов. Исправления 4.0.2 для путей и CSS-переменных также включены.")
                            .font(.system(size: 12)).textSelection(.enabled)
                        Text("Краткое описание встроенной версии. Полный официальный changelog открывается по ссылке.")
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(updater.notes.reversed()) { note in noteView(note) }
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func noteView(_ note: EngineReleaseNote) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("SVGO \(note.version)").font(.headline)
                if let date = note.publishedAt {
                    Text(date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Link("GitHub", destination: note.url).font(.caption)
            }
            // Render as plain text: remote Markdown cannot embed trackers, images or HTML.
            Text(verbatim: note.body)
                .font(.system(size: 12)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
        }
    }
    private var history: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if updater.history.isEmpty {
                    ContentUnavailableView("Нет истории обновлений", systemImage: "clock",
                        description: Text("Установленные версии, откаты и списки изменений будут храниться здесь."))
                }
                ForEach(updater.history.reversed()) { item in
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(item.notes) { note in noteView(note) }
                            Text(item.log.joined(separator: "\n"))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary).textSelection(.enabled)
                        }.padding(.vertical, 8)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(item.action): \(item.from) → \(item.to)").font(.subheadline.weight(.medium))
                            Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                }
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
