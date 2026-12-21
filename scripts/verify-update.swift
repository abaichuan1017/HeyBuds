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
var versions = Set<String>()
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
    try require(versions.insert(version).inserted && builds.insert(build).inserted && minimum <= maximum, "Invalid release identity or system range")
    var tags = ["v" + version, "v" + version + "-build" + String(build)]
    // The original classic build 31 archive was moved to this GitHub release.
    if version == "0.6.8", build == 31, minimum == 13, maximum == 15 {
        tags.append("0.6.9")
    }
    let validURL = tags.contains { tag in
        item.elements(forName: "link").first?.stringValue == "https://github.com/abaichuan1017/HeyBuds/releases/tag/" + tag &&
            enclosure.attribute(forName: "url")?.stringValue == "https://github.com/abaichuan1017/HeyBuds/releases/download/" + tag + "/HeyBuds-arm64.dmg"
    }
    try require(validURL, "Unexpected release or download URL")
    let size = Int(enclosure.attribute(forName: "length")?.stringValue ?? "") ?? 0
    let signature = Data(base64Encoded: enclosure.attribute(forName: "sparkle:edSignature")?.stringValue ?? "") ?? Data()
    try require(size > 0 && signature.count == 64, "Invalid archive metadata")
    if arguments[2] != "-", arguments.count == 5 ? arguments[4] == version : items.count == 1 {
        let archive = try Data(contentsOf: URL(fileURLWithPath: arguments[2]))
        try require(size == archive.count && key.isValidSignature(signature, for: archive), "Archive size or signature mismatch")
        verifiedArchive = true
    }
}
try require(arguments[2] == "-" || verifiedArchive, "Specify the matching version when verifying an archive")
print("Signed update feed" + (arguments[2] == "-" ? "" : " and archive") + " verified.")

} catch {
    fputs("Update verification failed: \(error.localizedDescription)\n",stderr)
    exit(1)
}
