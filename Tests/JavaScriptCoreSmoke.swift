import Foundation
import JavaScriptCore

// On macOS: swift Tests/JavaScriptCoreSmoke.swift
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("SVGoshnik/Resources")
let context = JSContext()!
context.evaluateScript("globalThis.console={warn:function(){},log:function(){},error:function(){}};")
for name in ["svgo", "pako", "bridge"] {
    context.exception = nil
    let script = try String(contentsOf: root.appendingPathComponent(name+".js"), encoding: .utf8)
    context.evaluateScript(script)
    precondition(context.exception == nil, "Loading \(name) failed: \(String(describing: context.exception))")
}
let config = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("plugins.json"))) as! [String: Any]
let plugins = config["plugins"] as! [[String:Any]]
let defaults = plugins.filter { $0["enabledByDefault"] as! Bool }.map { $0["id"] as! String }
let input = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 100 100\"><!--test--><rect x=\"1.12345\" width=\"10\" height=\"20\" fill=\"#ff0000\"/></svg>"
func run(_ plugins: [String]) throws -> [String:Any] {
    let settings: [String:Any] = ["plugins":plugins, "floatPrecision":3, "transformPrecision":5, "pretty":false, "multipass":true]
    let json = String(decoding: try JSONSerialization.data(withJSONObject: settings), as: UTF8.self)
    context.exception = nil
    let result = context.objectForKeyedSubscript("svgoshnik")!.call(withArguments: [input, json, Data(input.utf8).base64EncodedString()])
    precondition(context.exception == nil, "SVGO engine error: \(String(describing: context.exception))")
    return try JSONSerialization.jsonObject(with: Data(result!.toString().utf8)) as! [String:Any]
}
let result = try run(defaults)
precondition((result["data"] as! String).utf8.count < input.utf8.count)
for plugin in plugins { _ = try run([plugin["id"] as! String]) }
print("JavaScriptCore smoke test passed, \(plugins.count) plugins.")
