import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import CryptoKit

// Verify without accessing signing credentials, including on CI machines.
func require(_ condition:Bool,_ message:String) throws {
    if !condition { throw NSError(domain:"HeyBudsUpdateAudit",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }
}
do {
let arguments=CommandLine.arguments
guard (4...5).contains(arguments.count) else { fatalError("Usage: swift scripts/verify-update.swift appcast.xml archive-or-dash public-key [version]") }
let data=try Data(contentsOf:URL(fileURLWithPath:arguments[1]))
let marker=Data("<!-- sparkle-signatures:\n".utf8)
let range=data.range(of:marker,options:.backwards)
try require(range != nil,"Unsigned feed")
let content=data.prefix(range!.lowerBound)
let trailer=String(decoding:data.suffix(from:range!.lowerBound),as:UTF8.self)
let lines=trailer.split(separator:"\n").map(String.init)
try require(lines.count == 4 && lines[0] == "<!-- sparkle-signatures:" && lines[3] == "-->","Invalid signing block")
try require(lines[1].hasPrefix("edSignature: ") && lines[2].hasPrefix("length: "),"Missing feed signature")
try require(Int(lines[2].dropFirst("length: ".count)) == content.count,"Incorrect signed feed length")
let key=try Curve25519.Signing.PublicKey(rawRepresentation:Data(base64Encoded:arguments[3]) ?? Data())
let feedSignature=Data(base64Encoded:String(lines[1].dropFirst("edSignature: ".count))) ?? Data()
try require(key.isValidSignature(feedSignature,for:content),"Feed signature mismatch")
let document=try XMLDocument(data:Data(content))
let items = try document.nodes(forXPath: "/rss/channel/item").compactMap { $0 as? XMLElement }
try require((1...2).contains(items.count), "Expected one release per supported system range")
var archiveVersions = [String]()
var builds = Set<Int>()
var ranges = [(minimum: Int, maximum: Int)]()
var verifiedArchive = false
for item in items {
    func field(_ name: String) -> String? {
        item.elements(forLocalName: name, uri: "http://www.andymatuschak.org/xml-namespaces/sparkle").first?.stringValue
    }
    guard let version = field("shortVersionString"), let build = Int(field("version") ?? ""),
          let minimum = field("minimumSystemVersion")?.split(separator: ".").first.flatMap({ Int($0) }),
          let enclosure = item.elements(forName: "enclosure").first else {
        throw NSError(domain: "HeyBudsUpdateAudit", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing release metadata"])
    }
    let maximum = field("maximumSystemVersion").flatMap { Int($0.split(separator: ".").first ?? "") } ?? Int.max
    try require(ranges.allSatisfy { minimum > $0.maximum || maximum < $0.minimum }, "Overlapping system ranges")
    ranges.append((minimum, maximum))
    try require(builds.insert(build).inserted && minimum <= maximum, "Invalid release identity or system range")
    try require(version.range(of: #"^[0-9]+(?:\.[0-9]+){1,2}\z"#,options:.regularExpression) != nil, "Invalid stable version")
    let classic = minimum == 13 && maximum == 15
    let universal = classic && build >= 32
    if classic {
        try require((1..<1000).contains(build) && field("maximumSystemVersion") == "15.99.99", "Invalid Classic build or OS range")
        if universal { try require(field("hardwareRequirements") == nil, "Classic must be available to Intel") }
    } else if minimum >= 26 {
        try require(build >= 1000 && field("maximumSystemVersion") == nil, "Invalid modern build or OS range")
        if build >= 1402 { try require(field("hardwareRequirements") == "arm64", "Modern release is missing the arm64 requirement") }
    } else {
        try require(minimum == 15 && build < 32, "Unexpected release platform")
    }
    let file = universal ? "HeyBudsClassic-universal.dmg" : "HeyBuds-arm64.dmg"
    var tags = ["v" + version, "v" + version + "-build" + String(build)]
    // The original classic build 31 archive was moved to this GitHub release.
    if version == "0.6.8", build == 31, minimum == 13, maximum == 15 {
        tags.append("0.6.9")
    }
    if universal {
        tags = ["classic-v" + version, "classic-v" + version + "-build" + String(build)]
        if let shared = items.first(where: { other in
            guard let os = other.elements(forLocalName: "minimumSystemVersion", uri: "http://www.andymatuschak.org/xml-namespaces/sparkle").first?.stringValue else { return false }
            return (Int(os.split(separator: ".").first ?? "") ?? 0) >= 26
        }), let link = shared.elements(forName: "link").first?.stringValue,
           let tag = link.split(separator: "/").last { tags.append(String(tag)) }
        // Classic can remain on its original shared release after the main app updates.
        if version == "1.0" && build == 32 { tags.append("v2.0") }
    }
    // Only the pre-transfer builds may use the original owner in signed metadata.
    let legacy = classic ? build < 32 : build < 2000
    let owner = legacy ? "abaichuan1017" : "HeySound"
    let releases = "https://github.com/" + owner + "/HeyBuds/releases/"
    let validURL = tags.contains { tag in
        item.elements(forName: "link").first?.stringValue == releases + "tag/" + tag &&
            enclosure.attribute(forName: "url")?.stringValue == releases + "download/" + tag + "/" + file
    }
    try require(validURL, "Unexpected release or download URL")
    let size = Int(enclosure.attribute(forName: "length")?.stringValue ?? "") ?? 0
    let signature = Data(base64Encoded: enclosure.attribute(forName: "sparkle:edSignature")?.stringValue ?? "") ?? Data()
    try require(size > 0 && signature.count == 64, "Invalid archive metadata")
    if arguments[2] != "-", arguments.count == 5 ? arguments[4] == version || arguments[4] == "build:" + String(build) : items.count == 1 {
        archiveVersions.append(version)
        let archive = try Data(contentsOf: URL(fileURLWithPath: arguments[2]))
        try require(size == archive.count && key.isValidSignature(signature, for: archive), "Archive size or signature mismatch")
        verifiedArchive = true
    }
}
try require(arguments[2] == "-" || (verifiedArchive && archiveVersions.count == 1), "Specify the matching version or build when verifying an archive")
print("Signed update feed" + (arguments[2] == "-" ? "" : " and archive") + " verified.")

} catch {
    fputs("Update verification failed: \(error.localizedDescription)\n",stderr)
    exit(1)
}
