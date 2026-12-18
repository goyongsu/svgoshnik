import Foundation
import CryptoKit

struct EngineDistribution: Decodable {
    let tarball: URL
    let integrity: String?
}
struct EnginePackageVersion: Decodable {
    let name: String
    let version: String
    let dist: EngineDistribution
    let deprecated: String?
}
private struct EngineRegistry: Decodable {
    let name: String
    let versions: [String: EnginePackageVersion]
    let tags: [String: String]
    enum CodingKeys: String, CodingKey { case name, versions; case tags = "dist-tags" }
}
struct EngineUpdateOffer {
    let release: EnginePackageVersion
    let notes: [EngineReleaseNote]
    let latest: String?
}
private struct GitHubRelease: Decodable {
    let tag_name: String
    let body: String?
    let published_at: Date?
    let draft: Bool
    let prerelease: Bool
}

/// Requests are limited to official HTTPS endpoints, without cookies or redirects.
private final class NoUpdateRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class EngineUpdateClient {
    private let session: URLSession
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config, delegate: NoUpdateRedirects(), delegateQueue: nil)
    }

    nonisolated private func request(_ url: URL, accept: String, limit: Int, permit404: Bool = false,
                         log: @MainActor (String) -> Void) async throws -> (Data, Int) {
        guard url.scheme == "https", ["registry.npmjs.org", "api.github.com"].contains(url.host ?? ""),
              url.user == nil, url.password == nil, url.port == nil else {
            throw SVGError.message("Адрес источника обновлений не разрешён.")
        }
        var request = URLRequest(url: url)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("svgoshnik/0.3.0", forHTTPHeaderField: "User-Agent")
        await log("GET \(url.absoluteString)")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url else {
            throw SVGError.message("Неожиданный ответ сервера.")
        }
        await log("HTTP \(http.statusCode) · \(url.host ?? "")")
        if permit404 && http.statusCode == 404 { return (Data(), 404) }
        guard http.statusCode == 200 else {
            if http.statusCode == 403 || http.statusCode == 429 {
                throw SVGError.message("Сервер ограничил запросы (HTTP \(http.statusCode)). Повторите позже.")
            }
            throw SVGError.message("Ошибка сервера HTTP \(http.statusCode).")
        }
        guard response.expectedContentLength <= Int64(limit) else {
            throw SVGError.message("Ответ сервера превышает допустимый размер.")
        }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > limit { throw SVGError.message("Ответ сервера превышает допустимый размер.") }
        }
        await log("Получено \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))")
        return (data, http.statusCode)
    }

    func check(current: String, log: @MainActor (String) -> Void) async throws -> (EngineUpdateOffer?, String?, [EngineReleaseNote]) {
        guard let installed = EngineVersion(current) else { throw SVGError.message("Некорректная текущая версия.") }
        let (data, _) = try await request(URL(string: "https://registry.npmjs.org/svgo")!,
            accept: "application/vnd.npm.install-v1+json", limit: 16 * 1024 * 1024, log: log)
        let registry = try JSONDecoder().decode(EngineRegistry.self, from: data)
        guard registry.name == "svgo" else { throw SVGError.message("Реестр вернул другой пакет.") }
        let latest = registry.tags["latest"]
        if let latest, let version = EngineVersion(latest), version.major > installed.major {
            log("SVGO \(latest) — другая мажорная версия. Для неё требуется обновление приложения.")
        }
        let candidates = registry.versions.compactMap { key, release -> (EngineVersion, EnginePackageVersion)? in
            guard release.name == "svgo", release.version == key, let version = EngineVersion(key),
                  version.major == installed.major, version > installed else { return nil }
            return (version, release)
        }.sorted { $0.0 < $1.0 }
        guard let target = candidates.last(where: { $0.1.deprecated == nil })?.1, let targetVersion = EngineVersion(target.version) else { return (nil, latest, []) }
        // Never install a candidate without release-note lookup for every skipped stable version.
        var notes: [EngineReleaseNote] = []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for (candidateVersion, release) in candidates where candidateVersion <= targetVersion {
            let tag = "v" + release.version
            let api = URL(string: "https://api.github.com/repos/svg/svgo/releases/tags/\(tag)")!
            let page = URL(string: "https://github.com/svg/svgo/releases/tag/\(tag)")!
            let (body, status) = try await request(api, accept: "application/vnd.github+json",
                                                  limit: 2 * 1024 * 1024, permit404: true, log: log)
            if status == 404 {
                // Older npm releases may not have a corresponding GitHub Release.
                notes.append(EngineReleaseNote(version: release.version,
                    body: "Для этой версии не опубликовано отдельное описание GitHub Release. См. изменения по ссылке.",
                    url: URL(string: "https://github.com/svg/svgo/compare/v\(current)...v\(release.version)")!, publishedAt: nil))
                log("Нет отдельного GitHub Release для \(tag); сохранена ссылка сравнения.")
            } else {
                let info = try decoder.decode(GitHubRelease.self, from: body)
                guard info.tag_name == tag, !info.draft, !info.prerelease else {
                    throw SVGError.message("Описание версии \(tag) не соответствует стабильному релизу.")
                }
                let description = info.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                notes.append(EngineReleaseNote(version: release.version,
                    body: description.isEmpty ? "Текст изменений отсутствует в официальном релизе." : description,
                    url: page, publishedAt: info.published_at))
                log("Changelog \(tag) получен")
            }
        }
        return (EngineUpdateOffer(release: target, notes: notes, latest: latest), latest, notes)
    }

    func download(_ offer: EngineUpdateOffer, log: @MainActor (String) -> Void) async throws -> DownloadedEngine {
        let version = offer.release.version
        guard EngineVersion(version)?.major == 4,
              offer.release.dist.tarball == URL(string: "https://registry.npmjs.org/svgo/-/svgo-\(version).tgz"),
              let integrity = offer.release.dist.integrity,
              let expected = integrity.split(separator: " ").first(where: { $0.hasPrefix("sha512-") }),
              let expectedBytes = Data(base64Encoded: String(expected.dropFirst(7))), expectedBytes.count == 64 else {
            throw SVGError.message("У пакета отсутствует корректная SHA-512 или адрес официального архива.")
        }
        let (archive, _) = try await request(offer.release.dist.tarball, accept: "application/octet-stream",
                                             limit: 24 * 1024 * 1024, log: log)
        let candidate = try await Task.detached(priority: .userInitiated) {
            guard Data(SHA512.hash(data: archive)) == expectedBytes else {
                throw SVGError.message("Контрольная сумма SHA-512 не совпала. Пакет отклонён.")
            }
            return try Self.extract(archive, version: version)
        }.value
        log("SHA-512 совпала с npm Registry")
        log("Извлечены официальный browser bundle и лицензия MIT")
        return candidate
    }

    /// Read only two named entries through stdout; never unpack an archive to disk
    /// or execute package scripts. Arguments are not interpreted by a shell.
    nonisolated static func extract(_ archive: Data, version: String) throws -> DownloadedEngine {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("svgoshnik-svgo-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("package.tgz")
        try archive.write(to: url, options: .atomic)
        func entry(_ path: String, limit: Int) throws -> Data {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            process.arguments = ["-xOzf", url.path, path]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            let reader = pipe.fileHandleForReading
            var data = Data()
            while let chunk = try reader.read(upToCount: 64 * 1024), !chunk.isEmpty {
                data.append(chunk)
                if data.count > limit {
                    process.terminate()
                    try? reader.close()
                    process.waitUntilExit()
                    throw SVGError.message("Архив SVGO превышает допустимый размер.")
                }
            }
            process.waitUntilExit()
            guard process.terminationStatus == 0, !data.isEmpty else {
                throw SVGError.message("В архиве отсутствует \(path).")
            }
            return data
        }
        let module = try entry("package/dist/svgo.browser.js", limit: 12 * 1024 * 1024)
        let licenseData = try entry("package/LICENSE", limit: 128 * 1024)
        guard let license = String(data: licenseData, encoding: .utf8) else {
            throw SVGError.message("Не удалось прочитать лицензию SVGO.")
        }
        let download = DownloadedEngine(version: version, module: module, license: license)
        _ = try download.script()
        return download
    }
}
