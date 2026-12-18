import Foundation

@main
struct NounProjectSmoke {
    static func main() throws {
        // Fixed fake credentials; never use real API secrets in a test.
        let query = [("query","кофе + tea"),("limit","40"),("thumbnail_size","200")]
        let header = NounOAuth.header(baseURL: "https://api.thenounproject.com/v2/icon", query: query,
            credentials: NounCredentials(key: "fixture-key", secret: "fixture-secret&+"),
            nonce: "abcdefgh12345678", timestamp: "1700000000")
        // Independently computed using Python urllib + HMAC-SHA1.
        precondition(header.contains("oauth_signature=\"FBfMLe7LffqADoCrpX3mELuCOf4%3D\""))
        precondition(!header.contains("fixture-secret"))
        precondition(NounOAuth.queryString(query).contains("%20%2B%20"))
        let duplicateFields: [NounOAuth.Parameter] = [
            ("b", "2"), ("a", "z"), ("a", "a"), ("a", "+"), ("x y", "é")
        ]
        let normalized = NounOAuth.normalizedParameters(duplicateFields)
        precondition(normalized == "a=%2B&a=a&a=z&b=2&x%20y=%C3%A9")
        // The connection check is a signed GET with no query parameters.
        precondition(NounOAuth.queryString([]).isEmpty)
        let usageHeader = NounOAuth.header(baseURL: "https://api.thenounproject.com/v2/client/usage", query: [],
            credentials: NounCredentials(key: "fixture-key", secret: "fixture-secret&+"),
            nonce: "abcdefgh12345678", timestamp: "1700000000")
        precondition(usageHeader.contains("oauth_signature=\"r8kpY%2BEtVYtmS6naq6M9EViwLCY%3D\""))
        let usage = try NounAPI.decodeUsage(Data(#"{"monthly":{"limit":5000,"usage":440}}"#.utf8))
        precondition(usage.monthly?.limit == 5000 && usage.monthly?.usage == 440)
        do {
            _ = try NounAPI.decodeUsage(Data("{}".utf8))
            fatalError("Missing usage data accepted")
        } catch is SVGError {}
        // Isolated preferences suite: no access to real keys or application preferences.
        let suite = "svgoshnik.noun.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let check = NounConnectionCheck(checkedAt: Date(timeIntervalSince1970: 1700000000),
                                        succeeded: true, detail: nil)
        NounConnectionCheck.save(check, defaults: defaults)
        precondition(NounConnectionCheck.load(defaults: defaults) == check)
        let failure = NounConnectionCheck(checkedAt: Date(timeIntervalSince1970: 1700000001),
                                          succeeded: false, detail: "HTTP 401")
        NounConnectionCheck.save(failure, defaults: defaults)
        precondition(NounConnectionCheck.load(defaults: defaults) == failure)
        NounConnectionCheck.save(nil, defaults: defaults)
        precondition(NounConnectionCheck.load(defaults: defaults) == nil)
        let response = Data("""
        {"icons":[{"id":"123","term":"Coffee","creator":{"name":"Artist"},"license_description":"public-domain","attribution":"Coffee by Artist","permalink":"/icon/coffee-123/","thumbnail_url":"https://static.thenounproject.com/png/123-200.png"},{"id":124,"term":"Cup","thumbnail_url":"https://example.com/image.png"}],"next_page":"abc","total":45,"usage_limits":{"monthly":{"usage":1,"limit":100}}}
        """.utf8)
        let page = try NounAPI.decodeSearch(response)
        precondition(page.icons.count == 2 && page.next_page == "abc")
        precondition(page.icons[0].safeID && page.icons[0].thumbnail != nil && page.icons[0].page != nil)
        precondition(page.icons[1].thumbnail == nil)
        precondition(page.usage_limits?.monthly?.usage == 1)
        // The extra fixtures are hypothetical schema changes, not live API responses.
        let variant = Data(#"{"icons":[{"id":123,"term":"Car","creator":"Artist","attribution":null,"license_description":{"type":"unknown"}},{"id":null},{"id":"125","creator":{"name":123}},null],"next_page":"abc","total":"42","usage_limits":{"monthly":{"usage":[1,2],"limit":"unlimited"}}}"#.utf8)
        let flexible = try NounAPI.decodeSearch(variant)
        precondition(flexible.icons.count == 2 && flexible.skippedCount == 2 && flexible.total == 42)
        precondition(flexible.icons.first?.creator?.name == "Artist" && flexible.icons.first?.license_description == nil)
        precondition(flexible.usage_limits?.summary == nil)
        let changedUsage = try NounAPI.decodeSearch(Data(#"{"icons":[{"id":"123"}],"usage_limits":"not a quota"}"#.utf8))
        precondition(changedUsage.icons.count == 1 && changedUsage.usage_limits == nil)
        let stringUsage = try NounAPI.decodeUsage(Data(#"{"monthly":{"usage":"440","limit":"5000"}}"#.utf8))
        precondition(stringUsage.monthly?.usage == 440 && stringUsage.monthly?.limit == 5000)
        let newPlan = try NounAPI.decodeUsage(Data(#"{"monthly":{"usage":0.005,"limit":"unlimited"}}"#.utf8))
        precondition(newPlan.summary == nil)
        let empty = try NounAPI.decodeSearch(Data(#"{"icons":[],"total":0}"#.utf8))
        precondition(empty.icons.isEmpty && empty.skippedCount == 0)
        for malformed in [#"{"data":[],"message":"DO_NOT_EXPOSE_RESPONSE_VALUE"}"#,
                          #"{"icons":[{"id":null}]}"#, "<html>DO_NOT_EXPOSE_RESPONSE_VALUE</html>"] {
            do {
                _ = try NounAPI.decodeSearch(Data(malformed.utf8))
                fatalError("Malformed search response accepted")
            } catch let error as SVGError {
                let detail = error.localizedDescription
                precondition(detail.contains("GET /v2/icon") && detail.contains("HTTP 200"))
                precondition(!detail.contains("DO_NOT_EXPOSE_RESPONSE_VALUE"))
            }
        }

        let raw = Data(#"<svg xmlns="http://www.w3.org/2000/svg"><path d="M1 1L2 2"/></svg>"#.utf8)
        func payload(_ data: Data, type: String = "image/svg+xml") throws -> Data {
            try JSONSerialization.data(withJSONObject: ["base64_encoded_file": data.base64EncodedString(), "content_type": type])
        }
        let downloaded = try NounAPI.decodeDownload(payload(raw))
        precondition(downloaded.data == raw)
        for invalid in [Data("<html/>".utf8), Data("<svg>".utf8), Data("<!DOCTYPE svg><svg/>".utf8)] {
            do {
                _ = try NounAPI.decodeDownload(payload(invalid))
                fatalError("Invalid SVG accepted")
            } catch is SVGError {}
        }
        precondition(NounFilename.name("coffee.svg") == "coffee-tnp.svg")
        precondition(NounFilename.name("coffee-tnp.svg") == "coffee-tnp.svg")
        precondition(NounFilename.name("../coffee").contains("/") == false)
        precondition(NounFilename.name(String(repeating:"я", count:300)).utf8.count < 255)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("noun-test-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        let original = try NounOriginalStore.save(raw, id: id, name: "coffee", root: dir)
        precondition(original.lastPathComponent == "coffee-tnp.svg")
        let bytes = try Data(contentsOf: original)
        precondition(bytes == raw)
        let externalFolder = dir.appendingPathComponent("copies")
        try FileManager.default.createDirectory(at: externalFolder, withIntermediateDirectories: false)
        let first = try NounOriginalStore.copy(raw, name: "coffee", into: externalFolder)
        let second = try NounOriginalStore.copy(raw, name: "coffee", into: externalFolder)
        precondition(first.lastPathComponent == "coffee-tnp.svg" && second.lastPathComponent == "coffee-2-tnp.svg")
        let info = page.icons[0].info
        let saved = SavedSVG(id: id, name: original.lastPathComponent, url: original, raw: raw, collectionID: nil, noun: info)
        let snapshot = LibrarySnapshot(files: [saved])
        let library = dir.appendingPathComponent("library.json")
        try LocalLibraryStore.save(snapshot, to: library)
        let loaded = try LocalLibraryStore.load(from: library)
        precondition(loaded == snapshot)
        // Simulate older file without the new optional field.
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as! [String:Any]
        old.removeValue(forKey: "noun")
        let legacy = try JSONDecoder().decode(SavedSVG.self, from: JSONSerialization.data(withJSONObject: old))
        precondition(legacy.noun == nil && legacy.raw == raw && legacy.name == saved.name)
        print("PASS: Noun OAuth signature, connection check, cached check reset, search JSON, validated SVG, filenames, original storage, source metadata, old snapshot compatibility.")
    }
}
