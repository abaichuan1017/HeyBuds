// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Release notes select a bundled profile. They never supply device commands,
/// service identifiers, model names or URLs to contact.
package enum SetupProduct: String, CaseIterable, Identifiable {
    case heybuds, heyspeaker
    package var id: String { rawValue }
    package var title: String { self == .heybuds ? "HeyBuds" : "HeySpeaker" }
    package var version: String { self == .heybuds ? "2.0" : "0.1" }
    private var asset: String { title + "-arm64.dmg" }
    private var expected: Profile {
        Profile(product: rawValue, version: version, build: self == .heybuds ? 2000 : 2,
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
        struct Asset: Decodable { let name, state, browser_download_url: String; let size: Int }
        let draft, prerelease: Bool
        let tag_name: String
        let published_at, body: String?
        let assets: [Asset]
    }

    private static let repository = "https://github.com/abaichuan1017/HeyBuds"
    private static let api = "https://api.github.com/repos/abaichuan1017/HeyBuds/releases"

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

    // A single release can include several products. Independent releases
    // need not be marked Latest, and list order follows creation, not publication.
    package func check(fetch: (URL) async throws -> Data) async throws {
        var matches: [Release] = []
        for page in 1...10 {
            try Task.checkCancellation()
            let url = URL(string: Self.api + "?per_page=100&page=\(page)")!
            let data = try await fetch(url)
            guard data.count <= 12_000_000,
                  let releases = try? JSONDecoder().decode([Release].self, from: data) else { throw Problem.unavailable }
            matches += releases.filter { item in
                guard !item.draft else { return false }
                let tag = item.tag_name
                // Some classic releases have the same old filename as the modern app.
                // Moving an old DMG must not supersede a compatible modern profile.
                if tag.hasPrefix("classic-v") || tag.range(of: #"^v?0\."#, options: .regularExpression) != nil {
                    return false
                }
                if self == .heybuds {
                    return tag.range(of: #"^v[1-9][0-9]*\."#, options: .regularExpression) != nil
                }
                return tag.hasPrefix("heyspeaker-v") || item.assets.contains { $0.name == asset }
            }
            if releases.count < 100 { break }
            guard page < 10 else { throw Problem.unavailable }
        }
        let stable = matches.filter { !$0.prerelease }
        guard let latest = stable.compactMap(\.published_at).max() else {
            if !stable.isEmpty { throw Problem.incompatible }
            throw matches.isEmpty ? Problem.missing : Problem.betaOnly
        }
        let winners = stable.filter { $0.published_at == latest }
        guard stable.allSatisfy({ $0.published_at != nil }), winners.count == 1, let release = winners.first,
              let body = release.body else { throw Problem.incompatible }
        let validTag = release.tag_name == "v2.0" || (self == .heyspeaker && release.tag_name == "heyspeaker-v0.1")
        let packages = release.assets.filter { $0.name == asset }
        guard validTag, packages.count == 1, let file = packages.first, file.state == "uploaded", file.size > 0,
              file.browser_download_url == Self.repository + "/releases/download/" + release.tag_name + "/" + asset
        else { throw Problem.incompatible }

        let prefix = "<!-- heysound:v1 "
        let suffix = " -->"
        var profiles: [Profile] = []
        for line in body.split(whereSeparator: \.isNewline) where line.hasPrefix("<!-- heysound:") {
            guard line.hasPrefix(prefix), line.hasSuffix(suffix),
                  let profile = try? JSONDecoder().decode(Profile.self, from: Data(line.dropFirst(prefix.count).dropLast(suffix.count).utf8))
            else { throw Problem.incompatible }
            if profile.product == rawValue { profiles.append(profile) }
        }
        guard profiles == [expected] else { throw Problem.incompatible }
    }
}
