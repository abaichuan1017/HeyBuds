// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Release notes select a bundled profile. They never supply device commands,
/// service identifiers, model names or URLs to contact.
package enum SetupProduct: String, CaseIterable, Identifiable {
    case heybuds, heyspeaker
    package var id: String { rawValue }
    package var title: String { self == .heybuds ? "HeyBuds" : "HeySpeaker" }
    package var version: String { self == .heybuds ? "2.0" : "0.3" }
    private var repository: String { self == .heybuds ? "abaichuan1017/HeyBuds" : "HeySound/HeySpeaker" }
    package var projectURL: URL { URL(string: "https://github.com/\(repository)")! }
    private var asset: String { title + "-arm64.dmg" }
    private var expected: Profile {
        Profile(product: rawValue, version: version, build: self == .heybuds ? 2000 : 4,
                config: self == .heybuds ? "buds-v1" : "speaker-v1", asset: asset)
    }

    private struct Profile: Decodable, Equatable {
        let product, version: String
        let build: Int
        let config, asset: String
    }

    package enum Problem: Error, Equatable {
        case unavailable, limited, betaOnly, missing, incompatible

        package var message: String {
            switch self {
            case .unavailable: L("无法连接 GitHub 或读取发布信息。请检查网络后重试。", "Couldn’t read GitHub releases. Check your connection and try again.")
            case .limited: L("GitHub 暂时限制了请求次数。请稍后重试。", "GitHub temporarily limited requests. Try again later.")
            case .betaOnly: L("目前只找到测试版。请等待正式版。", "Only a prerelease is available. Wait for a stable release.")
            case .missing: L("尚未找到此产品的正式版。", "No stable release found for this product.")
            case .incompatible: L("最新正式版的安装包或适配配置与此助手不匹配。请在发布页核对版本并更新助手。", "The latest stable package or setup profile doesn’t match this helper. Check the release page for an update.")
            }
        }
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let state, browser_download_url: String?
            let size: Int?
        }
        let draft, prerelease: Bool
        let tag_name: String
        let published_at: Date?
        let body: String?
        let assets: [Asset]
    }

    package func check() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        try await check { url in
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("HeySound-Helper", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.url == url else { throw Problem.unavailable }
            if [403, 429].contains(http.statusCode) { throw Problem.limited }
            guard http.statusCode == 200 else { throw Problem.unavailable }
            return data
        }
    }

    // Only the headphones repository also publishes other products and historical
    // 0.x builds. A missing asset or malformed tag must never hide a newer release.
    private func belongsToProduct(_ release: Release) -> Bool {
        guard !release.draft else { return false }
        guard self == .heybuds else { return true }
        let tag = release.tag_name
        return !["classic-v", "heysound-helper-v", "heyspeaker-v", "v0.", "0."].contains { tag.hasPrefix($0) }
    }

    package func check(fetch: (URL) async throws -> Data) async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var matches: [Release] = []
        for page in 1...10 {
            try Task.checkCancellation()
            let url = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=100&page=\(page)")!
            let data = try await fetch(url)
            try Task.checkCancellation()
            guard data.count <= 12_000_000,
                  let releases = try? decoder.decode([Release].self, from: data),
                  releases.count <= 100 else { throw Problem.unavailable }
            matches += releases.filter(belongsToProduct)
            if releases.count < 100 { break }
            guard page < 10 else { throw Problem.unavailable }
        }
        // List order follows creation, not publication. Do not fall back to an
        // older compatible profile if the newest stable release is incomplete.
        let stable = matches.filter { !$0.prerelease }
        guard let latest = stable.compactMap(\.published_at).max() else {
            if !stable.isEmpty { throw Problem.incompatible }
            throw matches.isEmpty ? Problem.missing : Problem.betaOnly
        }
        let winners = stable.filter { $0.published_at == latest }
        guard stable.allSatisfy({ $0.published_at != nil }), winners.count == 1, let release = winners.first,
              let body = release.body else { throw Problem.incompatible }
        let packages = release.assets.filter { $0.name.caseInsensitiveCompare(asset) == .orderedSame }
        guard release.tag_name == "v" + version, packages.count == 1, let file = packages.first,
              file.name == asset, file.state == "uploaded", (file.size ?? 0) > 0,
              file.browser_download_url == projectURL.absoluteString + "/releases/download/" + release.tag_name + "/" + asset
        else { throw Problem.incompatible }

        let prefix = "<!-- heysound:v1 "
        let suffix = " -->"
        let markers = body.split(whereSeparator: \.isNewline).filter { $0.contains("<!-- heysound:") }
        guard markers.count == 1, let line = markers.first, line.hasPrefix(prefix), line.hasSuffix(suffix)
        else { throw Problem.incompatible }
        let payload = line.dropFirst(prefix.count).dropLast(suffix.count)
        // v1 is flat and none of its five scalar values contain colons. This
        // also rejects duplicate or extra keys that JSONDecoder would ignore.
        guard payload.count(where: { $0 == ":" }) == 5,
              let profile = try? decoder.decode(Profile.self, from: Data(payload.utf8)),
              profile == expected else { throw Problem.incompatible }
    }
}
