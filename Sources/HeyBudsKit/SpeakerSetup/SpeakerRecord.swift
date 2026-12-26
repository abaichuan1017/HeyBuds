import Foundation

// Shared with HeySound Helper. Records describe past checks only. They never
// authorize commands or bind a Bluetooth name to a Core Audio output.
enum CheckedSpeaker: String, Codable {
    case audio = "Generic Bluetooth Speaker"
    case m60 = "EDIFIER M60"
    case m90 = "EDIFIER M90"
    case lumina = "Klipsch ProMedia Lumina 2.1"

    var features: [String] {
        switch self {
        case .audio: ["volume"]
        case .m60, .lumina: ["lighting", "input"]
        case .m90: ["input"]
        }
    }
}

struct SpeakerRecord: Codable, Equatable {
    let model: CheckedSpeaker
    let results: [String: String]
    let checked: Date

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HeySpeaker", isDirectory: true)
    }

    var valid: Bool {
        let allowed = ["passed", "failed", "skipped", "stopped", "restoreFailed"]
        return results["connection"] != nil &&
            (results["connection"] == "passed" || results.count == 1) &&
            results.allSatisfy { key, value in
                (key == "connection" || model.features.contains(key)) && allowed.contains(value)
            }
    }

    private static func file(_ directory: URL) -> URL {
        directory.appendingPathComponent("speaker-v1.json")
    }

    // A reader can still show intact entries. A writer must preserve an
    // unreadable or newer file in full, never replace it with one fresh row.
    private static func records(in directory: URL, appending: Bool) throws -> [Self] {
        let url = file(directory)
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return []
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue < 65536
        else { throw CocoaError(.fileReadCorruptFile) }
        let data = try Data(contentsOf: url)
        guard data.count < 65536, let entries = try JSONSerialization.jsonObject(with: data) as? [Any],
              !appending || entries.count <= 20 else { throw CocoaError(.fileReadCorruptFile) }
        let decoder = JSONDecoder()
        var records: [Self] = []
        for entry in entries {
            guard let fields = entry as? [String: Any], !appending || fields.count == 3,
                  let bytes = try? JSONSerialization.data(withJSONObject: fields),
                  let record = try? decoder.decode(Self.self, from: bytes), record.valid else {
                if appending { throw CocoaError(.fileReadCorruptFile) }
                continue
            }
            records.append(record)
            if records.count == 20 { break }
        }
        return records
    }

    static func history(in directory: URL = folder) -> [Self] {
        (try? records(in: directory, appending: false)) ?? []
    }

    func save(in directory: URL = folder) throws {
        guard valid else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let previous = try Self.records(in: directory, appending: true)
        let entries = [self] + previous.prefix(19)
        try JSONEncoder().encode(entries).write(to: Self.file(directory), options: .atomic)
    }
}

final class SpeakerLease {
    private let descriptor: Int32

    init?(in directory: URL = SpeakerRecord.folder) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        let fd = open(directory.appendingPathComponent("control.lock").path,
                      O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return nil }
        descriptor = fd
    }

    deinit { close(descriptor) }
}
