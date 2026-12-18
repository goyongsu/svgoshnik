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
        print("PASS: 25 thumbnails, alpha/aspect ratio, repeated access uses cache; \(Date().timeIntervalSince(started))s")
    }
}
