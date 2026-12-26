// SPDX-License-Identifier: GPL-3.0-or-later
@testable import HeyBudsKit
import Foundation
import Testing

private let budsLine = #"<!-- heysound:v1 {"product":"heybuds","version":"2.0","build":2000,"config":"buds-v1","asset":"HeyBuds-arm64.dmg"} -->"#
private let speakerLine = #"<!-- heysound:v1 {"product":"heyspeaker","version":"0.1","build":2,"config":"speaker-v1","asset":"HeySpeaker-arm64.dmg"} -->"#

private func fixtureRelease(_ tag: String = "v2.0", body: String = budsLine + "\r\n" + speakerLine,
                            assets: [String] = ["HeyBuds", "HeySpeaker", "HeyBudsClassic", "HeySoundHelper"],
                            day: Int = 11, beta: Bool = false, draft: Bool = false,
                            owner: String = "abaichuan1017", state: String = "uploaded") -> [String:Any] {
    ["tag_name": tag, "body": body, "prerelease": beta, "draft": draft, "published_at": "2026-12-\(day)T01:00:00Z",
     "assets": assets.map { name -> [String:Any] in
         let file = name + "-arm64.dmg"
         return ["name": file, "size": 1, "state": state,
                 "browser_download_url":"https://github.com/\(owner)/HeyBuds/releases/download/\(tag)/\(file)"]
     }]
}

private func checkRelease(_ product: SetupProduct, _ releases: [[String:Any]]) async throws {
    try await product.check { url in
        #expect(url.absoluteString == "https://api.github.com/repos/abaichuan1017/HeyBuds/releases?per_page=100&page=1")
        return try JSONSerialization.data(withJSONObject: releases)
    }
}

@Test func helperReleaseChecksEachProductSeparately() async throws {
    let shared = fixtureRelease()
    let newer = fixtureRelease("v2.1", body: "", assets: ["HeyBuds"], day: 12)
    let speaker = fixtureRelease("heyspeaker-v0.1", body: speakerLine, assets: ["HeySpeaker"], day: 13)
    let classic = fixtureRelease("classic-v1.0", body: "", assets: ["HeyBudsClassic"], day: 14)
    let beta = fixtureRelease("v3.0-beta", day: 15, beta: true)
    let legacy = ["0.6.9", "v0.6.8-build31", "classic-v1.0", "heysound-helper-v1.0"].map {
        fixtureRelease($0, body: "", assets: ["HeyBuds"], day: 16)
    }
    try await checkRelease(.heybuds, [shared] + legacy)
    try await checkRelease(.heybuds, [speaker, classic, shared, beta])
    try await checkRelease(.heyspeaker, [shared, newer, classic])
    try await checkRelease(.heyspeaker, [shared, speaker, newer, beta])
    await #expect(throws: SetupProduct.Problem.incompatible) {
        try await checkRelease(.heybuds, [shared, newer, speaker, classic, beta])
    }
}

@Test func helperReleaseBlocksDowngradeMalformedProfilesAndWrongAssets() async {
    for rejected in [
        fixtureRelease("v2.1", assets: []),
        fixtureRelease("v1.4.2", body: ""),
        fixtureRelease(body: speakerLine),
        fixtureRelease(body: budsLine + "\n" + budsLine),
        fixtureRelease(body: budsLine.replacingOccurrences(of: "buds-v1", with: "buds-v2")),
        fixtureRelease(body: budsLine.replacingOccurrences(of: "2000", with: "2001")),
        fixtureRelease(body: budsLine.replacingOccurrences(of: "2.0", with: "2.1")),
        fixtureRelease(owner: "other"), fixtureRelease(state: "starter"),
        fixtureRelease(assets: ["HeySoundHelper"]), fixtureRelease(assets: ["HeyBuds", "HeyBuds"])
    ] {
        await #expect(throws: SetupProduct.Problem.incompatible) {
            try await checkRelease(.heybuds, [rejected])
        }
    }
}

@Test func helperReleaseDistinguishesOfflineBetaDraftAndMissingProducts() async {
    await #expect(throws: SetupProduct.Problem.missing) {
        try await checkRelease(.heyspeaker, [fixtureRelease(draft: true), fixtureRelease(assets: ["HeyBuds"])])
    }
    await #expect(throws: SetupProduct.Problem.betaOnly) {
        try await checkRelease(.heyspeaker, [fixtureRelease(beta: true)])
    }
    await #expect(throws: SetupProduct.Problem.unavailable) {
        try await SetupProduct.heybuds.check { _ in Data("Bad Gateway".utf8) }
    }
    await #expect(throws: URLError.self) {
        try await SetupProduct.heybuds.check { _ in throw URLError(.notConnectedToInternet) }
    }
}

@Test func helperReleaseDoesNotTrustAnIncompletePage() async throws {
    var pages = 0
    try await SetupProduct.heyspeaker.check { url in
        pages += 1
        #expect(url.absoluteString.hasSuffix("page=\(pages)"))
        return try JSONSerialization.data(withJSONObject: pages == 1
            ? Array(repeating: fixtureRelease(assets: ["HeyBuds"]), count: 100)
            : [fixtureRelease()])
    }
    #expect(pages == 2)
}
