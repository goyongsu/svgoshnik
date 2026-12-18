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
    let prefersDarkCanvas: Bool
    init(image: NSImage, prefersDarkCanvas: Bool) {
        self.image = image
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

    func result(for key: SVGThumbnailKey) async -> SVGThumbnailResult? {
        if Task.isCancelled { return nil }
        if let result = cachedResult(key) { return result }
        guard (1...640).contains(key.pixels), key.source.utf8.count <= 12 * 1024 * 1024 else { return nil }
        let id = UUID()
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: nil); return }
                if let result = cachedResult(key) { continuation.resume(returning: result); return }
                if waiters[key] == nil && active != key { queue.append(key) }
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
            let image = data.flatMap { NSImage(data: $0) }
            let dark = value?["prefersDarkCanvas"] as? Bool ?? false
            self.finish(image.map { SVGThumbnailResult(image: $0, prefersDarkCanvas: dark) }, token: token)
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

/// A cheap SwiftUI canvas, not a native web view embedded in every scrolling row.
@MainActor
struct SVGThumbnail: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var displayedKey: SVGThumbnailKey?
    @State private var rendered: SVGThumbnailResult?
    @State private var failed = false
    let source: String
    let name: String
    let background: PreviewBackground
    var inset: CGFloat = 18
    var pixels = 640

    private var key: SVGThumbnailKey { SVGThumbnailKey(source: source, pixels: pixels) }

    var body: some View {
        let request = key
        let result = displayedKey == request ? rendered : SVGThumbnailRenderer.shared.cachedResult(request)
        ZStack {
            canvas(dark: colorScheme == .dark || result?.prefersDarkCanvas == true)
            if let result {
                Image(nsImage: result.image).resizable().interpolation(.high).scaledToFit().padding(inset)
            } else if failed && displayedKey == request {
                Image(systemName: "photo").foregroundStyle(.secondary)
                    .help("Не удалось создать миниатюру. Откройте подробный просмотр.")
            } else {
                Image(systemName: "photo").foregroundStyle(Color.secondary.opacity(0.35))
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityLabel("Предпросмотр \(name)")
        .task(id: request) {
            let result = await SVGThumbnailRenderer.shared.result(for: request)
            guard !Task.isCancelled else { return }
            displayedKey = request
            rendered = result
            failed = result == nil
        }
        .onDisappear { rendered = nil; displayedKey = nil; failed = false }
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
