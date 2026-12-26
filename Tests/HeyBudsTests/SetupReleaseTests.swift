// SPDX-License-Identifier: GPL-3.0-or-later
@testable import HeyBudsKit
import Foundation
import Testing

private let budsLine = #"<!-- heysound:v1 {"product":"heybuds","version":"2.0","build":2000,"config":"buds-v1","asset":"HeyBuds-arm64.dmg"} -->"#
private let speakerLine = #"<!-- heysound:v1 {"product":"heyspeaker","version":"0.3","build":4,"config":"speaker-v1","asset":"HeySpeaker-arm64.dmg"} -->"#

private extension SetupProduct {
    var fixtureRepo: String { self == .heybuds ? "HeySound/HeyBuds" : "HeySound/HeySpeaker" }
    var fixtureTag: String { self == .heybuds ? "v2.0" : "v0.3" }
    var fixtureLine: String { self == .heybuds ? budsLine : speakerLine }
    var fixtureFiles: [String] {
        self == .heybuds
            ? ["HeyBuds-arm64.dmg", "HeyBudsClassic-universal.dmg", "HeySoundHelper-arm64.dmg"]
            : ["HeySpeaker-arm64.dmg"]
    }

    func release(_ tag: String? = nil, body: String? = nil, assets: [String]? = nil, day: Int = 11,
                 beta: Bool = false, draft: Bool = false, repo: String? = nil,
                 state: String = "uploaded", size: Int = 1) -> [String:Any] {
        let tag = tag ?? fixtureTag
        return ["tag_name": tag, "body": body ?? "Notes\r\n\(fixtureLine)\r\n", "prerelease": beta,
                "draft": draft, "published_at": "2026-12-\(day)T01:00:00Z",
                "assets": (assets ?? fixtureFiles).map { file -> [String:Any] in
                    ["name": file, "size": size, "state": state,
                     "browser_download_url":"https://github.com/\(repo ?? fixtureRepo)/releases/download/\(tag)/\(file)"]
                }]
    }

    func checkRelease(_ releases: [[String:Any]]) async throws {
        try await check { url in
            #expect(url.absoluteString == "https://api.github.com/repos/\(fixtureRepo)/releases?per_page=100&page=1")
            return try JSONSerialization.data(withJSONObject: releases)
        }
    }
}

@Test func helperReleaseChecksEachProductSeparately() async throws {
    let buds = SetupProduct.heybuds, speaker = SetupProduct.heyspeaker
    let legacy = ["0.6.9", "v0.6.8-build31", "classic-v1.0", "heysound-helper-v1.0", "heyspeaker-v0.1"].map {
        buds.release($0, body: "", day: 16)
    }
    try await buds.checkRelease([buds.release()] + legacy)
    try await speaker.checkRelease([speaker.release("v0.2", body: "", day: 10), speaker.release()])
    for product in SetupProduct.allCases {
        let beta = product.release("v3.0-beta", day: 15, beta: true)
        var withTool = product.release()
        let packages = try #require(withTool["assets"] as? [[String:Any]])
        withTool["assets"] = packages + [["name":"DebugTool.zip", "state":"starter"]]
        try await product.checkRelease([beta, withTool])
        let newer = product.release("v3.0", body: "", assets: [], day: 14)
        await #expect(throws: SetupProduct.Problem.incompatible) {
            try await product.checkRelease([product.release(), newer, beta])
        }
    }
}

@Test func helperReleaseIgnoresArchivedPackagesButRequiresCurrentOrganizationForSetup() async throws {
    let previous = "abaichuan1017/HeyBuds"
    let buds = SetupProduct.heybuds
    try await buds.checkRelease([buds.release("0.6.9", body: "", day: 15, repo: previous), buds.release()])
    for repo in [previous, "HeySound/HeyBuds-fork", "HeySound-Other/HeyBuds", "heysound/heybuds"] {
        await #expect(throws: SetupProduct.Problem.incompatible) {
            try await buds.checkRelease([buds.release(repo: repo)])
        }
    }
}

@Test func helperReleaseBlocksDowngradeMalformedProfilesAndWrongAssets() async {
    for product in SetupProduct.allCases {
        let other: SetupProduct = product == .heybuds ? .heyspeaker : .heybuds
        let marker = product.fixtureLine
        let file = product.fixtureFiles[0]
        let wrongBuild = marker.replacingOccurrences(of: product == .heybuds ? "2000," : "4,", with: "5,")
        let wrongVersion = marker.replacingOccurrences(of: String(product.fixtureTag.dropFirst()), with: "2.1")
        for rejected in [
            product.release("v2.1", assets: []),
            product.release(product == .heybuds ? "v1.4.2" : "v0.2"),
            product.release(body: ""),
            product.release(body: other.fixtureLine),
            product.release(body: marker + "\n" + other.fixtureLine),
            product.release(body: marker + "\n" + marker),
            product.release(body: marker + "\n  " + marker),
            product.release(body: marker.replacingOccurrences(of: "-v1", with: "-v2")),
            product.release(body: wrongBuild), product.release(body: wrongVersion),
            product.release(body: marker.replacingOccurrences(of: "}", with: #","build":99}"#)),
            product.release(body: marker.replacingOccurrences(of: "}", with: #","extra":"unknown"}"#)),
            product.release(repo: other.fixtureRepo), product.release(state: "starter"),
            product.release(size: 0), product.release(assets: ["HeySoundHelper-arm64.dmg"]),
            product.release(assets: [file, file]), product.release(assets: [file, file.lowercased()])
        ] {
            await #expect(throws: SetupProduct.Problem.incompatible) {
                try await product.checkRelease([rejected])
            }
        }
    }
}

@Test func helperReleaseDistinguishesOfflineBetaDraftAndMissingProducts() async {
    for product in SetupProduct.allCases {
        await #expect(throws: SetupProduct.Problem.missing) {
            try await product.checkRelease([product.release(draft: true)])
        }
        await #expect(throws: SetupProduct.Problem.betaOnly) {
            try await product.checkRelease([product.release(beta: true)])
        }
        await #expect(throws: SetupProduct.Problem.unavailable) {
            try await product.check { _ in Data("Bad Gateway".utf8) }
        }
        await #expect(throws: URLError.self) {
            try await product.check { _ in throw URLError(.notConnectedToInternet) }
        }
        await #expect(throws: SetupProduct.Problem.incompatible) {
            try await product.checkRelease([product.release(), product.release("v3.0")])
        }
        var incomplete = product.release()
        incomplete.removeValue(forKey: "published_at")
        await #expect(throws: SetupProduct.Problem.incompatible) {
            try await product.checkRelease([incomplete, product.release()])
        }
    }
}

@Test func helperReleaseDoesNotTrustAnIncompletePage() async throws {
    let speaker = SetupProduct.heyspeaker
    var pages = 0
    let first = [speaker.release()] + Array(repeating: speaker.release("v0.2", day: 10), count: 99)
    await #expect(throws: SetupProduct.Problem.incompatible) {
        try await speaker.check { url in
            pages += 1
            #expect(url.absoluteString == "https://api.github.com/repos/HeySound/HeySpeaker/releases?per_page=100&page=\(pages)")
            return try JSONSerialization.data(withJSONObject: pages == 1 ? first : [speaker.release("v0.4", day: 13)])
        }
    }
    #expect(pages == 2)
}
