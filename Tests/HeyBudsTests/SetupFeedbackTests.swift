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
        let safe = try #require(SetupFeedback(product:"heyspeaker",version:"0.1",model:"EDIFIER M90",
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
    for pair: (String, String?) in [("heybuds",nil),("heyspeaker","2.0"),("something","2.0"),("heybuds","1.4.2")] {
        #expect(SetupFeedback(product:pair.0,version:pair.1,model:"",firmware:nil,results:["connection":"stopped"]) == nil)
    }
    #expect(SetupFeedback(product:"heyspeaker",version:"0.1",model:"EDIFIER M90",firmware:nil,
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
        #expect(draft.path == (publish ? "/abaichuan1017/HeyBuds/issues/new" : ""))
        #expect(draft.queryItems?.first { $0.name == "body" }?.value?.contains(text) == true)
    }
    #expect(throws: (any Error).self) { try report.save(in: file) }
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
