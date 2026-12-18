import Foundation
import JavaScriptCore

@main
struct EngineUpdateSmoke {
    static func main() throws {
        precondition(EngineVersion("4.10.0")! > EngineVersion("4.9.9")!)
        precondition(EngineVersion("4.0.2")! > EngineVersion("4.0.1")!)
        for invalid in ["4.1", "4.01.0", "4.1.0-beta.1", "../4.1.0", "-4.0.0", "4.0.0+build", "4..0"] {
            precondition(EngineVersion(invalid) == nil)
        }
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("SVGoshnik/Resources")
        let vendored = try String(contentsOf: root.appendingPathComponent("svgo.js"), encoding: .utf8)
        let prefix = "(function(){\n"
        let suffix = "globalThis.svgo={VERSION,builtinPlugins,optimize};"
        guard vendored.hasPrefix(prefix), let end = vendored.range(of: suffix, options: .backwards) else {
            fatalError("Unexpected vendored format")
        }
        let module = String(vendored[vendored.index(vendored.startIndex, offsetBy: prefix.count)..<end.lowerBound])
            + "export{VERSION,builtinPlugins,optimize};\n"
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("svgoshnik-update-test-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let dist = temporary.appendingPathComponent("package/dist")
        try FileManager.default.createDirectory(at: dist, withIntermediateDirectories: true)
        try Data(module.utf8).write(to: dist.appendingPathComponent("svgo.browser.js"))
        try Data("MIT fixture".utf8).write(to: temporary.appendingPathComponent("package/LICENSE"))
        let archive = temporary.appendingPathComponent("fixture.tgz")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-czf", archive.path, "-C", temporary.path, "package"]
        try tar.run()
        tar.waitUntilExit()
        precondition(tar.terminationStatus == 0)
        let engine = try EngineUpdateClient.extract(Data(contentsOf: archive), version: "4.1.0")
        let script = try engine.script()
        let context = JSContext()!
        context.evaluateScript("globalThis.console={log(){},warn(){},error(){}}")
        context.evaluateScript(script)
        precondition(context.exception == nil)
        precondition(context.evaluateScript("svgo.VERSION").toString() == "4.1.0")
        let optimized = context.evaluateScript(#"svgo.optimize('<svg xmlns="http://www.w3.org/2000/svg"><rect width="10" height="10"/></svg>').data"#)
        precondition(context.exception == nil && optimized?.toString()?.contains("<svg") == true)
        // Aliased and multiline ESM exports must be handled.
        let alias = try DownloadedEngine.wrapModule("const A='4.0.1',B=[],C=()=>1;\nexport { A as VERSION, B as builtinPlugins, C as optimize };\n//# sourceMappingURL=test.map")
        context.evaluateScript(alias)
        precondition(context.exception == nil)
        precondition(context.evaluateScript("svgo.optimize()").toInt32() == 1)
        do {
            _ = try DownloadedEngine.wrapModule("export{optimize};")
            fatalError("Missing API accepted")
        } catch is SVGError {}
        let note = EngineReleaseNote(version: "4.0.1", body: "Test change", url: URL(string: "https://github.com/svg/svgo/releases/tag/v4.0.1")!, publishedAt: nil)
        let history = EngineHistoryEntry(date: Date(), action: "Test", from: "4.0.0", to: "4.0.1", notes: [note], log: ["GET", "HTTP 200"])
        let state = EngineUpdateState(active: engine, previous: nil, history: [history])
        let store = temporary.appendingPathComponent("state.json")
        try state.save(to: store)
        let restored = try EngineUpdateState.load(from: store)
        precondition(restored.active?.sha256 == engine.sha256)
        precondition(restored.history.first?.notes.first?.body == "Test change")
        precondition(restored.history.first?.log == ["GET", "HTTP 200"])
        var corrupt = try JSONSerialization.jsonObject(with: JSONEncoder().encode(engine)) as! [String: Any]
        corrupt["module"] = Data("tampered".utf8).base64EncodedString()
        let damaged = try JSONDecoder().decode(DownloadedEngine.self, from: JSONSerialization.data(withJSONObject: corrupt))
        do { _ = try damaged.script(); fatalError("Tampered engine accepted") } catch is SVGError {}
        print("PASS: engine update archive, ESM conversion, JavaScriptCore, version ordering, stored changelog and tamper rejection.")
    }
}
