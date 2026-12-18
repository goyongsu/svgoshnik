import Foundation
import CryptoKit

@main
struct AppUpdateSmoke {
    static func main() throws {
        func version(_ text: String) -> AppReleaseVersion { AppReleaseVersion(text)! }
        precondition(version("v0.9.10-beta") > version("v0.9.2"))
        precondition(version("0.9.1-beta.11") > version("0.9.1-beta.2"))
        precondition(version("0.9.1") > version("0.9.1-beta"))
        precondition(version("0.9.1+build.2") == version("0.9.1"))
        for bad in ["", "v", "1.2", "1.02.3", "1.2.3-beta.01", "1.2.3+", "1.2.3--?"] {
            precondition(AppReleaseVersion(bad) == nil, bad)
        }
        let date = Date()
        func release(_ id: Int, _ tag: String, beta: Bool = false, draft: Bool = false, assets: [AppReleaseAsset] = []) -> AppRelease {
            AppRelease(id: id, tag_name: tag, name: nil, body: "Notes", published_at: date,
                       draft: draft, prerelease: beta, assets: assets)
        }
        let archive = "svgoshnik-0.9.3-beta-source.zip"
        let official = URL(string: "https://github.com/goyongsu/svgoshnik/releases/download/v0.9.3-beta/\(archive)")!
        let asset = AppReleaseAsset(id: 1, name: archive, size: 12, browser_download_url: official, digest: nil, state: "uploaded")
        let foreign = AppReleaseAsset(id: 2, name: archive, size: 12, browser_download_url: URL(string: "https://example.com/\(archive)")!, digest: nil, state: "uploaded")
        let badDigest = AppReleaseAsset(id: 3, name: archive, size: 12, browser_download_url: official, digest: "sha256:wrong", state: "uploaded")
        let beta = release(1, "v0.9.3-beta", beta: true, assets: [foreign, badDigest, asset])
        let stable = release(2, "v0.9.2")
        let all = [beta, stable, release(3, "v99.0.0", draft: true), release(4, "v0.9.0"), release(5, "invalid")]
        precondition(AppReleaseService.latest(all, current: version("0.9.2-beta"), includeBeta: true)?.id == 1)
        precondition(AppReleaseService.latest(all, current: version("0.9.2-beta"), includeBeta: false)?.id == 2)
        precondition(AppReleaseService.latest(all, current: version("0.9.3"), includeBeta: true) == nil)
        precondition(beta.asset(.source)?.id == 1 && beta.asset(.universal) == nil)
        // The exact real release names published for 0.9.3.
        let universalName = "svgoshnik-0.9.3-macOS-universal.zip"
        let universalURL = URL(string: "https://github.com/goyongsu/svgoshnik/releases/download/v0.9.3-beta/\(universalName)")!
        let universal = AppReleaseAsset(id: 4, name: universalName, size: 1024, browser_download_url: universalURL,
                                        digest: "sha256:" + String(repeating: "a", count: 64), state: "uploaded")
        let published = release(6, "v0.9.3-beta", beta: true, assets: [asset, universal])
        let oldInstall = AppReleaseService.latest([published], current: version("0.9.2-beta"), includeBeta: true)
        precondition(oldInstall?.asset(.source)?.name == archive)
        precondition(oldInstall?.asset(.universal)?.name == universalName)
        precondition(oldInstall?.asset(.universal)?.expectedSHA256 == String(repeating: "a", count: 64))
        precondition(AppReleaseService.latest([published], current: version("0.9.2-beta"), includeBeta: false) == nil)
        precondition(AppReleaseService.latest([published], current: version("0.9.3-beta"), includeBeta: true) == nil)

        precondition(!foreign.isOfficial(for: beta.tag_name) && !badDigest.isOfficial(for: beta.tag_name))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoded = try AppReleaseService.decode(encoder.encode(all))
        precondition(decoded.map(\.id) == [1, 2, 4])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("fixture.zip")
        let bytes = Data([0x50, 0x4b, 0x03, 0x04, 1, 2, 3, 4])
        try bytes.write(to: file)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        try AppUpdateDownload.verifyArchive(at: file, expected: digest)
        do {
            try AppUpdateDownload.verifyArchive(at: file, expected: String(repeating: "0", count: 64))
            fatalError("Mismatching digest was accepted")
        } catch AppReleaseServiceError.wrongDigest {}
        print("PASS: semver, beta filtering, draft exclusion, archive allowlist, SHA-256")
    }
}
