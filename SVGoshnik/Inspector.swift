import SwiftUI

private extension InteractionKind {
    var label: String {
        switch self {
        case .conflict: "Противоречие"
        case .risk: "Совместный риск"
        case .overlap: "Перекрытие / ограничение"
        case .dependency: "Зависимость"
        }
    }
    var symbol: String {
        switch self {
        case .conflict: "exclamationmark.octagon"
        case .risk: "exclamationmark.triangle"
        case .overlap: "arrow.triangle.branch"
        case .dependency: "link"
        }
    }
    var color: Color {
        switch self {
        case .conflict: AppPalette.error
        case .risk: AppPalette.warning
        case .overlap, .dependency: Color.secondary
        }
    }
}

struct InteractionMatch: Identifiable {
    let rule: OptimizationInteraction
    let active: Bool
    let result: CompatibilityRuleResult?
    var id: String { rule.id }
    var verified: Bool { result?.verified == true }
    var fullyVerified: Bool { verified && (result?.verifiedResolutions.count ?? 0) == (rule.resolutions?.count ?? 0) }
    func allows(_ option: InteractionResolution) -> Bool {
        verified && result?.verifiedResolutions.contains(option.id) == true
    }
}

struct CompatibilityContext {
    let matches: [InteractionMatch]
    let currentVersion: String
    let report: CompatibilityReport?
    var verified: Bool { !matches.isEmpty && matches.allSatisfy(\.fullyVerified) }
    var active: [InteractionMatch] { matches.filter(\.active) }
    var conflicts: Int { active.filter { $0.rule.kind == .conflict }.count }
    var verifiedConflicts: Int { active.filter { $0.rule.kind == .conflict && $0.verified }.count }
    var risks: Int { active.filter { $0.rule.kind == .risk }.count }
    var other: Int { active.count - conflicts - risks }

    init(settings: OptimizationSettings, currentVersion: String, report: CompatibilityReport?, key: String? = nil) {
        self.currentVersion = currentVersion
        let actualReport = report?.version == currentVersion ? report : nil
        self.report = actualReport
        self.matches = PluginCatalog.interactions
            .filter { rule in key.map { rule.participants.contains($0) } ?? true }
            .map { rule in
                InteractionMatch(rule: rule, active: rule.isActive(in: settings),
                                 result: actualReport?.results[rule.id])
            }
            .sorted { a, b in
                if a.active != b.active { return a.active }
                if a.rule.kind.priority != b.rule.kind.priority {
                    return a.rule.kind.priority < b.rule.kind.priority
                }
                return a.rule.id < b.rule.id
            }
    }
    var scopeText: String {
        guard let report else {
            return "Проверка правил на SVGO \(currentVersion) ещё не завершена. Готовые решения временно недоступны."
        }
        let reference = PluginCatalog.interactionVersion ?? "не указана"
        return report.summary + " Эталоны SVGO \(reference). Проверены контрольные примеры, не конкретный файл."
    }
    var summary: String {
        if PluginCatalog.interactions.isEmpty { return "Каталог правил недоступен" }
        if conflicts == 0 && risks == 0 {
            return "Нет активных предупреждений по известным правилам"
        }
        return "Конфликты: \(conflicts) · Риски: \(risks)"
    }
}

/// The manual selection is a draft, so a change of several controls triggers
/// one settings update after Apply. Optimization of saved files is manual.
@MainActor
private struct InteractionManualEditor: View {
    @ObservedObject var workspace: Workspace
    let rule: OptimizationInteraction
    let verified: Bool
    let onApply: (OptimizationSettings) -> Void
    @State private var draft: OptimizationSettings

    init(workspace: Workspace, rule: OptimizationInteraction, verified: Bool,
         onApply: @escaping (OptimizationSettings) -> Void) {
        self.workspace = workspace
        self.rule = rule
        self.verified = verified
        self.onApply = onApply
        self._draft = State(initialValue: workspace.settings)
    }

    private func pluginBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { draft.enabled.contains(id) }, set: { enabled in
            if enabled { draft.enabled.insert(id) }
            else { draft.enabled.remove(id) }
        })
    }

    @ViewBuilder
    private func control(_ participant: String) -> some View {
        let name = OptimizationInteraction.participantName(participant)
        switch participant {
        case "@multipass":
            Toggle(name, isOn: $draft.multipass).toggleStyle(.checkbox)
        case "@floatPrecision":
            Stepper(value: $draft.floatPrecision, in: 0...8) {
                Text("\(name): \(draft.floatPrecision)").monospacedDigit()
            }
        case "@transformPrecision":
            Stepper(value: $draft.transformPrecision, in: 0...8) {
                Text("\(name): \(draft.transformPrecision)").monospacedDigit()
            }
        default:
            if !participant.hasPrefix("@") {
                Toggle(isOn: pluginBinding(participant)) {
                    Text(verbatim: name).fixedSize(horizontal: false, vertical: true)
                }.toggleStyle(.checkbox)
            }
        }
    }

    var body: some View {
        let current = workspace.settings
        let result = rule.applyingSelection(draft, to: current)
        let active = rule.isActive(in: result)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(rule.participants, id: \.self) { participant in
                control(participant)
            }
            if !verified {
                Text("Ручной выбор доступен, но правило для текущей версии движка не проверено.")
                    .foregroundStyle(AppPalette.warning).font(.caption)
            }
            Label(active ? "Сочетание останется активным" : "Условия сочетания не выполняются",
                  systemImage: active ? rule.kind.symbol : "checkmark.circle")
                .font(.caption)
                .foregroundStyle(active ? rule.kind.color : AppPalette.success)
                .fixedSize(horizontal: false, vertical: true)
            if result != current {
                Text(verbatim: rule.changes(from: current, to: result).joined(separator: "\n"))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Сбросить выбор") { draft = workspace.settings }
                    .disabled(result == current)
                Spacer(minLength: 4)
                Button("Применить выбор") {
                    onApply(rule.applyingSelection(draft, to: workspace.settings))
                }
                .buttonStyle(.borderedProminent)
                .disabled(result == current)
            }
            .controlSize(.small)
        }
        .padding(8)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        // External changes or a curated solution refresh the draft rather than
        // applying an obsolete copy of the optimization profile.
        .onChange(of: workspace.settings) { _, current in draft = current }
    }
}

@MainActor
private struct InteractionDetail: View {
    let match: InteractionMatch
    @ObservedObject var workspace: Workspace
    let onApply: (OptimizationInteraction, OptimizationSettings, String, String?) -> Void
    private var verified: Bool { match.verified }
    @State private var showAlternatives = false
    @State private var showManual = false
    private var rule: OptimizationInteraction { match.rule }
    private var active: Bool { rule.isActive(in: workspace.settings) }
    private var options: [InteractionResolution] { rule.resolutions ?? [] }
    private var recommended: InteractionResolution? { options.first(where: \.isRecommended) }

    @ViewBuilder
    private func option(_ resolution: InteractionResolution) -> some View {
        if let result = resolution.applying(to: workspace.settings, for: rule) {
            VStack(alignment: .leading, spacing: 5) {
                if resolution.isRecommended && match.allows(resolution) {
                    Label("Рекомендуем", systemImage: "checkmark.seal")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
                Text(verbatim: resolution.title).font(.subheadline.weight(.semibold))
                Text(verbatim: resolution.detail).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: rule.changes(from: workspace.settings, to: result).joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !match.allows(resolution) {
                    Label("Решение требует повторной проверки", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(AppPalette.warning)
                }
                HStack {
                    Spacer()
                    if resolution.isRecommended {
                        applyButton(resolution).buttonStyle(.borderedProminent)
                    } else {
                        applyButton(resolution).buttonStyle(.bordered)
                    }
                }.controlSize(.small)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private func applyButton(_ resolution: InteractionResolution) -> some View {
        Button(rule.kind == .conflict && resolution.isRecommended ? "Разрешить конфликт" : "Применить") {
            guard match.allows(resolution),
                  let result = resolution.applying(to: workspace.settings, for: rule) else { return }
            onApply(rule, result, resolution.title, resolution.id)
        }
        .accessibilityLabel("Применить: \(resolution.title)")
        .disabled(!match.allows(resolution))
    }

    private func disclosureHeader(_ title: String, expanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) { expanded.wrappedValue.toggle() }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
                Text(verbatim: title).foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded.wrappedValue ? "Раскрыто" : "Свернуто")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 5) {
                Image(systemName: rule.kind.symbol)
                    .foregroundStyle(active && verified ? rule.kind.color : Color.secondary)
                Text(rule.kind.label).font(.caption.weight(.semibold))
                    .foregroundStyle(active && verified ? rule.kind.color : Color.secondary)
                Spacer(minLength: 4)
                Text(active ? "Активно" : "Неактивно")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(active ? Color.primary : Color.secondary)
            }
            Text(verbatim: rule.title).font(.subheadline.weight(.semibold))
            Text(verbatim: rule.names.joined(separator: " + "))
                .font(.caption.monospaced()).foregroundStyle(.secondary)
            Text(verbatim: rule.explanation).font(.system(size: 12))
                .textSelection(.enabled)
            Text("Рекомендация").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(verbatim: rule.recommendation).font(.system(size: 12))
                .textSelection(.enabled)
            if let result = match.result {
                if let failure = result.failures.first {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(AppPalette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            if active {
                if rule.kind == .dependency && verified {
                    Label("Это совместимая последовательность. Можно оставить оба параметра.",
                          systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(AppPalette.success)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if verified {
                    if let recommended {
                        option(recommended)
                    }
                    let alternatives = options.filter { !$0.isRecommended }
                    if !alternatives.isEmpty {
                        if recommended == nil && rule.kind != .dependency {
                            Text("Выберите вариант для своей задачи")
                                .font(.caption.weight(.semibold))
                            ForEach(alternatives) { option($0) }
                        } else {
                            disclosureHeader(recommended == nil ? "Варианты настроек" : "Другие варианты",
                                             expanded: $showAlternatives)
                            if showAlternatives {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(alternatives) { option($0) }
                                }.padding(.top, 6)
                            }
                        }
                    }
                } else {
                    Text("Готовые решения недоступны: правило не прошло контрольную проверку или проверка ещё не выполнена.")
                        .font(.caption).foregroundStyle(AppPalette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Условия правила сейчас не выполняются.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            disclosureHeader("Выбрать параметры вручную", expanded: $showManual)
            if showManual {
                InteractionManualEditor(workspace: workspace, rule: rule, verified: verified) { result in
                    onApply(rule, result, "Ручной выбор", nil)
                }.padding(.top, 6)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// A popover observes the live workspace independently of its presenting row.
/// Applying a patch assigns settings once and preserves the saved profile.
@MainActor
private struct CompatibilityRulesView: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var engineUpdater: EngineUpdater
    let key: String?
    let showsFilter: Bool
    @State private var onlyActive = true
    @State private var lastChange: AppliedChange?

    private struct AppliedChange {
        let title: String
        let before: OptimizationSettings
        let after: OptimizationSettings
        let changes: [String]
        let active: Bool
    }

    private var context: CompatibilityContext {
        CompatibilityContext(settings: workspace.settings, currentVersion: engineUpdater.version, report: engineUpdater.compatibility, key: key)
    }

    private func apply(_ rule: OptimizationInteraction, _ proposal: OptimizationSettings,
                       _ title: String, _ resolutionID: String?) {
        // Re-check the current engine report at the moment of applying.
        if let resolutionID {
            guard context.report?.allows(ruleID: rule.id, resolutionID: resolutionID) == true,
                  rule.isActive(in: workspace.settings) else { return }
        }
        let before = workspace.settings
        let after = rule.applyingSelection(proposal, to: before)
        guard before != after else { return }
        if resolutionID != nil && rule.isActive(in: after) { return }
        lastChange = AppliedChange(title: title, before: before, after: after,
                                   changes: rule.changes(from: before, to: after),
                                   active: rule.isActive(in: after))
        workspace.settings = after
    }

    @ViewBuilder
    private var feedback: some View {
        if let change = lastChange, workspace.settings == change.after {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top) {
                    Label("Настройки применены", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppPalette.success)
                    Spacer(minLength: 4)
                    Button("Отменить") {
                        // Do not undo an unrelated subsequent setting change.
                        guard workspace.settings == change.after else { return }
                        workspace.settings = change.before
                        lastChange = nil
                    }.controlSize(.small)
                }
                Text(verbatim: change.title).font(.caption.weight(.medium))
                Text(verbatim: change.changes.joined(separator: "\n"))
                    .font(.caption).foregroundStyle(.secondary)
                Text(change.active ? "Сочетание осталось активным." : "Условия этого сочетания больше не выполняются.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppPalette.success.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var ruleList: some View {
        VStack(alignment: .leading, spacing: 9) {
            let visible = showsFilter && onlyActive ? context.active : context.matches
            if visible.isEmpty {
                Text(showsFilter && onlyActive ? "Нет активных сочетаний по известным правилам." : "Каталог правил недоступен.")
                    .foregroundStyle(.secondary).font(.caption)
            }
            ForEach(visible) { match in
                InteractionDetail(match: match, workspace: workspace, onApply: apply)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(verbatim: context.scopeText)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if showsFilter {
                HStack {
                    if let report = context.report {
                        Text("Проверено: \(report.checkedAt.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if engineUpdater.recheckingCompatibility {
                        ProgressView().controlSize(.small)
                    }
                    Button("Перепроверить") {
                        Task { await engineUpdater.recheckRecommendations() }
                    }
                    .controlSize(.small)
                    .disabled(engineUpdater.busy || engineUpdater.recheckingCompatibility)
                    .help("Локальная проверка правил на действующем движке. Интернет не нужен.")
                }
                Picker("Сочетания", selection: $onlyActive) {
                    Text("Активные (\(context.active.count))").tag(true)
                    Text("Все (\(context.matches.count))").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            feedback
            ScrollView { ruleList }.frame(height: showsFilter ? 380 : 350)
        }
        .onAppear { onlyActive = !context.active.isEmpty }
        .onChange(of: workspace.settings) { _, current in
            if let lastChange, current != lastChange.after { self.lastChange = nil }
        }
    }
}

/// Opening help is harmless; only explicit Apply controls inside change settings.
struct SettingHelp {
    let title: String
    let description: String
    var values: String? = nil
    var recommendation: String? = nil
    var warning: String? = nil
    var identifier: String? = nil
    var compatibility: CompatibilityContext? = nil

    var activeConflict: Bool { (compatibility?.conflicts ?? 0) > 0 }
    var activeRisk: Bool { (compatibility?.risks ?? 0) > 0 }
    var symbol: String {
        if (compatibility?.verifiedConflicts ?? 0) > 0 { return "exclamationmark.octagon" }
        if warning != nil || activeRisk || activeConflict { return "exclamationmark.triangle" }
        return "info.circle"
    }
    var color: Color {
        if (compatibility?.verifiedConflicts ?? 0) > 0 { return AppPalette.error }
        if warning != nil || activeRisk || activeConflict { return AppPalette.warning }
        return .secondary
    }
    var tooltip: String {
        var lines = [String]()
        if let context = compatibility, context.conflicts + context.risks > 0 {
            lines.append(context.summary)
            if !context.verified { lines.append("Некоторые сочетания требуют проверки.") }
        }
        lines.append(warning.map { "Важно: " + $0 } ?? description)
        lines.append("Нажмите для подробностей.")
        return lines.joined(separator: "\n")
    }
}

@MainActor
struct SettingHelpButton: View {
    let content: SettingHelp
    var workspace: Workspace? = nil
    var engineUpdater: EngineUpdater? = nil
    var compatibilityKey: String? = nil
    @State private var presented = false
    @State private var showCompatibility = false

    var body: some View {
        Button {
            showCompatibility = content.compatibility?.active.contains {
                $0.rule.kind != .dependency
            } ?? false
            presented.toggle()
        } label: {
            Image(systemName: content.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(content.color)
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(content.tooltip)
        .accessibilityLabel("Справка: \(content.title)")
        .accessibilityHint(content.tooltip)
        .popover(isPresented: $presented, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: content.symbol)
                        .foregroundStyle(content.color)
                        .font(.title3)
                    Text(verbatim: content.title)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { presented = false } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Закрыть справку")
                    .keyboardShortcut(.cancelAction)
                }
                if let context = content.compatibility, !context.matches.isEmpty,
                   let workspace, let engineUpdater {
                    Picker("Справка", selection: $showCompatibility) {
                        Text("Параметр").tag(false)
                        Text("Совместимость (\(context.matches.count))").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    if showCompatibility {
                        CompatibilityRulesView(workspace: workspace, engineUpdater: engineUpdater,
                                               key: compatibilityKey ?? content.identifier, showsFilter: false)
                    } else {
                        ScrollView { helpDetails }.frame(height: 380)
                    }
                } else {
                    helpDetails
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .frame(width: content.compatibility?.matches.isEmpty == false ? 390 : 350, alignment: .leading)
        }
    }

    private var helpDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            helpSection("Что делает", content.description)
            if let values = content.values {
                helpSection("Значения", values)
            }
            if let recommendation = content.recommendation {
                helpSection("Когда использовать", recommendation)
            }
            if let warning = content.warning {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(AppPalette.warning)
                    helpSection("Важно", warning)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppPalette.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }
            if let identifier = content.identifier {
                Divider()
                Text("SVGO · \(identifier)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func helpSection(_ heading: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heading).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(verbatim: detail)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor
private struct CompatibilitySummary: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var engineUpdater: EngineUpdater
    @State private var presented = false
    private var context: CompatibilityContext {
        CompatibilityContext(settings: workspace.settings, currentVersion: engineUpdater.version, report: engineUpdater.compatibility)
    }
    private var color: Color {
        if context.verifiedConflicts > 0 { return AppPalette.error }
        if !context.verified { return AppPalette.warning }
        if context.risks > 0 { return AppPalette.warning }
        return PluginCatalog.interactions.isEmpty ? Color.secondary : AppPalette.success
    }
    private var symbol: String {
        if context.verifiedConflicts > 0 { return "exclamationmark.octagon" }
        if context.risks + context.conflicts > 0 || !context.verified { return "exclamationmark.triangle" }
        return "checkmark.circle"
    }
    var body: some View {
        Button {
            presented = true
        } label: {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: symbol).font(.title3).foregroundStyle(color)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Совместимость").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(verbatim: context.summary)
                        .font(.caption).foregroundStyle(color)
                        .fixedSize(horizontal: false, vertical: true)
                    if context.other > 0 {
                        Text("Другие активные сочетания: \(context.other)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    if !context.verified {
                        Text(context.report == nil ? "Проверка совместимости…" : "Часть правил или решений требует проверки").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Совместимость: \(context.summary)")
        .help("Сочетания, рекомендации и решения. Изменения применяются только по вашей команде.")
        .popover(isPresented: $presented, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Совместимость параметров").font(.headline)
                    Spacer()
                    Button { presented = false } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Закрыть")
                }
                CompatibilityRulesView(workspace: workspace, engineUpdater: engineUpdater,
                                       key: nil, showsFilter: true)
            }
            .padding(16)
            .frame(width: 420)
        }
    }
}

@MainActor
struct InspectorView: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var engineUpdater: EngineUpdater
    @Binding var showOriginal: Bool
    @Binding var gzip: Bool
    @State private var pluginSearch = ""
    var filtered: [PluginDescriptor] {
        let q = pluginSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return PluginCatalog.all.filter {
            q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) || $0.id.localizedCaseInsensitiveContains(q)
                || $0.description.localizedCaseInsensitiveContains(q)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Оптимизация").font(.headline)
                Spacer()
                Menu {
                    Button("SVGOMG — по умолчанию") { workspace.settings = OptimizationSettings() }
                    Button("Бережная оптимизация") {
                        var settings = OptimizationSettings()
                        settings.enabled.subtract(["cleanupIds","removeUnknownsAndDefaults","removeHiddenElems","removeDesc","removeDeprecatedAttrs","mergePaths","convertPathData","convertTransform"])
                        settings.floatPrecision = 6; settings.transformPrecision = 8
                        workspace.settings = settings
                    }
                    Divider()
                    Button("Включить все плагины") { workspace.settings.enabled = Set(PluginCatalog.all.map(\.id)) }
                    Button("Отключить все плагины") { workspace.settings.enabled = [] }
                    Divider()
                    Button("Сохранить текущие как профиль…") { workspace.saveOptimizationProfile() }
                    ForEach(workspace.optimizationProfiles.sorted) { profile in
                        Button {
                            workspace.applyOptimizationProfile(profile.id)
                        } label: {
                            if workspace.matchingProfile?.id == profile.id {
                                Label(profile.name, systemImage: "checkmark")
                            } else { Text(verbatim: profile.name) }
                        }
                    }
                    if !workspace.optimizationProfiles.sorted.isEmpty {
                        Menu("Управление профилями") {
                            ForEach(workspace.optimizationProfiles.sorted) { profile in
                                Menu(profile.name) {
                                    Button("Обновить текущими настройками…") { workspace.replaceOptimizationProfile(profile.id) }
                                    Button("Переименовать…") { workspace.renameOptimizationProfile(profile.id) }
                                    Button("Удалить…", role: .destructive) { workspace.deleteOptimizationProfile(profile.id) }
                                }
                            }
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Предустановки и сохранённые профили оптимизации")
                SettingHelpButton(content: SettingHelp(
                    title: "Предустановки",
                    description: "Быстро меняют набор активных плагинов и, для стандартного и бережного режимов, числовые настройки.",
                    values: "SVGOMG — исходные настройки (точность 3/5). Бережная — часть преобразований выключена, точность 6/8. Все / ни одного — меняется только набор плагинов.",
                    recommendation: "Начните со стандартного режима; для сложной графики попробуйте бережный и сравните с оригиналом.",
                    warning: "Включение всех плагинов активирует и рискованные, в том числе удаление растров, CSS и viewBox. Бережная предустановка тоже не гарантирует идентичность."
                ))
            }
            .padding(.horizontal, 14)
            .frame(height: PanelLayout.headerHeight)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 5) {
                        if let profile = workspace.matchingProfile {
                            Label(profile.name, systemImage: "bookmark.fill")
                                .font(.caption).lineLimit(1).help("Активный профиль: " + profile.name)
                        } else {
                            Text("Текущие настройки").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Button { workspace.saveOptimizationProfile() } label: {
                            Label("Сохранить профиль", systemImage: "bookmark")
                        }.controlSize(.small)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        let outdated = workspace.outdatedCount(engineVersion: engineUpdater.version)
                        let pending = workspace.visible.filter { $0.state == .pending && !$0.autoQueued }.count
                        if outdated > 0 || pending > 0 {
                            Label("В текущем списке требуют оптимизации: \(outdated + pending)", systemImage: "clock.arrow.circlepath")
                                .font(.caption.weight(.medium)).foregroundStyle(AppPalette.warning)
                            Text("Сохранённые результаты не пересчитываются автоматически. Новые SVG обрабатываются при добавлении.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button(workspace.manualOptimizationTitle) { workspace.restart() }
                                .controlSize(.small).disabled(!workspace.canOptimizeCurrentTarget)
                        } else {
                            Text("Новые SVG — автоматически. ⌘R — выбранные SVG или весь текущий список.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    GroupBox {
                        VStack(alignment: .leading, spacing: 9) {
                            toggleRow("Показать оригиналы", isOn: $showOriginal, content: SettingHelp(
                                title: "Показать оригиналы",
                                description: "Переключает изображения в галерее между исходными и оптимизированными. Превью хранятся на диске и актуализируются при выборе SVG или вручную. Не меняет оптимизацию или экспорт.",
                                values: "Вкл. — исходный SVG. Выкл. — готовый результат (по умолчанию).",
                                recommendation: "Переключайте для быстрой проверки внешнего вида. Для точного сравнения откройте подробный просмотр."
                            ))
                            toggleRow("Сравнивать gzip", isOn: $gzip, content: SettingHelp(
                                title: "Сравнивать gzip",
                                description: "Показывает размеры исходного и готового SVG после gzip-сжатия и рассчитывает экономию по ним.",
                                values: "Вкл. — gzip (по умолчанию). Выкл. — фактические байты SVG.",
                                recommendation: "gzip полезен для оценки передачи по сети; выключайте для оценки размера на диске. Экспорт всегда остаётся обычным SVG, а не SVGZ."
                            ))
                            Divider()
                            toggleRow("Форматировать SVG", isOn: $workspace.settings.pretty, content: SettingHelp(
                                title: "Форматировать SVG",
                                description: "Добавляет переносы строк и отступы в выходную разметку.",
                                values: "Вкл. — читаемый XML с отступом 2 пробела. Выкл. — компактная запись (по умолчанию).",
                                recommendation: "Включайте для ручного редактирования кода. Выключайте, когда важен минимальный размер."
                            ))
                            toggleRow("Многопроходная оптимизация", isOn: $workspace.settings.multipass, compatibilityKey: "@multipass", content: SettingHelp(
                                title: "Многопроходная оптимизация",
                                description: "Повторно применяет выбранные плагины, пока результат становится меньше, в пределах лимита движка.",
                                values: "Вкл. — несколько проходов (до 10 в SVGO). Выкл. — один проход (по умолчанию).",
                                recommendation: "Включайте, если хотите дополнительно уменьшить файл; обработка может занять больше времени и не всегда даст выигрыш.",
                                warning: "Повторное округление и преобразование может накапливать изменения в сложных SVG. Сравните результат."
                            ))
                            precision("Точность чисел", value: $workspace.settings.floatPrecision, compatibilityKey: "@floatPrecision", content: SettingHelp(
                                title: "Точность чисел",
                                description: "Задаёт целевое число знаков после запятой при округлении координат, размеров и других числовых значений в активных плагинах.",
                                values: "0–8, шаг 1; по умолчанию 3. На примере 1,23456789: 0 → 1; 1 → 1,2; 3 → 1,235; 5 → 1,23457; 8 → 1,23456789. SVGO может дополнительно сокращать запись.",
                                recommendation: "0–2 — агрессивное сжатие простых форм. 3–4 — обычные иконки. 5–6 — сложная графика. 7–8 — высокая точность, обычно больше байтов.",
                                warning: "Низкие значения могут менять форму и прозрачность. При 0 плагин Round/rewrite numbers специально использует 1 знак, остальные могут округлять до целых. Это не округление всех чисел документа."
                            ))
                            precision("Точность трансформаций", value: $workspace.settings.transformPrecision, compatibilityKey: "@transformPrecision", content: SettingHelp(
                                title: "Точность трансформаций",
                                description: "Управляет точностью вычислений и записи коэффициентов преобразований при оптимизации transform, градиентов, паттернов и пересчёте путей.",
                                values: "0–8, шаг 1; по умолчанию 5. Например, при прямом округлении коэффициент 0,70710678 даёт 0 → 1; 2 → 0,71; 5 → 0,70711; 8 → 0,70710678. Конкретный вывод зависит и от точности чисел и плагинов.",
                                recommendation: "0–2 — грубо, обычно нежелательно. 3–4 — простые преобразования. 5 — баланс. 6–8 — сложные повороты, масштабирование, градиенты.",
                                warning: "Малое значение может изменить геометрию, наклон, масштаб или размещение элементов; больше знаков обычно означает больше байтов."
                            ))
                        }.padding(5)
                    } label: { Text("Общие настройки").font(.subheadline.weight(.semibold)) }
                    CompatibilitySummary(workspace: workspace, engineUpdater: engineUpdater)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Плагины").font(.headline)
                            Spacer()
                            Text("\(workspace.settings.enabled.count) / \(PluginCatalog.all.count)")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 10) {
                                Label("Справка", systemImage: "info.circle").foregroundStyle(.secondary)
                                Label("Риск", systemImage: "exclamationmark.triangle").foregroundStyle(AppPalette.warning)
                            }
                            Label("Активный конфликт", systemImage: "exclamationmark.octagon").foregroundStyle(AppPalette.error)
                        }
                        .font(.caption)
                        Text("Нажмите значок для справки и сочетаний. Треугольник означает риск, а не ошибку; красный значок — противоречивые активные настройки.")
                            .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            TextField("Найти плагин", text: $pluginSearch).textFieldStyle(.plain)
                                .help("Поиск по названию, идентификатору или русскому описанию")
                            if !pluginSearch.isEmpty {
                                Button { pluginSearch = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                                    .accessibilityLabel("Очистить поиск")
                            }
                        }.padding(7).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        ForEach(filtered) { plugin in
                            toggleRow(plugin.name, isOn: Binding(get: { workspace.settings.enabled.contains(plugin.id) },
                                set: { enabled in
                                    if enabled { workspace.settings.enabled.insert(plugin.id) }
                                    else { workspace.settings.enabled.remove(plugin.id) }
                                }), content: SettingHelp(
                                    title: plugin.name,
                                    description: plugin.description,
                                    values: "Вкл. — применить этот плагин. Выкл. — пропустить его. Другие активные плагины всё ещё могут изменять те же данные. По умолчанию: \(plugin.enabledByDefault ? "вкл." : "выкл.").",
                                    recommendation: plugin.recommendation,
                                    warning: plugin.warning,
                                    identifier: plugin.id
                                ))
                        }
                        if filtered.isEmpty { Text("Ничего не найдено").font(.caption).foregroundStyle(.secondary) }
                    }
                    Text("Совпадает с набором настроек SVGOMG. Ни один режим не гарантирует визуальную идентичность; сохраняйте оригинал.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Сбросить настройки") { workspace.settings = OptimizationSettings(); showOriginal = false; gzip = true }
                        .frame(maxWidth: .infinity).controlSize(.regular)
                        .help("Восстановить стандартный набор плагинов, точность 3/5, компактный SVG, один проход и сравнение gzip.")
                }.padding(14)
            }
            .scrollContentBackground(.hidden)
            Divider()
            HStack {
                Circle().fill(!engineUpdater.loaded ? Color.secondary : (engineUpdater.ready && engineUpdater.warning == nil ? AppPalette.success : AppPalette.warning))
                    .frame(width: 6, height: 6)
                    .help(engineUpdater.warning ?? (engineUpdater.ready ? "Движок готов" : "Запуск движка"))
                Text("SVGO \(engineUpdater.version)").font(.caption.monospacedDigit())
                Spacer(minLength: 4)
                Button { engineUpdater.presented = true } label: {
                    Label("Проверить", systemImage: "arrow.clockwise")
                        .font(.caption)
                }
                .controlSize(.small)
                .help("Проверить обновления SVGO и открыть историю")
                Link(destination: URL(string: "https://svgo.dev/docs/plugins/")!) {
                    Image(systemName: "questionmark.circle").font(.system(size: 13))
                }.help("Документация SVGO").accessibilityLabel("Документация SVGO")
            }.foregroundStyle(.secondary).padding(.horizontal, 12).frame(height: PanelLayout.footerHeight)
        }.background(AppPalette.inspectorSurface)
    }

    private func withCompatibility(_ content: SettingHelp, key: String?) -> SettingHelp {
        guard let key = key ?? content.identifier else { return content }
        var result = content
        result.compatibility = CompatibilityContext(settings: workspace.settings,
                                                     currentVersion: engineUpdater.version, report: engineUpdater.compatibility, key: key)
        return result
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>, compatibilityKey: String? = nil, content: SettingHelp) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Toggle(isOn: isOn) {
                Text(verbatim: title).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.checkbox)
            Spacer(minLength: 0)
            SettingHelpButton(content: withCompatibility(content, key: compatibilityKey),
                              workspace: workspace, engineUpdater: engineUpdater, compatibilityKey: compatibilityKey)
        }
    }

    private func precision(_ title: String, value: Binding<Int>, compatibilityKey: String? = nil, content: SettingHelp) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title).font(.caption)
                Spacer(minLength: 0)
                Text("\(value.wrappedValue)").monospacedDigit().foregroundStyle(.secondary)
                SettingHelpButton(content: withCompatibility(content, key: compatibilityKey),
                              workspace: workspace, engineUpdater: engineUpdater, compatibilityKey: compatibilityKey)
            }
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0) }), in: 0...8, step: 1)
                .accessibilityLabel(title)
                .accessibilityValue("\(value.wrappedValue) из 8")
                .help("0–8, шаг 1. " + content.description)
            HStack {
                Text("0"); Spacer(); Text("8")
            }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}
