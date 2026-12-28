import AppKit
import Foundation

@main
struct ThumbnailsSmoke {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            await run()
            exit(0)
        }
        app.run()
    }

    @MainActor static func run() async {
        let renderer = SVGThumbnailRenderer()
        // More than the reported 20 icons, all rendered via one shared queue.
        var keys: [SVGThumbnailKey] = []
        for i in 0..<25 {
            keys.append(.init(source: "<svg xmlns='http://www.w3.org/2000/svg' width='48' height='24'><rect width='24' height='24' fill='#ff0000'/><!--\(i)--></svg>", pixels: 128))
        }
        let started = Date()
        for key in keys {
            guard let image = await renderer.image(for: key),
                  let data = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: data),
                  bitmap.pixelsWide == 128, bitmap.pixelsHigh == 64,
                  let pixel = bitmap.colorAt(x: 20, y: 20)?.usingColorSpace(.deviceRGB),
                  pixel.redComponent > 0.8, pixel.alphaComponent > 0.9,
                  let blank = bitmap.colorAt(x: 110, y: 20), blank.alphaComponent < 0.1
            else { fatalError("Thumbnail did not render the correct dimensions, color and transparency") }
        }
        let count = renderer.renders
        for key in keys {
            let image = await renderer.image(for: key)
            precondition(image != nil)
        }
        precondition(renderer.renders == count && count == 25, "Scrolling back should reuse bitmaps")
        let fixtures: [(String, Bool)] = [
            ("<rect width='12' height='12' fill='white'/>", true),
            ("<rect width='12' height='12' fill='#171717'/>", false),
            ("<style>.light{fill:#fff}</style><circle class='light' cx='12' cy='12' r='8'/>", true),
            ("<defs><linearGradient id='g'><stop stop-color='#fff'/><stop offset='1' stop-color='#eee'/></linearGradient></defs><rect width='24' height='24' fill='url(#g)'/>", true),
            ("<rect width='24' height='24' fill='white' opacity='0'/>", false),
            ("<rect width='12' height='24' fill='white'/><rect x='12' width='12' height='24' fill='black'/>", false),
            ("<rect width='12' height='12' fill='white' opacity='.35'/>", true)
        ]
        for (markup, expected) in fixtures {
            let key = SVGThumbnailKey(source: "<svg xmlns='http://www.w3.org/2000/svg' width='24' height='24'>\(markup)</svg>", pixels: 128)
            guard let result = await renderer.result(for: key) else { fatalError("Adaptive preview missing") }
            precondition(result.prefersDarkCanvas == expected, "Wrong canvas classification: \(markup)")
            let cached = renderer.cachedResult(key)
            precondition(cached?.prefersDarkCanvas == expected && cached === result, "Classification must share bitmap cache")
        }
        // A brand new cache and renderer model a separate process (no memory shared).
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let libraryURL = directory.appendingPathComponent("library-v1.json")
        let store = GalleryThumbnailDiskStore(libraryURL: libraryURL)
        let first = GalleryPreviewCache(store: store, renderer: renderer)
        let id = UUID()
        let optimized = GalleryThumbnailSlot(itemID: id, original: false)
        let original = GalleryThumbnailSlot(itemID: id, original: true)
        let source = "<svg xmlns='http://www.w3.org/2000/svg' width='24' height='24'><rect width='24' height='24' fill='#fff'/></svg>"
        let changed = "<svg xmlns='http://www.w3.org/2000/svg' width='24' height='24'><rect width='24' height='24' fill='#171717'/></svg>"
        guard let initial = await first.preview(slot: optimized, source: source, refreshIfChanged: false),
              let initialResult = initial.result else { fatalError("First preview missing") }
        precondition(initialResult.prefersDarkCanvas)
        let reopenedStore = GalleryThumbnailDiskStore(libraryURL: libraryURL)
        let reopenedRenderer = SVGThumbnailRenderer()
        let reopened = GalleryPreviewCache(store: reopenedStore, renderer: reopenedRenderer)
        let restored = await reopened.preview(slot: optimized, source: source, refreshIfChanged: false)
        precondition(restored?.result?.png == initialResult.png && restored?.result?.prefersDarkCanvas == true)
        precondition(reopenedRenderer.renders == 0, "Opening must use the persisted image")
        let stale = await reopened.preview(slot: optimized, source: changed, refreshIfChanged: false)
        precondition(stale?.digest == initial.digest && reopenedRenderer.renders == 0,
                     "Unfocused changed source must retain cached preview")
        let refreshed = await reopened.preview(slot: optimized, source: changed, refreshIfChanged: true)
        precondition(refreshed?.digest != initial.digest && refreshed?.result?.prefersDarkCanvas == false)
        precondition(reopenedRenderer.renders == 1, "Focused stale preview must render exactly once")
        let unchanged = await reopened.preview(slot: optimized, source: changed, refreshIfChanged: true)
        precondition(unchanged?.digest == refreshed?.digest && reopenedRenderer.renders == 1)
        let forced = await reopened.preview(slot: optimized, source: changed, refreshIfChanged: true, force: true)
        precondition(forced?.digest == refreshed?.digest && reopenedRenderer.renders == 2,
                     "Explicit preview refresh redraws even unchanged content")
        let originalResult = await reopened.preview(slot: original, source: source, refreshIfChanged: false)
        precondition(originalResult?.result?.prefersDarkCanvas == true, "Original has its own cache slot")
        let persisted = await reopenedStore.load(optimized)
        precondition(persisted?.sourceDigest == refreshed?.digest && persisted?.prefersDarkCanvas == false)
        // Failed first renders do not create an endless loop on reopening.
        let failedSlot = GalleryThumbnailSlot(itemID: UUID(), original: false)
        let failedDigest = await reopenedStore.digest(source)
        do {
            try await reopenedStore.save(.init(sourceDigest: failedDigest, png: nil, prefersDarkCanvas: false), slot: failedSlot)
        } catch { fatalError("Unable to seed failed preview: \(error)") }
        let beforeFailure = reopenedRenderer.renders
        let failure = await reopened.preview(slot: failedSlot, source: source, refreshIfChanged: false)
        precondition(failure != nil && failure?.result == nil && reopenedRenderer.renders == beforeFailure)
        let retry = await reopened.preview(slot: failedSlot, source: source, refreshIfChanged: true)
        precondition(retry?.result != nil, "A focused failed preview must retry")
        await reopenedStore.remove([id])
        let removedOriginal = await reopenedStore.load(original)
        let removedOptimized = await reopenedStore.load(optimized)
        precondition(removedOriginal == nil && removedOptimized == nil)
        print("PASS: persistent preview across fresh renderer instances; stale/focused policy; separate modes; failed preview retry; deletion")
                print("PASS: 25 thumbnails, alpha/aspect ratio, repeated access uses cache, adaptive checker fixtures; \(Date().timeIntervalSince(started))s")
    }
}
