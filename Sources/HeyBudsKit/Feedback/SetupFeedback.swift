// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol

/// The same closed representation is used for preview, storage and every sharing path.
/// Never encode a session, a system Bluetooth name, free text, or the local profile.
struct SetupFeedback: Encodable, Equatable, Sendable {
    let schema = 1
    let product: String
    let version: String
    let helper = AppIdentity.helperVersion
    let model: String
    let firmware: String?
    let results: [String: String]

    private static let headphones: Set<String> = Set((try? ModelCatalog().models.map(\.name)) ?? [])
    static let statuses = Set(["passed", "failed", "skipped", "restoreFailed", "stopped"])
    private static let headphoneFields = ["connection", "battery", "anc", "transparency", "off", "multipoint", "eq", "game", "spatial"]
    static let fields = headphoneFields + ["volume", "lighting", "input"]

    init?(product: String, version: String?, model: String, firmware: String?, results: [String: String]) {
        guard let target = SetupProduct(rawValue: product), target.version == version,
              results["connection"] != nil, results.count <= Self.fields.count else { return nil }
        let buds = target == .heybuds
        let speaker = CheckedSpeaker(rawValue: model) ?? .audio
        let allowed = buds ? Self.headphoneFields : ["connection"] + speaker.features
        guard results.keys.allSatisfy(allowed.contains), results.values.allSatisfy(Self.statuses.contains),
              results["connection"] == "passed" || results.count == 1 else { return nil }
        self.product = product
        self.version = target.version
        // Emit only canonical catalog spellings and drop firmware on generic reports.
        let canonical = buds ? Self.headphones.first { $0 == model } : (speaker == .audio ? nil : speaker.rawValue)
        self.model = canonical ?? (buds ? "Generic Bluetooth Headphones" : CheckedSpeaker.audio.rawValue)
        // Speaker history deliberately omits firmware. Both apps must encode
        // the same report when a saved check is shared again.
        if buds, canonical != nil, let firmware, firmware.utf8.count <= 19,
           firmware.range(of: #"^[0-9]{1,4}(?:\.[0-9]{1,4}){1,3}\z"#, options: .regularExpression) != nil {
            self.firmware = firmware
        } else { self.firmware = nil }
        self.results = results
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    var title: String { "[\(product == "heybuds" ? "HeyBuds" : "HeySpeaker")] \(model)" }
    func draft(publicIssue: Bool) throws -> URL {
        let text = String(decoding: try encoded(), as: UTF8.self)
        guard let target = SetupProduct(rawValue: product) else { throw URLError(.badURL) }
        var parts = URLComponents(string: publicIssue ? target.projectURL.absoluteString + "/issues/new" : "mailto:")
        parts?.queryItems = [URLQueryItem(name: publicIssue ? "title" : "subject", value: title),
                             URLQueryItem(name: "body", value: publicIssue ? "\u{60}\u{60}\u{60}json\n\(text)\n\u{60}\u{60}\u{60}" : text)]
        let escaped = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = escaped
        guard let url = parts?.url else { throw URLError(.badURL) }
        return url
    }

    func save(in directory: URL? = nil) throws -> URL {
        let files = FileManager.default
        let folder = try directory ?? files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)
            .appending(path: "HeySound Helper/Reports", directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let info = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard info.isDirectory == true, info.isSymbolicLink != true else { throw CocoaError(.fileWriteNoPermission) }
        let file = folder.appendingPathComponent(UUID().uuidString + ".json")
        try encoded().write(to: file, options: [.withoutOverwriting])
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return file
    }
}

private final class RejectFeedbackRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum FeedbackService {
    // Fixed destination. Never take a feedback endpoint from a release body or the device.
    static let endpoint = URL(string: "https://heysound-feedback.heysound.workers.dev/v1/feedback")
    enum Outcome: Equatable { case sent, duplicate }
    enum Problem: Error { case unavailable, throttled, declined }
    static func response(status: Int, data: Data) throws -> Outcome {
        if status == 429 { throw Problem.throttled }
        guard data.count <= 256, let value = try? JSONDecoder().decode([String:String].self, from: data) else {
            throw Problem.declined
        }
        switch (status, value["status"]) {
        case (201, "received"): return .sent
        case (200, "duplicate"): return .duplicate
        default: throw Problem.declined
        }
    }
    static func send(_ report: SetupFeedback) async throws -> Outcome {
        guard let url = endpoint, url.scheme == "https" else { throw Problem.unavailable }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 24
        let session = URLSession(configuration: configuration, delegate: RejectFeedbackRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("HeySound-Helper", forHTTPHeaderField: "User-Agent")
        request.httpBody = try report.encoded()
        let (data, reply) = try await session.data(for: request)
        guard let http = reply as? HTTPURLResponse, http.url == url else { throw Problem.declined }
        return try response(status: http.statusCode, data: data)
    }
}
