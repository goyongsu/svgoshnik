import SwiftUI
import WebKit
import AppKit

/// WebKit renders SVG in image mode, never as an active document.
/// CSP and the navigation delegate exclude remote resources and links.
struct SVGPreview: NSViewRepresentable {
    let source: String
    let background: PreviewBackground
    let darkCanvas: Bool
    var padding: Int = 18
    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastSource: String?
        var lastCanvasCSS: String?
        var lastPadding: Int?
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = navigationAction.request.url
            decisionHandler(url?.scheme == "about" || url?.scheme == "data" ? .allow : .cancel)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.allowsMagnification = false
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        let canvasCSS = background.css(dark: darkCanvas)
        // The CSS is part of the cache key so existing WebKit tiles update
        // immediately when appearance changes, without reoptimizing the SVG.
        guard coordinator.lastSource != source || coordinator.lastCanvasCSS != canvasCSS || coordinator.lastPadding != padding else { return }
        coordinator.lastSource = source; coordinator.lastCanvasCSS = canvasCSS; coordinator.lastPadding = padding
        let base64 = SVGPreviewSource.dataURL(source).dropFirst("data:image/svg+xml;base64,".count)
        let html = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <style>*{box-sizing:border-box}html,body{margin:0;width:100%;height:100%;overflow:hidden}body{display:grid;place-items:center;\(canvasCSS)}img{display:block;width:100%;height:100%;padding:\(padding)px;object-fit:contain;min-width:0;min-height:0}</style></head>
        <body><img alt="" draggable="false" src="data:image/svg+xml;base64,\(base64)"></body></html>
        """
        view.loadHTMLString(html, baseURL: nil)
    }
    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.stopLoading()
        nsView.navigationDelegate = nil
    }
}

@MainActor
struct SVGArtwork: View {
    @State private var visible = false
    @State private var analyzedSource: String?
    @State private var analyzedLight = false
    @Environment(\.colorScheme) private var colorScheme
    let item: SVGItem
    let original: Bool
    let background: PreviewBackground
    var inset = 18
    private var source: String { original || !item.isReady ? item.source : (item.output?.data ?? item.source) }
    private var needsAnalysis: Bool { background == .checker && colorScheme == .light }
    private var isLight: Bool {
        guard needsAnalysis else { return false }
        if analyzedSource == source { return analyzedLight }
        return SVGThumbnailRenderer.shared.cachedResult(.init(source: source, pixels: 640))?.prefersDarkCanvas
            ?? SVGThumbnailRenderer.shared.cachedResult(.init(source: source, pixels: 128))?.prefersDarkCanvas
            ?? false
    }
    var body: some View {
        let request = SVGThumbnailKey(source: source, pixels: 128)
        Group {
            if visible {
                SVGPreview(source: source, background: background,
                           darkCanvas: colorScheme == .dark || isLight, padding: inset)
                    .allowsHitTesting(false)
            } else {
                Rectangle().fill(Color(nsColor: .controlBackgroundColor))
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: needsAnalysis ? Optional(request) : nil) {
            guard needsAnalysis else { return }
            let result = SVGThumbnailRenderer.shared.cachedResult(.init(source: request.source, pixels: 640))
            let resolved: SVGThumbnailResult?
            if let result { resolved = result }
            else { resolved = await SVGThumbnailRenderer.shared.result(for: request) }
            guard !Task.isCancelled else { return }
            analyzedSource = request.source
            analyzedLight = resolved?.prefersDarkCanvas ?? false
        }
        .accessibilityLabel("Предпросмотр \(item.name)")
    }
}

// Both display modes use SVG in image mode. Source/export bytes are never changed.
private enum SVGPreviewSource {
    static func dataURL(_ source: String) -> String {
        var preview = source
        if let root = preview.range(of: #"<svg(?=[\s>])[^>]*>"#, options: .regularExpression),
           preview[root].range(of: #"\bxmlns\s*="#, options: .regularExpression) == nil {
            preview.insert(contentsOf: " xmlns=\"http://www.w3.org/2000/svg\"",
                           at: preview.index(root.lowerBound, offsetBy: 4))
        }
        return "data:image/svg+xml;base64," + Data(preview.utf8).base64EncodedString()
    }
}

struct SVGThumbnailKey: Hashable {
    let source: String
    let pixels: Int
}

private final class ThumbnailCacheKey: NSObject {
    let value: SVGThumbnailKey
    init(_ value: SVGThumbnailKey) { self.value = value }
    override var hash: Int { value.hashValue }
    override func isEqual(_ object: Any?) -> Bool {
        (object as? ThumbnailCacheKey)?.value == value
    }
}

/// The bitmap and its contrast classification share a single cache entry.
final class SVGThumbnailResult: NSObject {
    let image: NSImage
    let png: Data
    let prefersDarkCanvas: Bool
    init(image: NSImage, png: Data, prefersDarkCanvas: Bool) {
        self.image = image
        self.png = png
        self.prefersDarkCanvas = prefersDarkCanvas
    }
}

/// One isolated WebKit renderer shared by the entire gallery. The only JavaScript
/// is injected by the app into its own empty page. SVGs are decoded as images,
/// never loaded as documents; content JS and external resources remain blocked.
@MainActor
final class SVGThumbnailRenderer: NSObject, WKNavigationDelegate {
    static let shared = SVGThumbnailRenderer()
    private let cache = NSCache<ThumbnailCacheKey, SVGThumbnailResult>()
    private var waiters: [SVGThumbnailKey: [UUID: CheckedContinuation<SVGThumbnailResult?, Never>]] = [:]
    private var queue: [SVGThumbnailKey] = []
    private var webView: WKWebView?
    private var ready = false
    private var active: SVGThumbnailKey?
    private var generation = UUID()
    private var watchdog: Task<Void, Never>?
    private(set) var renders = 0

    override init() {
        super.init()
        cache.countLimit = 256
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    func cachedResult(_ key: SVGThumbnailKey) -> SVGThumbnailResult? {
        cache.object(forKey: ThumbnailCacheKey(key))
    }

    func cached(_ key: SVGThumbnailKey) -> NSImage? { cachedResult(key)?.image }

    func image(for key: SVGThumbnailKey) async -> NSImage? { (await result(for: key))?.image }

    func result(for key: SVGThumbnailKey, priority: Bool = false, force: Bool = false) async -> SVGThumbnailResult? {
        if Task.isCancelled { return nil }
        if !force, let result = cachedResult(key) { return result }
        guard (1...640).contains(key.pixels), key.source.utf8.count <= 12 * 1024 * 1024 else { return nil }
        let id = UUID()
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: nil); return }
                if !force, let result = cachedResult(key) { continuation.resume(returning: result); return }
                if active != key {
                    if waiters[key] == nil {
                        if priority { queue.insert(key, at: 0) } else { queue.append(key) }
                    } else if priority, let index = queue.firstIndex(of: key) {
                        queue.remove(at: index)
                        queue.insert(key, at: 0)
                    }
                }
                waiters[key, default: [:]][id] = continuation
                pump()
            }
        }, onCancel: {
            Task { @MainActor in
                if let continuation = self.waiters[key]?.removeValue(forKey: id) {
                    continuation.resume(returning: nil)
                    if self.waiters[key]?.isEmpty == true {
                        self.waiters.removeValue(forKey: key)
                        self.queue.removeAll { $0 == key }
                    }
                }
            }
        })
    }

    private func pump() {
        guard active == nil, !queue.isEmpty else { return }
        let key = queue.removeFirst()
        if waiters[key] == nil { pump(); return }
        active = key
        let token = UUID()
        generation = token
        // Also bounds a broken web content process; each continuation is resumed once.
        watchdog = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 12_000_000_000) } catch { return }
            guard self.generation == token, self.active != nil else { return }
            self.resetWebView()
            self.finish(nil, token: token)
        }
        if webView == nil {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.defaultWebpagePreferences.allowsContentJavaScript = false
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 640, height: 640), configuration: config)
            view.navigationDelegate = self
            webView = view
            view.loadHTMLString("""
                <!doctype html><meta charset="utf-8">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; base-uri 'none'; form-action 'none'">
                """, baseURL: nil)
        } else if ready { render(key, token: token) }
    }

    private func render(_ key: SVGThumbnailKey, token: UUID) {
        guard let view = webView else { finish(nil, token: token); return }
        renders += 1
        let script = """
        const image = new Image();
        const loaded = new Promise((resolve, reject) => {
            image.onload = resolve;
            image.onerror = () => reject(new Error("Invalid SVG"));
        });
        image.src = dataURL;
        await loaded;
        const w = image.naturalWidth || 300, h = image.naturalHeight || 150;
        const scale = pixels / Math.max(w, h);
        const canvas = document.createElement('canvas');
        canvas.width = Math.max(1, Math.round(w * scale));
        canvas.height = Math.max(1, Math.round(h * scale));
        const context = canvas.getContext('2d');
        context.drawImage(image, 0, 0, canvas.width, canvas.height);
        const sample = document.createElement('canvas');
        const factor = Math.min(1, 64 / Math.max(canvas.width, canvas.height));
        sample.width = Math.max(1, Math.round(canvas.width * factor));
        sample.height = Math.max(1, Math.round(canvas.height * factor));
        const sampled = sample.getContext('2d', { willReadFrequently: true });
        sampled.drawImage(canvas, 0, 0, sample.width, sample.height);
        const rgba = sampled.getImageData(0, 0, sample.width, sample.height).data;
        function isLightArtwork(rgba) {
            let visible = 0, light = 0;
            for (let i = 0; i < rgba.length; i += 4) {
                const alpha = rgba[i + 3] / 255;
                if (alpha < 0.06) continue;
                const luma = (0.2126 * rgba[i] + 0.7152 * rgba[i+1] + 0.0722 * rgba[i+2]) / 255;
                visible += alpha;
                if (luma >= 0.72) light += alpha;
            }
            return visible > 0 && light / visible >= 0.65;
        }
        return { png: canvas.toDataURL('image/png').split(',')[1],
                 prefersDarkCanvas: isLightArtwork(rgba) };
        """
        view.callAsyncJavaScript(script,
            arguments: ["dataURL": SVGPreviewSource.dataURL(key.source), "pixels": key.pixels],
            in: nil, in: .defaultClient) { result in
            // The PNG was generated by our own canvas and has bounded dimensions.
            let value = (try? result.get()) as? [String: Any]
            let data = (value?["png"] as? String).flatMap { Data(base64Encoded: $0) }
            let dark = value?["prefersDarkCanvas"] as? Bool ?? false
            if let data, let image = NSImage(data: data) {
                self.finish(SVGThumbnailResult(image: image, png: data, prefersDarkCanvas: dark), token: token)
            } else {
                self.finish(nil, token: token)
            }
        }
    }

    private func finish(_ image: SVGThumbnailResult?, token: UUID) {
        guard token == generation, let key = active else { return }
        active = nil
        watchdog?.cancel(); watchdog = nil
        if let image {
            let cost = key.pixels * key.pixels * 4 + key.source.utf8.count
            cache.setObject(image, forKey: ThumbnailCacheKey(key), cost: cost)
        }
        let current = waiters.removeValue(forKey: key) ?? [:]
        for continuation in current.values { continuation.resume(returning: image) }
        pump()
    }

    private func resetWebView() {
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
        ready = false
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        guard view === webView, !ready, let key = active else { return }
        ready = true
        render(key, token: generation)
    }
    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(view)
    }
    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(view)
    }
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) { failed(view) }
    private func failed(_ view: WKWebView) {
        guard view === webView else { return }
        resetWebView()
        finish(nil, token: generation)
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.request.url?.scheme == "about" ? .allow : .cancel)
    }
}

// Two independent slots per library item. The optimized slot may initially
// contain the original (during import), and holds its last image until focus.
struct GalleryThumbnailSlot: Hashable {
    let itemID: UUID
    let original: Bool
    var fileName: String { itemID.uuidString + (original ? "-original.plist" : "-optimized.plist") }
    static let pixels = 640
}

struct GalleryThumbnailRecord: Codable, Equatable {
    let sourceDigest: String
    let png: Data? // nil is a failed first preview; retry only when requested/focused
    let prefersDarkCanvas: Bool
    var isValid: Bool {
        sourceDigest.count == 64 && (png.map { !$0.isEmpty && $0.count <= 4 * 1024 * 1024 } ?? true)
    }
}

/// All disk I/O, hashing and encoding are outside the UI actor. Each record is
/// written atomically, is independent of collection metadata, and is versioned.
actor GalleryThumbnailDiskStore {
    let directory: URL
    private var removed = Set<UUID>()
    init(libraryURL: URL) {
        directory = libraryURL.deletingLastPathComponent()
            .appendingPathComponent("preview-cache-v1", isDirectory: true)
    }
    func digest(_ source: String) -> String { CachedOptimization.digest(Data(source.utf8)) }
    func load(_ slot: GalleryThumbnailSlot) -> GalleryThumbnailRecord? {
        guard !removed.contains(slot.itemID) else { return nil }
        let url = directory.appendingPathComponent(slot.fileName)
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 5 * 1024 * 1024,
              let data = try? Data(contentsOf: url),
              let record = try? PropertyListDecoder().decode(GalleryThumbnailRecord.self, from: data),
              record.isValid else { return nil }
        return record
    }
    func save(_ record: GalleryThumbnailRecord, slot: GalleryThumbnailSlot) throws {
        guard !removed.contains(slot.itemID) else { return }
        guard record.isValid else { throw SVGError.message("Некорректная миниатюра.") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(record).write(to: directory.appendingPathComponent(slot.fileName), options: .atomic)
    }
    func remove(_ ids: Set<UUID>) {
        removed.formUnion(ids)
        for id in ids {
            for original in [true, false] {
                let slot = GalleryThumbnailSlot(itemID: id, original: original)
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(slot.fileName))
            }
        }
    }
}

final class GalleryThumbnailEntry: NSObject {
    let digest: String
    let result: SVGThumbnailResult?
    init(digest: String, result: SVGThumbnailResult?) {
        self.digest = digest
        self.result = result
    }
}

/// The renderer is called only for a first preview or a focused/explicit
/// refresh of a stale/failed preview. A cache hit at startup is disk I/O only.
@MainActor
final class GalleryPreviewCache {
    static let shared = GalleryPreviewCache(
        store: GalleryThumbnailDiskStore(libraryURL: LocalLibraryStore.defaultURL),
        renderer: SVGThumbnailRenderer.shared)
    private let store: GalleryThumbnailDiskStore
    private let renderer: SVGThumbnailRenderer
    private let memory = NSCache<NSString, GalleryThumbnailEntry>()
    private var generations: [GalleryThumbnailSlot: UUID] = [:]
    private var removed = Set<UUID>()

    init(store: GalleryThumbnailDiskStore, renderer: SVGThumbnailRenderer) {
        self.store = store
        self.renderer = renderer
        memory.countLimit = 256
        memory.totalCostLimit = 64 * 1024 * 1024
    }
    func cached(_ slot: GalleryThumbnailSlot) -> GalleryThumbnailEntry? {
        memory.object(forKey: slot.fileName as NSString)
    }
    private func remember(_ entry: GalleryThumbnailEntry, slot: GalleryThumbnailSlot) {
        let cost = entry.result == nil ? 256 : GalleryThumbnailSlot.pixels * GalleryThumbnailSlot.pixels * 4 + (entry.result?.png.count ?? 0)
        memory.setObject(entry, forKey: slot.fileName as NSString, cost: cost)
    }
    private func load(_ slot: GalleryThumbnailSlot) async -> GalleryThumbnailEntry? {
        if let entry = cached(slot) { return entry }
        let record = await store.load(slot)
        guard !removed.contains(slot.itemID) else { return nil }
        // A refresh may have finished while the disk read was outstanding.
        if let entry = cached(slot) { return entry }
        guard let record else { return nil }
        let result: SVGThumbnailResult?
        if let png = record.png {
            guard let image = NSImage(data: png), image.isValid else { return nil }
            result = SVGThumbnailResult(image: image, png: png, prefersDarkCanvas: record.prefersDarkCanvas)
        } else { result = nil }
        let entry = GalleryThumbnailEntry(digest: record.sourceDigest, result: result)
        remember(entry, slot: slot)
        return entry
    }
    func preview(slot: GalleryThumbnailSlot, source: String, refreshIfChanged: Bool, force: Bool = false) async -> GalleryThumbnailEntry? {
        guard !Task.isCancelled, !removed.contains(slot.itemID) else { return nil }
        let previous = await load(slot)
        guard !Task.isCancelled, !removed.contains(slot.itemID) else { return previous }
        // Never render an existing cached slot on scrolling, reopening or an
        // unrelated source change. Only first-time misses and explicit focus.
        if let previous, !refreshIfChanged && !force { return previous }
        let digest = await store.digest(source)
        guard !Task.isCancelled, !removed.contains(slot.itemID) else { return previous }
        if !force, let current = cached(slot), current.digest == digest, current.result != nil { return current }
        if !force, let previous, previous.digest == digest, previous.result != nil { return previous }
        let token = UUID()
        generations[slot] = token
        let rendered = await renderer.result(for: .init(source: source, pixels: GalleryThumbnailSlot.pixels),
                                             priority: refreshIfChanged, force: force)
        guard generations[slot] == token else { return cached(slot) ?? previous }
        generations.removeValue(forKey: slot)
        guard !Task.isCancelled, !removed.contains(slot.itemID) else { return cached(slot) ?? previous }
        // A decode failure must not discard an existing good image.
        if rendered == nil, let old = cached(slot) ?? previous, old.result != nil { return old }
        let entry = GalleryThumbnailEntry(digest: digest, result: rendered)
        remember(entry, slot: slot)
        let record = GalleryThumbnailRecord(sourceDigest: digest, png: rendered?.png,
                                            prefersDarkCanvas: rendered?.prefersDarkCanvas ?? false)
        // If writing fails the image is still usable in the current session.
        do { try await store.save(record, slot: slot) }
        catch { NSLog("svgoshnik preview cache write failed: %@", error.localizedDescription) }
        return cached(slot) ?? entry
    }
    func remove(_ ids: Set<UUID>) {
        removed.formUnion(ids)
        for id in ids {
            for original in [true, false] {
                let slot = GalleryThumbnailSlot(itemID: id, original: original)
                memory.removeObject(forKey: slot.fileName as NSString)
                generations.removeValue(forKey: slot)
            }
        }
        Task { await store.remove(ids) }
    }
}

private struct GalleryThumbnailRequest: Hashable {
    let slot: GalleryThumbnailSlot
    let source: String
    let focused: Bool
    let revision: Int
}

/// A cheap SwiftUI canvas, not a native web view embedded in every scrolling row.
@MainActor
struct SVGThumbnail: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var displayedSlot: GalleryThumbnailSlot?
    @State private var rendered: GalleryThumbnailEntry?
    let itemID: UUID
    let source: String
    let name: String
    let background: PreviewBackground
    let original: Bool
    let focused: Bool
    let revision: Int
    var inset: CGFloat = 18

    var body: some View {
        let slot = GalleryThumbnailSlot(itemID: itemID, original: original)
        let request = GalleryThumbnailRequest(slot: slot, source: source, focused: focused, revision: revision)
        // Recreated cells can display the memory hit immediately. Disk hits do
        // not create a WebKit renderer and preserve the prior preview.
        let entry = GalleryPreviewCache.shared.cached(slot) ?? (displayedSlot == slot ? rendered : nil)
        let result = entry?.result
        ZStack {
            canvas(dark: colorScheme == .dark || result?.prefersDarkCanvas == true)
            if let result {
                Image(nsImage: result.image).resizable().interpolation(.high).scaledToFit().padding(inset)
            } else if entry != nil {
                Image(systemName: "photo").foregroundStyle(.secondary)
                    .help("Не удалось создать миниатюру. Выберите SVG или обновите превью вручную.")
            } else {
                Image(systemName: "photo").foregroundStyle(Color.secondary.opacity(0.35))
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityLabel("Предпросмотр \(name)")
        .task(id: request) {
            let entry = await GalleryPreviewCache.shared.preview(slot: request.slot, source: request.source,
                                                                refreshIfChanged: request.focused)
            guard !Task.isCancelled else { return }
            displayedSlot = request.slot
            rendered = entry
        }
        .onDisappear { rendered = nil; displayedSlot = nil }
    }

    @ViewBuilder private func canvas(dark: Bool) -> some View {
        switch background {
        case .white: Color.white
        case .black: Color(white: 27 / 255.0)
        case .checker:
            Canvas { context, size in
                let base = dark ? Color(red: 102/255, green: 104/255, blue: 107/255) : Color(red: 233/255, green: 233/255, blue: 235/255)
                let other = dark ? Color(red: 128/255, green: 130/255, blue: 133/255) : Color.white
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(base))
                var squares = Path()
                let step: CGFloat = 8
                for row in 0..<Int(ceil(size.height / step)) {
                    for col in 0..<Int(ceil(size.width / step)) where (row + col) % 2 == 1 {
                        squares.addRect(CGRect(x: CGFloat(col) * step, y: CGFloat(row) * step, width: step, height: step))
                    }
                }
                context.fill(squares, with: .color(other))
            }
        }
    }
}
