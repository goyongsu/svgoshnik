import Foundation
import CryptoKit
import Security

struct NounCredentials: Codable {
    let key: String
    let secret: String
    var valid: Bool { !key.isEmpty && !secret.isEmpty }
}

enum NounKeychain {
    private static let service = "app.svgoshnik.mac.nounproject"
    private static let account = "api-credentials"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    static func load() throws -> NounCredentials? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw error(status) }
        return try JSONDecoder().decode(NounCredentials.self, from: data)
    }
    static func save(_ value: NounCredentials) throws {
        guard value.valid else { throw SVGError.message("Введите API Key и API Secret.") }
        let data = try JSONEncoder().encode(value)
        let updated = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw error(updated) }
        var request = query
        request[kSecValueData as String] = data
        let status = SecItemAdd(request as CFDictionary, nil)
        guard status == errSecSuccess else { throw error(status) }
    }
    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw error(status) }
    }
    private static func error(_ status: OSStatus) -> Error {
        let detail = SecCopyErrorMessageString(status, nil).map { $0 as String } ?? String(status)
        return SVGError.message("Связка ключей macOS: \(detail)")
    }
}

/// RFC 5849 OAuth 1.0a, HMAC-SHA1. Noun Project uses consumer key/secret
/// without token. Query and OAuth fields are normalized identically.
enum NounOAuth {
    typealias Parameter = (String, String)

    static func percent(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    static func queryString(_ query: [Parameter]) -> String {
        var fields: [String] = []
        for (key, value) in query {
            let encodedKey = percent(key)
            let encodedValue = percent(value)
            fields.append(encodedKey + "=" + encodedValue)
        }
        return fields.joined(separator: "&")
    }

    // Sort encoded keys first, then encoded values (RFC 5849).
    // Explicit loops and types keep Swift's type checker out of a costly
    // map/sorted/map chain, particularly in optimized Release builds.
    static func normalizedParameters(_ parameters: [Parameter]) -> String {
        var encoded: [Parameter] = []
        encoded.reserveCapacity(parameters.count)
        for (key, value) in parameters {
            encoded.append((percent(key), percent(value)))
        }
        encoded.sort { (lhs: Parameter, rhs: Parameter) -> Bool in
            if lhs.0 == rhs.0 {
                return lhs.1 < rhs.1
            }
            return lhs.0 < rhs.0
        }
        var fields: [String] = []
        fields.reserveCapacity(encoded.count)
        for (key, value) in encoded {
            fields.append(key + "=" + value)
        }
        return fields.joined(separator: "&")
    }

    static func header(baseURL: String, query: [Parameter], credentials: NounCredentials,
                       nonce: String = UUID().uuidString.replacingOccurrences(of: "-", with: ""),
                       timestamp: String = String(Int(Date().timeIntervalSince1970))) -> String {
        var oauth: [Parameter] = [
            ("oauth_consumer_key", credentials.key),
            ("oauth_nonce", nonce),
            ("oauth_signature_method", "HMAC-SHA1"),
            ("oauth_timestamp", timestamp),
            ("oauth_version", "1.0")
        ]

        let parameters: [Parameter] = query + oauth
        let normalized: String = normalizedParameters(parameters)
        let encodedURL: String = percent(baseURL)
        let encodedParameters: String = percent(normalized)
        let base: String = "GET&" + encodedURL + "&" + encodedParameters
        let secret: String = percent(credentials.secret) + "&"
        let signingKey = SymmetricKey(data: Data(secret.utf8))
        let baseData = Data(base.utf8)
        let authenticationCode = HMAC<Insecure.SHA1>.authenticationCode(for: baseData, using: signingKey)
        let signatureData = Data(authenticationCode)
        let signature: String = signatureData.base64EncodedString()
        oauth.append(("oauth_signature", signature))

        oauth.sort { (lhs: Parameter, rhs: Parameter) -> Bool in
            return lhs.0 < rhs.0
        }
        var headerFields: [String] = []
        for (key, value) in oauth {
            let encodedKey = percent(key)
            let encodedValue = percent(value)
            let field = encodedKey + "=\"" + encodedValue + "\""
            headerFields.append(field)
        }
        return "OAuth " + headerFields.joined(separator: ", ")
    }
}

struct NounIcon: Decodable, Identifiable {
    struct Creator: Decodable {
        let name: String?
        enum CodingKeys: String, CodingKey { case name }
        init(from decoder: Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) {
                name = text
            } else {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                name = try? values.decode(String.self, forKey: .name)
            }
        }
    }
    let id: String
    let term: String?
    let attribution: String?
    let creator: Creator?
    let license_description: String?
    let permalink: String?
    let thumbnail_url: String?
    enum CodingKeys: String, CodingKey { case id, term, attribution, creator, license_description, permalink, thumbnail_url }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let string = try? values.decode(String.self, forKey: .id) { id = string }
        else { id = String(try values.decode(Int.self, forKey: .id)) }
        // An optional field must not invalidate an otherwise usable icon.
        term = try? values.decode(String.self, forKey: .term)
        attribution = try? values.decode(String.self, forKey: .attribution)
        creator = try? values.decode(Creator.self, forKey: .creator)
        license_description = try? values.decode(String.self, forKey: .license_description)
        permalink = try? values.decode(String.self, forKey: .permalink)
        thumbnail_url = try? values.decode(String.self, forKey: .thumbnail_url)
    }
    var title: String {
        if let term, !term.isEmpty { return term }
        return "Icon \(id)"
    }
    var safeID: Bool { !id.isEmpty && id.utf8.count <= 20 && id.utf8.allSatisfy { $0 >= 48 && $0 <= 57 } }
    var thumbnail: URL? {
        guard let thumbnail_url, let url = URL(string: thumbnail_url), url.scheme == "https",
              url.host == "static.thenounproject.com", url.user == nil, url.password == nil, url.port == nil else { return nil }
        return url
    }
    var page: URL? {
        guard let permalink, let base = URL(string: "https://thenounproject.com"),
              let url = URL(string: permalink, relativeTo: base)?.absoluteURL, url.scheme == "https",
              ["thenounproject.com", "www.thenounproject.com"].contains(url.host ?? ""),
              url.user == nil, url.password == nil, url.port == nil else { return nil }
        return url
    }
    var info: NounAssetInfo {
        NounAssetInfo(iconID: id, term: title, creator: creator?.name, attribution: attribution,
                      license: license_description, permalink: page, downloadedAt: Date())
    }
}
enum NounStyle: String, CaseIterable, Identifiable {
    case all, solid, line
    var id: String { rawValue }
    var title: String { switch self { case .all: "Все стили"; case .solid: "Заливка"; case .line: "Линии" } }
}
private extension KeyedDecodingContainer {
    func nounInteger(_ key: Key) -> Int? {
        if let number = try? decode(Int.self, forKey: key) { return number }
        if let string = try? decode(String.self, forKey: key) { return Int(string) }
        return nil
    }
    func nounToken(_ key: Key) -> String? {
        if let string = try? decode(String.self, forKey: key), !string.isEmpty { return string }
        if let number = try? decode(Int.self, forKey: key) { return String(number) }
        return nil
    }
}
struct NounUsage: Decodable {
    struct Monthly: Decodable {
        let limit: Int?
        let usage: Int?
        enum CodingKeys: String, CodingKey { case limit, usage }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            limit = values.nounInteger(.limit)
            usage = values.nounInteger(.usage)
        }
    }
    let monthly: Monthly?
    enum CodingKeys: String, CodingKey { case monthly }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        monthly = try? values.decode(Monthly.self, forKey: .monthly)
    }
    var summary: String? {
        guard let used = monthly?.usage else { return nil }
        if let limit = monthly?.limit { return "Запросы за месяц: \(used) / \(limit)" }
        return "Запросы за месяц: \(used)"
    }
}
/// Stores only the outcome of an explicit API check, never the API key or secret.
struct NounConnectionCheck: Codable, Equatable {
    let checkedAt: Date
    let succeeded: Bool
    let detail: String?
    static let defaultsKey = "nounProject.lastConnectionCheck.v1"

    static func load(defaults: UserDefaults = .standard) -> Self? {
        guard let data = defaults.data(forKey: defaultsKey) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
    static func save(_ check: Self?, defaults: UserDefaults = .standard) {
        if let check, let data = try? JSONEncoder().encode(check) {
            defaults.set(data, forKey: defaultsKey)
        } else {
            defaults.removeObject(forKey: defaultsKey)
        }
    }
}
struct NounSearchResponse: Decodable {
    private struct Entry: Decodable {
        let icon: NounIcon?
        init(from decoder: Decoder) throws {
            icon = try? NounIcon(from: decoder)
        }
    }
    let icons: [NounIcon]
    let next_page: String?
    let total: Int?
    let usage_limits: NounUsage?
    let skippedCount: Int
    enum CodingKeys: String, CodingKey { case icons, next_page, total, usage_limits }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let entries = try values.decode([Entry].self, forKey: .icons)
        let valid = entries.compactMap(\.icon).filter { $0.safeID }
        guard entries.isEmpty || !valid.isEmpty else {
            // Recover a precise coding path when every record is unusable.
            _ = try values.decode([NounIcon].self, forKey: .icons)
            throw DecodingError.dataCorruptedError(forKey: .icons, in: values,
                debugDescription: "No usable icon IDs")
        }
        icons = valid
        skippedCount = entries.count - valid.count
        next_page = values.nounToken(.next_page)
        total = values.nounInteger(.total)
        usage_limits = try? values.decode(NounUsage.self, forKey: .usage_limits)
    }
}
private struct NounDownloadResponse: Decodable {
    let base64_encoded_file: String
    let content_type: String?
    let usage_limits: NounUsage?
    enum CodingKeys: String, CodingKey { case base64_encoded_file, content_type, usage_limits }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        base64_encoded_file = try values.decode(String.self, forKey: .base64_encoded_file)
        content_type = try values.decodeIfPresent(String.self, forKey: .content_type)
        usage_limits = try? values.decode(NounUsage.self, forKey: .usage_limits)
    }
}
struct NounDownload {
    let data: Data
    let usage: NounUsage?
}

private final class NounNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class NounAPI: @unchecked Sendable {
    private let session: URLSession
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config, delegate: NounNoRedirect(), delegateQueue: nil)
    }
    /// Read-only authenticated endpoint. No icon search or download is required.
    func checkConnection(credentials: NounCredentials) async throws -> NounUsage {
        let data = try await request(path: "/v2/client/usage", query: [], credentials: credentials, limit: 256 * 1024)
        return try Self.decodeUsage(data)
    }

    static func decodeUsage(_ data: Data) throws -> NounUsage {
        let path = "/v2/client/usage"
        let usage = try decodeResponse(NounUsage.self, data: data, path: path)
        // The authenticated response may use different counters on newer plans.
        // Confirm the documented usage object, without inventing a numeric quota.
        guard usage.monthly != nil else {
            throw SVGError.message("Noun Project · GET \(path) · HTTP 200: не найден объект monthly. " + responseShape(data))
        }
        return usage
    }

    static func decodeSearch(_ data: Data) throws -> NounSearchResponse {
        try decodeResponse(NounSearchResponse.self, data: data, path: "/v2/icon")
    }

    private static func decodeResponse<T: Decodable>(_ type: T.Type, data: Data, path: String) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch let error as DecodingError {
            throw SVGError.message("Noun Project · GET \(path) · HTTP 200: " +
                decodingDetail(error) + ". " + responseShape(data))
        }
    }

    // Only structural metadata: no response values, URLs, query strings, or auth headers.
    private static func decodingDetail(_ error: DecodingError) -> String {
        let path: [CodingKey]
        let reason: String
        switch error {
        case .keyNotFound(let key, let context):
            path = context.codingPath + [key]; reason = "нет обязательного поля"
        case .typeMismatch(let type, let context):
            path = context.codingPath; reason = "ожидался тип " + String(describing: type)
        case .valueNotFound(let type, let context):
            path = context.codingPath; reason = "отсутствует значение типа " + String(describing: type)
        case .dataCorrupted(let context):
            path = context.codingPath; reason = "некорректные данные"
        @unknown default:
            path = []; reason = "неизвестная ошибка декодирования"
        }
        let parts: [String] = path.map { key in
            if let index = key.intValue { return String(index) }
            return key.stringValue
        }
        let field = parts.joined(separator: ".")
        return reason + " (поле: " + (field.isEmpty ? "корень JSON" : field) + ")"
    }

    private static func responseShape(_ data: Data) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return "Ответ не JSON (\(data.count) байт)."
        }
        guard let object = root as? [String: Any] else {
            return "Корень JSON — не объект (\(data.count) байт)."
        }
        func keys(_ object: [String: Any]) -> String {
            // Limit both count and length of names; do not include arbitrary long keys.
            let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")
            let safe = object.keys.filter { key in
                key.count <= 32 && key.unicodeScalars.allSatisfy { allowed.contains($0) }
            }
            return safe.sorted().prefix(24).joined(separator: ", ")
        }
        var detail = "Поля JSON: [" + keys(object) + "]."
        if let icons = object["icons"] as? [Any] {
            detail += " icons: \(icons.count)."
            if let first = icons.first as? [String: Any] {
                detail += " Поля первой иконки: [" + keys(first) + "]."
            }
        }
        return detail
    }

    func search(_ term: String, style: NounStyle, publicDomain: Bool, page: String?,
                credentials: NounCredentials) async throws -> NounSearchResponse {
        var query = [("query", term), ("limit", "40"), ("thumbnail_size", "200")]
        if publicDomain { query.append(("limit_to_public_domain", "1")) }
        if style != .all { query.append(("styles", style.rawValue)) }
        if let page { query.append(("next_page", page)) }
        let data = try await request(path: "/v2/icon", query: query, credentials: credentials, limit: 6 * 1024 * 1024)
        return try Self.decodeSearch(data)
    }

    func download(_ icon: NounIcon, credentials: NounCredentials) async throws -> NounDownload {
        guard icon.safeID else { throw SVGError.message("Некорректный ID иконки.") }
        let response = try await request(path: "/v2/icon/\(icon.id)/download",
            query: [("filetype", "svg"), ("color", "000000")], credentials: credentials, limit: 16 * 1024 * 1024)
        return try Self.decodeDownload(response)
    }

    static func decodeDownload(_ response: Data) throws -> NounDownload {
        let payload = try decodeResponse(NounDownloadResponse.self, data: response, path: "/v2/icon/{id}/download")
        guard payload.content_type?.lowercased().hasPrefix("image/svg+xml") != false,
              let data = Data(base64Encoded: payload.base64_encoded_file), data.count <= 10 * 1024 * 1024,
              let source = SVGText.decode(data),
              source.range(of: "<!DOCTYPE", options: .caseInsensitive) == nil,
              source.range(of: "<!ENTITY", options: .caseInsensitive) == nil else {
            throw SVGError.message("Сервер не вернул корректный SVG.")
        }
        let parser = XMLParser(data: data)
        let delegate = NounSVGRoot()
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), delegate.valid else { throw SVGError.message("Файл не является корректным SVG.") }
        return NounDownload(data: data, usage: payload.usage_limits)
    }

    private func request(path: String, query: [(String, String)], credentials: NounCredentials, limit: Int) async throws -> Data {
        guard credentials.valid else { throw SVGError.message("Сначала подключите Noun Project.") }
        let base = "https://api.thenounproject.com" + path
        let address = query.isEmpty ? base : base + "?" + NounOAuth.queryString(query)
        guard let url = URL(string: address) else { throw SVGError.message("Некорректный запрос.") }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("svgoshnik/0.9.0", forHTTPHeaderField: "User-Agent")
        request.setValue(NounOAuth.header(baseURL: base, query: query, credentials: credentials), forHTTPHeaderField: "Authorization")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url else { throw SVGError.message("Неожиданный ответ API.") }
        switch http.statusCode {
        case 200: break
        case 401: throw SVGError.message("HTTP 401: проверьте API Key и API Secret, а также системное время.")
        case 402, 403: throw SVGError.message("HTTP \(http.statusCode): тариф или разрешения API не позволяют выполнить запрос. Проверьте доступ и лимит аккаунта Noun Project.")
        case 404:
            let message = path == "/v2/client/usage" ? "HTTP 404: проверка подключения недоступна." : "HTTP 404: иконка больше недоступна."
            throw SVGError.message(message)
        case 429: throw SVGError.message("HTTP 429: достигнут лимит запросов. Повторите позже.")
        default: throw SVGError.message("Noun Project: HTTP \(http.statusCode).")
        }
        guard response.expectedContentLength <= Int64(limit) else { throw SVGError.message("Ответ сервера слишком большой.") }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > limit { throw SVGError.message("Ответ сервера слишком большой.") }
        }
        return data
    }

    static func message(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut: return "Сервер не ответил вовремя. Запрос остановлен; можно повторить вручную."
            case .notConnectedToInternet, .networkConnectionLost: return "Нет подключения к интернету или соединение прервано."
            case .cancelled: return "Запрос отменён."
            default: return "Не удалось подключиться к Noun Project (код \(urlError.errorCode))."
            }
        }
        if error is CancellationError { return "Запрос отменён." }
        if let decodingError = error as? DecodingError { return "Noun Project: " + decodingDetail(decodingError) }
        return error.localizedDescription
    }
}
private final class NounSVGRoot: NSObject, XMLParserDelegate {
    private var seen = false
    private(set) var valid = false
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        guard !seen else { return }
        seen = true
        valid = elementName == "svg" && (namespaceURI == nil || namespaceURI == "" || namespaceURI == "http://www.w3.org/2000/svg")
        if !valid { parser.abortParsing() }
    }
}
