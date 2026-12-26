// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import HeyBudsKit

private func exampleFeedback() throws -> SetupFeedback {
    try #require(SetupFeedback(product: "heybuds", version: "2.0", model: "OnePlus Buds Pro 4",
                               firmware: "0.0.0", results: ["connection":"passed", "anc":"skipped",
                                                           "transparency":"stopped", "multipoint":"skipped"]))
}

@Test func feedbackCanonicalReportExcludesUntrustedStrings() throws {
    let original = try exampleFeedback()
    #expect(original.model == "OnePlus Buds Pro 4")
    #expect(original.firmware == "0.0.0")
    for name in ["My Earphones", "SYNTHETIC-IDENTIFIER", "@someone", "EDIFIER M60", " OnePlus Buds Pro 4\n"] {
        let safe = try #require(SetupFeedback(product:"heybuds",version:"2.0",model:name,
                                             firmware:"1.2.3",results:["connection":"stopped"]))
        let json = try JSONSerialization.jsonObject(with: safe.encoded()) as? [String:Any]
        #expect(Set(try #require(json).keys) == Set(["schema","product","version","helper","model","results"]))
        #expect(safe.model == "Generic Bluetooth Headphones")
        #expect(safe.firmware == nil)
        #expect(!String(decoding: try safe.encoded(),as:UTF8.self).contains(name))
    }
    for version in ["123456789", "1.2.3\n", "1.2.3.4.5", "1.2.3+identity", "1.2@example.org"] {
        let safe = try #require(SetupFeedback(product:"heyspeaker",version:"0.3",model:"EDIFIER M90",
                                             firmware:version,results:["connection":"passed","input":"restoreFailed"]))
        #expect(safe.firmware == nil)
    }
}

@Test func feedbackDisallowsCrossProductFieldsAndInvalidProgress() throws {
    for invalid in [[:],["connection":"passed","notes":"passed"],["connection":"passed","health":"passed"],
                    ["connection":"failed","anc":"passed"],["connection":"passed","lighting":"passed"],
                    ["connection":"arbitrary payload"],["anc":"passed"],["address":"passed"]] {
        #expect(SetupFeedback(product:"heybuds",version:"2.0",model:"",firmware:nil,results:invalid) == nil)
    }
    for pair: (String, String?) in [("heybuds",nil),("heyspeaker","2.0"),("heyspeaker","0.1"),("heyspeaker","0.2"),("something","2.0"),("heybuds","1.4.2")] {
        #expect(SetupFeedback(product:pair.0,version:pair.1,model:"",firmware:nil,results:["connection":"stopped"]) == nil)
    }
    #expect(SetupFeedback(product:"heyspeaker",version:"0.3",model:"EDIFIER M90",firmware:nil,
                          results:["connection":"passed","anc":"passed"]) == nil)
}

@Test func feedbackLocalAndDraftRepresentationsMatch() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let report = try exampleFeedback()
    let file = try report.save(in: folder)
    let data = try report.encoded()
    #expect(try Data(contentsOf: file) == data)
    #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    let text = String(decoding: data, as: UTF8.self)
    for publish in [true,false] {
        let url = try report.draft(publicIssue: publish)
        let draft = try #require(URLComponents(url:url,resolvingAgainstBaseURL:false))
        #expect(draft.scheme == (publish ? "https" : "mailto"))
        #expect(draft.host == (publish ? "github.com" : nil))
        #expect(draft.path == (publish ? "/HeySound/HeyBuds/issues/new" : ""))
        #expect(draft.queryItems?.first { $0.name == "body" }?.value?.contains(text) == true)
    }
    #expect(throws: (any Error).self) { try report.save(in: file) }
}

@Test func feedbackRestrictsEachSpeakerToItsVerifiableSettings() throws {
    let expected: [CheckedSpeaker: Set<String>] = [
        .audio: ["volume"], .m60: ["lighting", "input"], .m90: ["input"], .lumina: ["lighting", "input"]
    ]
    for (model, supported) in expected {
        for feature in ["volume", "lighting", "input", "eq", "anc"] {
            let report = SetupFeedback(product: "heyspeaker", version: "0.3", model: model.rawValue,
                                       firmware: "1.0.1", results: ["connection":"passed", feature:"passed"])
            #expect((report != nil) == supported.contains(feature))
            #expect(report?.firmware == nil)
        }
    }
    let generic = try #require(SetupFeedback(product: "heyspeaker", version: "0.3", model: "Personal speaker",
                                              firmware: "1.2.3", results: ["connection":"passed", "volume":"passed"]))
    #expect(generic.model == "Generic Bluetooth Speaker")
    #expect(generic.firmware == nil)
    #expect(SetupFeedback(product: "heyspeaker", version: "0.3", model: "Personal speaker", firmware: nil,
                          results: ["connection":"passed", "input":"passed"]) == nil)
}

@Test func luminaReportMatchesHistoryResubmission() throws {
    let model = CheckedSpeaker.lumina.rawValue
    let results = ["connection":"passed", "lighting":"skipped", "input":"passed"]
    let direct = try #require(SetupFeedback(product: "heyspeaker", version: "0.3", model: model,
                                            firmware: "1.0.1", results: results))
    let history = try #require(SetupFeedback(product: "heyspeaker", version: "0.3", model: model,
                                             firmware: nil, results: results))
    #expect(try direct.encoded() == history.encoded())
    let fields = try #require(JSONSerialization.jsonObject(with: direct.encoded()) as? [String:Any])
    #expect(Set(fields.keys) == ["schema", "product", "version", "helper", "model", "results"])
}

@Test func feedbackUsesTheSpeakerRepositoryAndVerifiedVersion() throws {
    let report = try #require(SetupFeedback(product: "heyspeaker", version: "0.3", model: "EDIFIER M60",
                                            firmware: nil, results: ["connection":"passed","input":"skipped"]))
    let issue = try #require(URLComponents(url: report.draft(publicIssue: true), resolvingAgainstBaseURL: false))
    #expect(issue.scheme == "https")
    #expect(issue.host == "github.com")
    #expect(issue.path == "/HeySound/HeySpeaker/issues/new")
    #expect(issue.queryItems?.first { $0.name == "title" }?.value == "[HeySpeaker] EDIFIER M60")
    let text = String(decoding: try report.encoded(), as: UTF8.self)
    #expect(issue.queryItems?.first { $0.name == "body" }?.value?.contains(text) == true)
    #expect(report.version == "0.3")
    #expect(report.helper == "1.0")
}

@Test func feedbackTreatsOnlyConfirmedServerResponsesAsSuccess() throws {
    let received = Data(#"{"status":"received"}"#.utf8)
    let duplicate = Data(#"{"status":"duplicate"}"#.utf8)
    #expect(try FeedbackService.response(status:201,data:received) == .sent)
    #expect(try FeedbackService.response(status:200,data:duplicate) == .duplicate)
    #expect(throws: FeedbackService.Problem.throttled) { try FeedbackService.response(status:429,data:Data()) }
    for status in [200,202,301,307,400,404,503] {
        #expect(throws: FeedbackService.Problem.declined) { try FeedbackService.response(status:status,data:received) }
    }
    #expect(throws: FeedbackService.Problem.declined) { try FeedbackService.response(status:201,data:Data()) }
}

// Explicit local operator check only. Fixed synthetic input, no device access or user preferences.
@Test(.enabled(if: ProcessInfo.processInfo.environment["HEYSOUND_SYNTHETIC_FEEDBACK"] == "1"))
func anonymousIntegrationSendsOnlyTheSyntheticFixture() async throws {
    let report = try exampleFeedback()
    let initial = try await FeedbackService.send(report)
    #expect(initial == .sent || initial == .duplicate)
    #expect(try await FeedbackService.send(report) == .duplicate)
}
