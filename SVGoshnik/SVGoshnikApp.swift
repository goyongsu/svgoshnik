import SwiftUI
import AppKit

@main
@MainActor
struct SVGoshnikApp: App {
    @StateObject private var workspace = Workspace()
    @State private var appUpdater = AppUpdateStore()
    @AppStorage("appearance.theme") private var theme: AppTheme = .system
    var body: some Scene {
        Window("svgoshnik", id: "main") {
            ContentView(workspace: workspace, theme: $theme, appUpdater: appUpdater)
                .preferredColorScheme(theme.preferredScheme)
                .onChange(of: theme, initial: true) { _, value in value.applyToAppKit() }
        }
        .defaultSize(width: 1200, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Проверить обновления приложения…") {
                    appUpdater.show()
                    Task { await appUpdater.check(force: true) }
                }
                Divider()
            }
            CommandGroup(replacing: .newItem) {
                Button("Новая коллекция…") { workspace.createCollection() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Новая вложенная коллекция…") {
                    if let id = workspace.activeCollection { workspace.createCollection(parentID: id) }
                }
                .disabled(workspace.activeCollection == nil)
                Divider()
                Button("Добавить SVG…") { workspace.openFiles() }.keyboardShortcut("o")
                Button("Вставить SVG-код…") { workspace.pastePresented = true }.keyboardShortcut("v", modifiers: [.command, .shift])
                Divider()
                Button("Экспортировать выбранные в папку…") { workspace.export(selectedOnly: true, zip: false) }
                    .disabled(!workspace.selection.contains(where: \.isReady) || workspace.busy || workspace.exporting)
                Button("Экспортировать все…") { workspace.export(selectedOnly: false, zip: false) }
                    .keyboardShortcut("e").disabled(workspace.readyItems.isEmpty || workspace.busy || workspace.exporting)
                Button("Экспортировать все в ZIP…") { workspace.export(selectedOnly: false, zip: true) }
                    .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(workspace.readyItems.isEmpty || workspace.busy || workspace.exporting)
            }
            CommandMenu("Оформление") {
                Picker("Цветовая тема", selection: $theme) {
                    ForEach(AppTheme.allCases, id: \.self) { value in
                        Text(value.title).tag(value)
                    }
                }
            }
            CommandMenu("Оптимизация") {
                Button(workspace.manualOptimizationTitle) { workspace.restart() }
                    .keyboardShortcut("r").disabled(!workspace.canOptimizeCurrentTarget)
                if !workspace.selected.isEmpty {
                    Button("Оптимизировать весь текущий список") { workspace.optimizeCurrentScope() }
                        .disabled(workspace.visible.isEmpty || workspace.busy)
                }
                Button("Остановить очередь") { workspace.stop() }.disabled(!workspace.busy)
                Divider()
                Button("Обновить превью текущего списка") {
                    workspace.refreshPreviews(ids: Set(workspace.visible.map(\.id)))
                }.disabled(workspace.visible.isEmpty || workspace.busy || workspace.previewRefreshing)
                Button("Обновить превью выбранных") {
                    workspace.refreshPreviews(ids: workspace.selected)
                }.disabled(workspace.selected.isEmpty || workspace.busy || workspace.previewRefreshing || workspace.scope == .nounSearch)
                Divider()
                Button("Настройки по умолчанию") { workspace.settings = OptimizationSettings() }
            }
            CommandMenu("Файлы") {
                Button("Выбрать всё на странице (⌘A)") { workspace.selectAll() }
                    .disabled(workspace.scope == .nounSearch || workspace.pageItems.isEmpty)
                Button("Выбрать все результаты") { workspace.selectAllResults() }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .disabled(workspace.scope == .nounSearch || workspace.visible.isEmpty)
                Button("Снять выделение") { workspace.clearSelection() }
                    .disabled(workspace.selected.isEmpty)
                Button("Подробный просмотр") {
                    if let item = workspace.focused { workspace.openDetail(item.id) }
                }.keyboardShortcut("y", modifiers: [.command]).disabled(workspace.focused == nil)
                Button("Полноэкранный просмотр") { workspace.requestFullPreview() }
                    .disabled(workspace.focused == nil)
                Button("Теги выбранных SVG…") { workspace.requestTagEdit(workspace.selected) }
                    .disabled(workspace.selected.isEmpty)
                Button("Удалить выбранные") { workspace.removeSelection() }.keyboardShortcut(.delete, modifiers: [.command]).disabled(workspace.selected.isEmpty)
            }
        }
    }
}
