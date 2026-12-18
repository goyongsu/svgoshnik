import SwiftUI
import AppKit

@MainActor
final class NounProjectModel: ObservableObject {
    @Published var query = ""
    @Published var style: NounStyle = .all
    @Published var publicDomain = false
    @Published private(set) var connected = false
    @Published private(set) var checking = false
    @Published private(set) var lastCheck: NounConnectionCheck?
    @Published private(set) var results: [NounIcon] = []
    @Published private(set) var total: Int?
    @Published private(set) var usage: String?
    @Published private(set) var searching = false
    @Published private(set) var searched = false
    @Published private(set) var error: String?
    @Published private(set) var activeTerm = ""
    @Published private(set) var nextPage: String?
    @Published var connectionPresented = false
    @Published var selectedIcon: NounIcon?
    private var credentials: NounCredentials?
    private var loaded = false
    private var activeStyle: NounStyle = .all
    private var activePublicDomain = false
    private let api = NounAPI()
    private var searchTask: Task<Void, Never>?
    private var checkTask: Task<Void, Never>?
    private var checkGeneration = UUID()

    func loadCredentials() {
        guard !loaded else { return }
        loaded = true
        do {
            credentials = try NounKeychain.load()
            connected = credentials?.valid == true
            if connected {
                lastCheck = NounConnectionCheck.load()
            } else {
                lastCheck = nil
                NounConnectionCheck.save(nil)
            }
        } catch { self.error = NounAPI.message(error) }
    }
    func connect(key: String, secret: String) throws {
        let value = NounCredentials(key: key.trimmingCharacters(in: .whitespacesAndNewlines),
                                    secret: secret.trimmingCharacters(in: .whitespacesAndNewlines))
        try NounKeychain.save(value)
        credentials = value
        connected = true; loaded = true
        error = nil
        results = []; nextPage = nil; total = nil; searched = false; usage = nil
        resetCheck()
        checkConnection()
    }
    func disconnect() throws {
        guard !searching else { return }
        try NounKeychain.remove()
        resetCheck()
        credentials = nil; connected = false
        results = []; nextPage = nil; total = nil; searched = false; usage = nil; error = nil
        activeTerm = ""
    }
    func requestDisconnect() {
        do { try disconnect() }
        catch { self.error = NounAPI.message(error) }
    }

    private func resetCheck() {
        checkGeneration = UUID()
        checkTask?.cancel()
        checkTask = nil
        checking = false
        lastCheck = nil
        NounConnectionCheck.save(nil)
    }

    func checkConnection() {
        guard !checking, !searching, let credentials, credentials.valid else { return }
        checking = true
        error = nil
        let generation = UUID()
        checkGeneration = generation
        checkTask = Task {
            defer {
                if checkGeneration == generation {
                    checking = false
                    checkTask = nil
                }
            }
            do {
                let response = try await api.checkConnection(credentials: credentials)
                try Task.checkCancellation()
                guard generation == checkGeneration else { return }
                usage = response.summary
                let check = NounConnectionCheck(checkedAt: Date(), succeeded: true, detail: nil)
                lastCheck = check
                NounConnectionCheck.save(check)
            } catch {
                guard generation == checkGeneration, !Task.isCancelled else { return }
                let detail = NounAPI.message(error)
                let check = NounConnectionCheck(checkedAt: Date(), succeeded: false, detail: detail)
                lastCheck = check
                NounConnectionCheck.save(check)
                self.error = detail
            }
        }
    }

    func search(more: Bool = false) {
        guard !searching, !checking, let credentials else { return }
        let term = more ? activeTerm : query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, term.count <= 200 else { return }
        let page = more ? nextPage : nil
        if more && page == nil { return }
        let selectedStyle = more ? activeStyle : style
        let onlyPublic = more ? activePublicDomain : publicDomain
        if !more {
            activeTerm = term; activeStyle = selectedStyle; activePublicDomain = onlyPublic
            results = []; nextPage = nil; total = nil; searched = false
        }
        searching = true; error = nil
        searchTask = Task {
            defer { searching = false }
            do {
                let response = try await api.search(term, style: selectedStyle, publicDomain: onlyPublic,
                                                    page: page, credentials: credentials)
                try Task.checkCancellation()
                var seen = Set(results.map(\.id))
                results.append(contentsOf: response.icons.filter { $0.safeID && seen.insert($0.id).inserted })
                nextPage = response.next_page == page ? nil : response.next_page
                total = response.total
                usage = response.usage_limits?.summary
                if response.skippedCount > 0 {
                    self.error = "Часть результатов пропущена: \(response.skippedCount). API вернул записи без корректного ID."
                }
                searched = true
            } catch {
                self.error = NounAPI.message(error)
            }
        }
    }
    func cancelSearch() { searchTask?.cancel() }

    func download(_ icon: NounIcon) async throws -> Data {
        guard let credentials else { throw SVGError.message("Сначала подключите Noun Project.") }
        let result = try await api.download(icon, credentials: credentials)
        try Task.checkCancellation()
        if let summary = result.usage?.summary { usage = summary }
        return result.data
    }
}

@MainActor
struct NounProjectView: View {
    @ObservedObject var model: NounProjectModel
    @ObservedObject var workspace: Workspace
    @State private var confirmDisconnect = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if !model.connected {
                VStack(spacing: 12) {
                    Image(systemName: "globe").font(.system(size: 48, weight: .light)).foregroundStyle(Color.accentColor)
                    Text("Подключите Noun Project").font(.title2.weight(.semibold))
                    Text("Введите ключи API своего аккаунта, чтобы искать и добавлять SVG.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if let error = model.error { Text(error).font(.caption).foregroundStyle(AppPalette.warning).multilineTextAlignment(.center) }
                    Button("Подключить API…") { model.connectionPresented = true }.buttonStyle(.borderedProminent)
                    Link("Получить API Key", destination: URL(string: "https://thenounproject.com/developers/api-documentation/")!)
                        .font(.caption)
                }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                searchBar
                Divider()
                if let error = model.error {
                    HStack(alignment: .top) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(AppPalette.warning)
                        Text(error).font(.caption).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(error, forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .help("Копировать диагностику")
                        .accessibilityLabel("Копировать диагностику")
                    }.padding(12)
                    Divider()
                }
                if model.results.isEmpty {
                    if model.searching {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("Поиск иконок…").foregroundStyle(.secondary)
                            Button("Отменить") { model.cancelSearch() }
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ContentUnavailableView(model.searched ? "Ничего не найдено" : "Поиск SVG",
                            systemImage: "magnifyingglass",
                            description: Text(model.searched ? "Попробуйте другой запрос или стиль." : "Введите название иконки, например arrow, heart или coffee."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 135, maximum: 200), spacing: 12)], spacing: 12) {
                            ForEach(model.results) { icon in card(icon) }
                        }.padding(18)
                        if model.searching { ProgressView().controlSize(.small).padding() }
                        else if model.nextPage != nil {
                            Button("Показать ещё") { model.search(more: true) }
                                .disabled(model.checking).controlSize(.large).padding(.bottom, 18)
                        }
                    }
                }
            }
            Divider()
            HStack(spacing: 8) {
                if let usage = model.usage { Text(usage).font(.caption.monospacedDigit()) }
                Spacer()
                Link("Условия API", destination: URL(string: "https://thenounproject.com/api/")!).font(.caption)
            }.foregroundStyle(.secondary).padding(10)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .task { model.loadCredentials() }
        .sheet(isPresented: $model.connectionPresented) { NounConnectionSheet(model: model) }
        .sheet(item: $model.selectedIcon) { icon in NounImportSheet(model: model, workspace: workspace, icon: icon) }
        .alert("Выйти из Noun Project?", isPresented: $confirmDisconnect) {
            Button("Отмена", role: .cancel) {}
            Button("Выйти", role: .destructive) { model.requestDisconnect() }
        } message: {
            Text("API Key и Secret будут удалены из Связки ключей. Скачанные SVG и коллекции останутся в библиотеке.")
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Noun Project").font(.title2.weight(.semibold))
                if model.searched {
                    Text("\(model.results.count) из \(model.total.map { String($0) } ?? "—") · \(model.activeTerm)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 10)
            if model.connected {
                connectionStatus
                Button { model.checkConnection() } label: {
                    Label("Проверить", systemImage: "arrow.clockwise")
                }
                .disabled(model.checking || model.searching)
                .help("Проверить ключи запросом статистики API и обновить статус. Запрос может учитываться в лимите тарифа.")
                Button { confirmDisconnect = true } label: {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .frame(width: 20, height: 18)
                }
                .disabled(model.searching)
                .help("Выйти из Noun Project и удалить сохранённые ключи")
                .accessibilityLabel("Выйти из Noun Project")
            } else {
                Button { model.connectionPresented = true } label: {
                    Label("Подключение", systemImage: "key")
                }
            }
        }.padding(.horizontal, 18).frame(height: PanelLayout.headerHeight)
    }

    private var connectionStatus: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if model.checking {
                    ProgressView().controlSize(.small).frame(width: 12, height: 12)
                    Text("Проверка…").foregroundStyle(.secondary)
                } else {
                    Circle().fill(connectionColor).frame(width: 7, height: 7)
                    Text(connectionLabel)
                }
            }.font(.caption.weight(.medium))
            if let checkedAt = model.lastCheck?.checkedAt {
                Text("Проверено: " + checkedAt.formatted(date: .abbreviated, time: .standard))
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text("Проверок пока нет").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .help(model.lastCheck?.detail ?? "Статус и время последней завершённой проверки API. Нажмите «Проверить» для обновления.")
        .accessibilityElement(children: .combine)
    }

    private var connectionColor: Color {
        guard let lastCheck = model.lastCheck else { return .secondary }
        return lastCheck.succeeded ? AppPalette.success : AppPalette.warning
    }

    private var connectionLabel: String {
        guard let lastCheck = model.lastCheck else { return "Не проверено" }
        return lastCheck.succeeded ? "Подключён" : "Ошибка проверки"
    }

    private var searchBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Поиск иконок", text: $model.query).textFieldStyle(.plain)
                        .onSubmit { model.search() }
                }.padding(8).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                Button("Поиск") { model.search() }.buttonStyle(.borderedProminent)
                    .disabled(model.searching || model.checking || model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.query.count > 200)
                if model.searching {
                    Button { model.cancelSearch() } label: { Image(systemName: "xmark.circle") }
                        .help("Отменить запрос")
                }
            }
            HStack(spacing: 12) {
                Picker("Стиль", selection: $model.style) {
                    ForEach(NounStyle.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().frame(width: 120)
                HStack(spacing: 3) {
                    Toggle("Общественное достояние", isOn: $model.publicDomain)
                        .toggleStyle(.checkbox)
                        .help("Public Domain — показывать только иконки общественного достояния.")
                    SettingHelpButton(content: SettingHelp(
                        title: "Общественное достояние (Public Domain)",
                        description: "Фильтрует поиск по правовому статусу иконок. Работы, помеченные Public Domain, обычно разрешено копировать, изменять и использовать без обязательной атрибуции, в том числе в коммерческих проектах.",
                        values: "Вкл. — только иконки Public Domain. Выкл. — все доступные иконки, включая работы с лицензией CC BY или другими условиями использования.",
                        recommendation: "Полезно, если нужны иконки без обязательного указания автора. Условия лицензии конкретной иконки сохраняются при импорте. Public Domain не отменяет лимиты и возможную тарификацию API."
                    ))
                }
                Spacer()
            }.controlSize(.small)
        }.padding(14)
    }

    private func card(_ icon: NounIcon) -> some View {
        let imported = workspace.nounItem(icon.id)
        return VStack(alignment: .leading, spacing: 7) {
            NounThumbnail(icon: icon).frame(height: 106)
            Text(verbatim: icon.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            Text(verbatim: icon.creator?.name ?? icon.attribution ?? "Noun Project")
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            if let imported {
                if let id = imported.collectionID { CollectionLabel(path: workspace.collections.path(id)) }
                TagStrip(tags: workspace.itemTags(imported))
                Button { workspace.revealItem(imported.id) } label: {
                    Label("В библиотеке", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(AppPalette.success).frame(maxWidth: .infinity)
                }.buttonStyle(.borderless).controlSize(.small)
            } else {
                Button { model.selectedIcon = icon } label: {
                    Label("Добавить", systemImage: "plus").frame(maxWidth: .infinity)
                }.controlSize(.small)
            }
        }
        .padding(9)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 1))
        .contextMenu {
            if let imported { Button("Теги…") { workspace.requestTagEdit([imported.id]) } }
            if let page = icon.page { Link("Открыть на Noun Project", destination: page) }
            if let attribution = icon.attribution {
                Button("Копировать атрибуцию") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(attribution, forType: .string)
                }
            }
        }
    }
}

private struct NounThumbnail: View {
    let icon: NounIcon
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(AppPalette.nounCanvas)
            if let url = icon.thumbnail {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFit().padding(12)
                    case .empty: ProgressView().controlSize(.small).tint(AppPalette.nounCanvasInk)
                    case .failure: Image(systemName: "photo").foregroundStyle(AppPalette.nounCanvasInk)
                    @unknown default: EmptyView()
                    }
                }
            } else { Image(systemName: "photo").foregroundStyle(AppPalette.nounCanvasInk) }
        }.accessibilityLabel(icon.title)
    }
}

@MainActor
private struct NounConnectionSheet: View {
    @ObservedObject var model: NounProjectModel
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var secret = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Подключение Noun Project").font(.title2.weight(.semibold))
            Text("Ключи хранятся в Связке ключей macOS. После сохранения будет выполнена одна проверка подключения.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                Text("API Key").font(.caption).foregroundStyle(.secondary)
                SecureField("API Key", text: $key)
                Text("API Secret").font(.caption).foregroundStyle(.secondary)
                SecureField("API Secret", text: $secret)
            }
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(AppPalette.warning).font(.caption) }
            Link("Настройки и документация API", destination: URL(string: "https://thenounproject.com/developers/api-documentation/")!)
                .font(.caption)
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Сохранить") {
                    do { try model.connect(key: key, secret: secret); dismiss() }
                    catch { self.error = NounAPI.message(error) }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(22).frame(width: 440)
    }
}

@MainActor
private struct NounImportSheet: View {
    @ObservedObject var model: NounProjectModel
    @ObservedObject var workspace: Workspace
    let icon: NounIcon
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var collectionID: UUID?
    @State private var tagDraft = TagTree()
    @State private var chosenTags: Set<UUID> = []
    @State private var alsoFolder: URL?
    @State private var task: Task<Void, Never>?
    @State private var downloading = false
    @State private var started = Date()
    @State private var error: String?
    @State private var added: SVGItem?
    @State private var copyURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 14) {
                NounThumbnail(icon: icon).frame(width: 78, height: 78)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Добавить SVG").font(.title2.weight(.semibold))
                    Text(verbatim: icon.title).foregroundStyle(.secondary)
                    if let attribution = icon.attribution { Text(verbatim: attribution).font(.caption).foregroundStyle(.secondary) }
                    if let page = icon.page { Link("Источник", destination: page).font(.caption) }
                }
                Spacer()
            }
            if let added {
                VStack(alignment: .leading, spacing: 8) {
                    Label("SVG добавлен в библиотеку", systemImage: "checkmark.circle.fill").foregroundStyle(AppPalette.success).font(.headline)
                    Text(added.name).textSelection(.enabled)
                    if let id = added.collectionID { CollectionLabel(path: workspace.collections.path(id)) }
                    TagStrip(tags: workspace.itemTags(added))
                    if let copyURL { Text("Копия: \(copyURL.path)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                    if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(AppPalette.warning).font(.caption) }
                    HStack {
                        Button("Показать в Finder") {
                            if let url = added.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        }
                        Button("Открыть коллекцию") { workspace.revealItem(added.id); dismiss() }
                        Spacer()
                        Button("Готово") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 11) {
                    TextField("Название SVG", text: $name)
                    Text(NounFilename.name(name, fallback: "icon-" + icon.id)).font(.caption.monospaced()).foregroundStyle(.secondary)
                    Picker("Коллекция", selection: $collectionID) {
                        Text("Без коллекции").tag(nil as UUID?)
                        ForEach(workspace.allCollectionRows) { row in
                            Text(verbatim: workspace.collections.path(row.id)).tag(Optional(row.id))
                        }
                    }
                    TagSelectionEditor(tree: $tagDraft, chosen: $chosenTags)
                    if let license = icon.license_description {
                        Text("Лицензия источника: \(license)").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("Сохранить также в папку…") { selectFolder() }
                        if alsoFolder != nil {
                            Button { alsoFolder = nil } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain)
                        }
                    }
                    if let alsoFolder {
                        Text(alsoFolder.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(alsoFolder.path)
                    }
                    Text("Оригинал сохранится на Mac. Загрузка может учитываться в лимите API; права использования зависят от лицензии и тарифа.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.disabled(downloading)
                if downloading {
                    TimelineView(.periodic(from: started, by: 1)) { context in
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView().progressViewStyle(.linear)
                            let elapsed = max(0, Int(context.date.timeIntervalSince(started)))
                            Text(elapsed >= 8 ? "Сервер отвечает дольше обычного… \(elapsed) с" : "Загрузка и добавление SVG… \(elapsed) с")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(AppPalette.warning).font(.caption).textSelection(.enabled) }
                HStack {
                    Spacer()
                    Button(downloading ? "Отменить загрузку" : "Отмена") {
                        if downloading { task?.cancel() } else { dismiss() }
                    }.keyboardShortcut(.cancelAction)
                    Button(error == nil ? "Добавить SVG" : "Повторить") { add() }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .disabled(downloading || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }.padding(22).frame(width: 500)
        .interactiveDismissDisabled(downloading)
        .onAppear {
            if name.isEmpty {
                name = icon.title
                tagDraft = workspace.tags
                chosenTags = workspace.activeTagIDs
            }
        }
    }

    private func selectFolder() {
        let panel = NSOpenPanel()
        panel.title = "Папка для копии оригинала"
        panel.prompt = "Выбрать"
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        if panel.runModal() == .OK { alsoFolder = panel.url }
    }

    private func add() {
        guard !downloading else { return }
        downloading = true; error = nil; started = Date()
        let inputName = name
        let target = collectionID
        let folder = alsoFolder
        let draft = tagDraft
        let tagIDs = chosenTags
        task = Task {
            defer { downloading = false }
            do {
                if let existing = workspace.nounItem(icon.id) {
                    added = existing
                    return
                }
                let data = try await model.download(icon)
                try Task.checkCancellation()
                let result = try workspace.addNoun(data: data, info: icon.info, name: inputName, collectionID: target, tagIDs: tagIDs, draft: draft)
                added = result
                if let folder {
                    do { copyURL = try NounOriginalStore.copy(data, name: result.name, into: folder) }
                    catch { self.error = "SVG добавлен, но копию в выбранную папку сохранить не удалось: \(error.localizedDescription)" }
                }
            } catch { self.error = NounAPI.message(error) }
        }
    }
}
