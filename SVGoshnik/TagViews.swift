import SwiftUI

struct TagChip: View {
    let tag: SVGTag
    var body: some View {
        Text(verbatim: tag.name.count > 22 ? String(tag.name.prefix(21)) + "…" : tag.name)
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .foregroundStyle(tag.color.ink)
            .background(tag.color.fill, in: RoundedRectangle(cornerRadius: 4))
            .fixedSize(horizontal: true, vertical: false)
            .help(tag.path)
    }
}

/// Keep narrow gallery cards readable: show the chips that fit, then a count.
struct TagStrip: View {
    let tags: [SVGTag]
    var body: some View {
        if !tags.isEmpty {
            ViewThatFits(in: .horizontal) {
                strip(limit: 3)
                strip(limit: 2)
                strip(limit: 1)
                strip(limit: 0)
            }
            .help(tags.map(\.path).joined(separator: ", "))
            .accessibilityLabel("Теги: " + tags.map(\.path).joined(separator: ", "))
        }
    }
    private func strip(limit: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(tags.prefix(limit))) { tag in TagChip(tag: tag) }
            if tags.count > limit {
                Text("+\(tags.count - limit)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }.fixedSize(horizontal: true, vertical: false)
    }
}

struct CollectionLabel: View {
    let path: String
    var body: some View {
        Label {
            Text(verbatim: path).lineLimit(1).truncationMode(.middle)
        } icon: { Image(systemName: "folder").font(.caption2) }
        .font(.caption2).foregroundStyle(.secondary)
        .help(path)
    }
}

struct TagColorPicker: View {
    @Binding var selected: TagColor
    var body: some View {
        HStack(spacing: 5) {
            ForEach(TagColor.allCases) { color in
                Button {
                    selected = color
                } label: {
                    ZStack {
                        Circle().fill(color.ink).frame(width: 19, height: 19)
                        if selected == color {
                            Circle().strokeBorder(Color.primary, lineWidth: 1.5).frame(width: 25, height: 25)
                            Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(color.fill)
                        }
                    }.frame(width: 25, height: 25).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(color.title)
                .accessibilityLabel(color.title)
                .accessibilityAddTraits(selected == color ? .isSelected : [])
            }
        }.accessibilityLabel("Цвет тега")
    }
}

struct TagDefinitionFields: View {
    let tree: TagTree
    var editingID: UUID? = nil
    @Binding var name: String
    @Binding var color: TagColor
    @Binding var parent: UUID?
    private var allowedParents: [CollectionRow] {
        let excluded = editingID.map { tree.branch($0) } ?? []
        return tree.rows().filter { !excluded.contains($0.id) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            TextField("Название тега", text: $name)
            Picker("Родительский тег", selection: $parent) {
                Text("Верхний уровень").tag(nil as UUID?)
                ForEach(allowedParents) { row in
                    Text(verbatim: tree.path(row.id)).tag(Optional(row.id))
                }
            }
            TagColorPicker(selected: $color)
        }
    }
}

/// New tags are created in the form's draft; cancellation leaves the stored tree untouched.
struct TagSelectionEditor: View {
    @Binding var tree: TagTree
    @Binding var chosen: Set<UUID>
    var partial: Set<UUID> = []
    @State private var creating = false
    @State private var name = ""
    @State private var color: TagColor = .blue
    @State private var parent: UUID?
    @State private var error: String?
    @State private var query = ""

    private var rows: [CollectionRow] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return tree.rows().filter { q.isEmpty || tree.path($0.id).localizedCaseInsensitiveContains(q) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Теги").font(.subheadline.weight(.semibold))
                if !chosen.isEmpty {
                    Text("\(chosen.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    creating.toggle()
                    error = nil
                } label: {
                    Label(creating ? "Закрыть" : "Новый тег", systemImage: creating ? "minus" : "plus")
                }.controlSize(.small)
            }
            if tree.ids.isEmpty {
                Text("Можно создать первый тег или продолжить без тегов.").font(.caption).foregroundStyle(.secondary)
            } else {
                if tree.ids.count > 6 {
                    TextField("Найти тег", text: $query).controlSize(.small)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(rows) { row in
                            if let tag = tree.node(row.id) {
                                Toggle(isOn: Binding(get: { chosen.contains(row.id) }, set: { on in
                                    if on { chosen.insert(row.id) } else { chosen.remove(row.id) }
                                })) {
                                    HStack(spacing: 5) {
                                        TagChip(tag: tag)
                                        if partial.contains(row.id), !chosen.contains(row.id) {
                                            Text("Частично").font(.caption2).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                }.toggleStyle(.checkbox)
                                    .padding(.leading, CGFloat(min(row.depth, 8)) * 12)
                                    .help(tree.path(row.id))
                            }
                        }
                    }.padding(7)
                }.frame(height: min(126, CGFloat(max(1, rows.count)) * 26 + 10))
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            }
            if creating {
                VStack(alignment: .leading, spacing: 8) {
                    TagDefinitionFields(tree: tree, name: $name, color: $color, parent: $parent)
                    if let error { Text(error).font(.caption).foregroundStyle(AppPalette.warning) }
                    HStack {
                        Spacer()
                        Button("Создать и выбрать") { create() }
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.padding(9).background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
            }
            if !partial.isEmpty {
                Text("Частично назначенные теги сохранятся. Выберите такой тег, чтобы назначить его всем файлам.")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func create() {
        do {
            let id = try tree.create(name: name, color: color, parentID: parent)
            chosen.insert(id)
            name = ""; error = nil; query = ""; creating = false
        } catch { self.error = error.localizedDescription }
    }
}

@MainActor
struct CollectionDestinationPicker: View {
    @ObservedObject var workspace: Workspace
    @Binding var selected: UUID?
    @Binding var draft: CollectionImportDraft
    @State private var creating = false
    @State private var name = ""
    @State private var parent: UUID?
    @State private var error: String?
    @FocusState private var nameFocused: Bool

    private var tree: CollectionTree {
        (try? draft.resolved(in: workspace.collections)) ?? workspace.collections
    }

    var body: some View {
        let visibleTree = tree
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Picker("Коллекция", selection: $selected) {
                    Text("Без коллекции").tag(nil as UUID?)
                    ForEach(visibleTree.rows()) { row in
                        Text(verbatim: visibleTree.path(row.id)).tag(Optional(row.id))
                    }
                }
                Button {
                    if creating { creating = false; error = nil }
                    else { name = ""; parent = nil; error = nil; creating = true }
                } label: {
                    Image(systemName: creating ? "xmark.circle" : "folder.badge.plus")
                }
                .help(creating ? "Отменить создание коллекции" : "Создать новую коллекцию")
                .accessibilityLabel(creating ? "Отменить создание коллекции" : "Новая коллекция")
            }
            if creating {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Новая коллекция").font(.subheadline.weight(.medium))
                    TextField("Название", text: $name)
                        .focused($nameFocused)
                        .onAppear { nameFocused = true }
                        .onSubmit { create() }
                    Picker("Вложить в", selection: $parent) {
                        Text("На верхнем уровне").tag(nil as UUID?)
                        ForEach(visibleTree.rows()) { row in
                            Text(verbatim: visibleTree.path(row.id)).tag(Optional(row.id))
                        }
                    }
                    if let error { Text(error).font(.caption).foregroundStyle(AppPalette.warning).fixedSize(horizontal: false, vertical: true) }
                    HStack {
                        Spacer()
                        Button("Создать и выбрать") { create() }
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Text("Коллекция сохранится при подтверждении добавления SVG.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(9).background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
            }
        }
    }

    private func create() {
        do {
            selected = try draft.create(name: name, parentID: parent, in: workspace.collections)
            creating = false; name = ""; parent = nil; error = nil
        } catch { self.error = error.localizedDescription }
    }
}

@MainActor
struct TagWorkflowSheet: View {
    @ObservedObject var workspace: Workspace
    let request: TagWorkRequest
    var body: some View {
        switch request.kind {
        case .definition(let id, let parent):
            TagDefinitionSheet(workspace: workspace, existing: id, parent: parent)
        default:
            TagAssignmentSheet(workspace: workspace, request: request)
        }
    }
}

@MainActor
private struct TagDefinitionSheet: View {
    @ObservedObject var workspace: Workspace
    let existing: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var color: TagColor
    @State private var parent: UUID?
    @State private var error: String?

    init(workspace: Workspace, existing: UUID?, parent: UUID?) {
        self.workspace = workspace; self.existing = existing
        let tag = existing.flatMap { workspace.tags.node($0) }
        _name = State(initialValue: tag?.name ?? "")
        _color = State(initialValue: tag?.color ?? .blue)
        _parent = State(initialValue: tag?.parentID ?? parent)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? "Новый тег" : "Редактировать тег").font(.title2.weight(.semibold))
            TagDefinitionFields(tree: workspace.tags, editingID: existing, name: $name, color: $color, parent: $parent)
            if let error { Text(error).font(.caption).foregroundStyle(AppPalette.warning) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Сохранить") {
                    do {
                        try workspace.saveTagDefinition(existing: existing, name: name, color: color, parent: parent)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(22).frame(width: 420)
    }
}

@MainActor
private struct TagAssignmentSheet: View {
    @ObservedObject var workspace: Workspace
    let request: TagWorkRequest
    let original: Set<UUID>
    let partial: Set<UUID>
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TagTree
    @State private var chosen: Set<UUID>
    @State private var destination: UUID?
    @State private var collectionDraft = CollectionImportDraft()
    @State private var error: String?

    init(workspace: Workspace, request: TagWorkRequest) {
        self.workspace = workspace; self.request = request
        _draft = State(initialValue: workspace.tags)
        let ids: Set<UUID>
        let target: UUID?
        switch request.kind {
        case .assign(let values, _): ids = values; target = nil
        case .move(let values, let collection): ids = values; target = collection
        case .files(_, let collection, _): ids = []; target = collection
        case .definition: ids = []; target = nil
        }
        let common = workspace.commonTags(for: ids)
        original = common
        let union = workspace.items.filter { ids.contains($0.id) }.reduce(into: Set<UUID>()) { result, item in
            result.formUnion(item.tagIDs)
        }
        partial = union.subtracting(common)
        _destination = State(initialValue: target)
        var initial = ids.isEmpty ? workspace.activeTagIDs : common
        if case .assign(_, let preselect) = request.kind, let preselect { initial.insert(preselect) }
        _chosen = State(initialValue: initial)
    }
    private var title: String {
        switch request.kind {
        case .assign: return "Теги SVG"
        case .move: return "Переместить SVG"
        case .files: return "Добавить SVG"
        case .definition: return "Теги"
        }
    }
    private var action: String {
        switch request.kind {
        case .move: return "Переместить"
        case .files: return "Добавить"
        default: return "Сохранить"
        }
    }
    private var chooseCollection: Bool {
        switch request.kind { case .move, .files: return true; default: return false }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title2.weight(.semibold))
            switch request.kind {
            case .assign(let ids, _), .move(let ids, _):
                Text("Выбрано SVG: \(ids.count)").font(.caption).foregroundStyle(.secondary)
            case .files(let urls, _, _):
                Text(urls.count == 1 ? urls[0].lastPathComponent : "Выбрано файлов и папок: \(urls.count)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            case .definition: EmptyView()
            }
            if chooseCollection { CollectionDestinationPicker(workspace: workspace, selected: $destination, draft: $collectionDraft) }
            TagSelectionEditor(tree: $draft, chosen: $chosen, partial: partial)
            if let error { Text(error).font(.caption).foregroundStyle(AppPalette.warning).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action) { apply() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 460)
    }
    private func apply() {
        do {
            switch request.kind {
            case .files(let urls, let initial, let reassign):
                try workspace.performImport(urls, into: destination, reassignExisting: reassign || initial != destination,
                                            tagIDs: chosen, draft: draft, collectionDraft: collectionDraft)
            case .assign(let ids, _):
                try workspace.applyTagAssignment(ids: ids, original: original, chosen: chosen, draft: draft)
            case .move(let ids, _):
                try workspace.applyTagAssignment(ids: ids, original: original, chosen: chosen, draft: draft,
                                                 move: true, collectionID: destination, collectionDraft: collectionDraft)
            case .definition: return
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct SidebarTagSymbol: View {
    let tag: SVGTag
    let selected: Bool
    var body: some View {
        Image(systemName: selected ? "tag.fill" : "tag")
            .foregroundStyle(tag.color.ink)
            .accessibilityHidden(true)
    }
}
