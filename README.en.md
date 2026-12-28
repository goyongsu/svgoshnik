# svgoshnik

**0.9.6 Beta · macOS 14+ · SVGO 4.1.0 · MIT**

The split export control opens a folder picker for selected, ready SVGs; its arrow opens all export options.

Library pagination: 15, 25 (default), 50, 100 or 150 SVGs per page; Cmd+A selects the current page; Select all (Cmd+Shift+A) selects all matching local results across pages in both grid and list views.

A native macOS batch SVG optimizer and local icon library for designers and developers.

- Batch optimization, before/after preview, raw and gzip size comparison. New imports are queued automatically; saved results persist between launches. Cmd+R re-optimizes selected items, or the whole current filtered list if nothing is selected. Upgrading from 0.9.4 or earlier requires one manual optimization of All files; 0.9.5 results are retained.
- Nested collections, colored tags and filters; custom optimization profiles.
- Documented optimization settings and conflict-resolution guidance.
- Light/dark appearance and full-screen preview.
- Optional Noun Project search with your own API credentials and applicable licensing terms.
- In-app SVGO update checking and history.
- Separate application update center with GitHub release notes, beta/stable channels and manual archive downloads.
- Persistent gallery thumbnails shared between grid and list; first-time generation, refresh stale artwork on focus or explicitly via the context menu. Separate SVGO and preview actions; adaptive checker contrast.

## Build locally (recommended)

Download the release source archive and compile on your own Mac. The optional prebuilt universal ZIP is ad-hoc signed, not Developer ID signed or notarized by Apple; Gatekeeper may warn. Do not disable system security.

Install and open the full Xcode app, select its Command Line Tools in **Xcode → Settings → Locations**, download/extract the source ZIP, and open Terminal in the extracted folder containing `SVGoshnik.xcodeproj`. Run:

```bash
bash Build.command
```

The app is locally built, ad-hoc signed, verified and opened from `build/svgoshnik.app`. No paid Apple Developer account, Homebrew, Node.js or npm are required for ordinary local builds. macOS 14 or newer is required; choose a current Xcode release compatible with your Mac. [Detailed guide in Russian](INSTALL.ru.md).

## Beta and independence

svgoshnik is an independent open-source beta project, not an official SVGO or SVGOMG app, and is not affiliated with their maintainers, Noun Project or Apple. It includes the open-source SVGO and pako engines with their original notices. Keep source SVGs and inspect optimization results. Noun Project is an optional third-party service with its own API terms and icon licenses.

Original project code and documentation: [MIT](LICENSE). Third-party licenses: [notices](SVGoshnik/Resources/Licenses/). [Changelog](CHANGELOG.md) · [Project website](https://goyongsu.github.io/svgoshnik/) · [Issues](https://github.com/goyongsu/svgoshnik/issues).
