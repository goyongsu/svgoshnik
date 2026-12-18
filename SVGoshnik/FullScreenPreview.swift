import SwiftUI
import AppKit

/// No global keyboard monitor: only this preview window consumes Space/Escape.
private final class PreviewWindow: NSWindow {
    var closeRequest: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, (event.keyCode == 49 || event.keyCode == 53),
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            if !event.isARepeat { closeRequest?() }
            return
        }
        super.sendEvent(event)
    }
}

/// A dedicated normal macOS fullscreen window, so the main library's layout,
/// scroll position and selection are preserved on return.
@MainActor
final class FullPreviewController: NSObject, ObservableObject, NSWindowDelegate {
    private var window: PreviewWindow?
    private weak var sourceWindow: NSWindow?
    private var entering = false
    private var exiting = false
    private var closeAfterEnter = false

    func show(workspace: Workspace, id: UUID, original: Bool, background: PreviewBackground) {
        guard window == nil, workspace.selected.contains(id),
              let item = workspace.items.first(where: { $0.id == id }),
              let screen = NSApp.keyWindow?.screen ?? NSScreen.main else { return }
        sourceWindow = NSApp.keyWindow
        let preview = PreviewWindow(contentRect: screen.visibleFrame,
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false, screen: screen)
        preview.isReleasedWhenClosed = false
        preview.title = item.name
        preview.titleVisibility = .hidden
        preview.titlebarAppearsTransparent = false
        preview.collectionBehavior = [.fullScreenPrimary]
        preview.backgroundColor = .windowBackgroundColor
        preview.delegate = self
        preview.closeRequest = { [weak self] in self?.requestClose() }
        preview.contentViewController = NSHostingController(rootView:
            FullScreenArtworkView(workspace: workspace, itemID: id, original: original, background: background,
                close: { [weak self] clear in
                    if clear { workspace.clearSelection() }
                    self?.requestClose()
                })
        )
        self.window = preview
        preview.setFrame(screen.visibleFrame, display: false)
        preview.makeKeyAndOrderFront(nil)
        entering = true
        // Let AppKit order the window before requesting its fullscreen Space.
        DispatchQueue.main.async { [weak self, weak preview] in
            guard let self, let preview, self.window === preview else { return }
            preview.toggleFullScreen(nil)
        }
    }

    private func requestClose() {
        guard let window else { return }
        if entering { closeAfterEnter = true; return }
        if exiting { return }
        if window.styleMask.contains(.fullScreen) {
            exiting = true
            window.toggleFullScreen(nil)
        } else {
            window.close()
        }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        entering = false
        if closeAfterEnter { requestClose() }
    }
    func windowDidExitFullScreen(_ notification: Notification) {
        entering = false; exiting = false
        window?.close()
    }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        entering = false
        // Keep the screen-filling regular window if macOS refuses the Space.
        if closeAfterEnter { requestClose() }
    }
    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        exiting = false
        // The user can retry Escape or use the system window controls.
    }
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        window?.delegate = nil
        window?.closeRequest = nil
        window = nil
        entering = false; exiting = false; closeAfterEnter = false
        let previous = sourceWindow
        sourceWindow = nil
        DispatchQueue.main.async { [weak previous] in
            previous?.makeKeyAndOrderFront(nil)
        }
    }
}

@MainActor
private struct FullScreenArtworkView: View {
    @ObservedObject var workspace: Workspace
    let itemID: UUID
    @State var original: Bool
    @State var background: PreviewBackground
    let close: (Bool) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let item = workspace.items.first(where: { $0.id == itemID }) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: item.name).font(.headline).lineLimit(1)
                        if let id = item.collectionID { CollectionLabel(path: workspace.collections.path(id)) }
                    }
                    OriginTag(origin: item.origin)
                    Spacer(minLength: 8)
                    Picker("Изображение", selection: $original) {
                        Text("Оригинал").tag(true)
                        Text("Результат").tag(false).disabled(!item.isReady)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
                    Picker("Фон", selection: $background) {
                        ForEach(PreviewBackground.allCases, id: \.self) { value in Text(value.title).tag(value) }
                    }.frame(width: 152)
                    Button { close(false) } label: {
                        Label("Закрыть", systemImage: "xmark.circle")
                    }.keyboardShortcut(.cancelAction)
                }.padding(.horizontal, 22).padding(.vertical, 16)
                Divider()
                GeometryReader { geometry in
                    ZStack {
                        // Only the margin closes/deselects; clicking the artwork does not.
                        Rectangle().fill(Color(nsColor: .windowBackgroundColor))
                            .contentShape(Rectangle()).onTapGesture { close(true) }
                        SVGArtwork(item: item, original: original, background: background, inset: 36)
                            .frame(width: max(1, geometry.size.width - 96),
                                   height: max(1, geometry.size.height - 96))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                            .onTapGesture {}
                    }
                }
                Divider()
                HStack {
                    if !item.isReady { Text("Показан оригинал").foregroundStyle(.secondary) }
                    Spacer()
                    Text("Пробел или Esc — закрыть").foregroundStyle(.secondary)
                }.padding(.horizontal, 22).frame(height: PanelLayout.footerHeight).font(.caption)
            } else {
                ContentUnavailableView("Файл не найден", systemImage: "doc")
                Button("Закрыть") { close(true) }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
