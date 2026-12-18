import SwiftUI
import WebKit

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
        // Namespace is necessary in image mode. Standalone export remains unmodified.
        var preview = source
        if let root = preview.range(of: #"<svg(?=[\s>])[^>]*>"#, options: .regularExpression),
           preview[root].range(of: #"\bxmlns\s*="#, options: .regularExpression) == nil {
            let insertion = preview.index(root.lowerBound, offsetBy: 4)
            preview.insert(contentsOf: " xmlns=\"http://www.w3.org/2000/svg\"", at: insertion)
        }
        let base64 = Data(preview.utf8).base64EncodedString()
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

struct SVGArtwork: View {
    @State private var visible = false
    @Environment(\.colorScheme) private var colorScheme
    let item: SVGItem
    let original: Bool
    let background: PreviewBackground
    var inset = 18
    var body: some View {
        Group {
            if visible {
                SVGPreview(source: original || !item.isReady ? item.source : (item.output?.data ?? item.source),
                           background: background, darkCanvas: colorScheme == .dark, padding: inset)
                    .allowsHitTesting(false)
            } else {
                Rectangle().fill(Color(nsColor: .controlBackgroundColor))
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .accessibilityLabel("Предпросмотр \(item.name)")
    }
}
