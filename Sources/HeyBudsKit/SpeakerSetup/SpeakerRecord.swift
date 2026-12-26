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

    static func history(in directory: URL = folder) -> [Self] {
        guard let data = try? Data(contentsOf: file(directory)), data.count < 65536,
              let records = try? JSONDecoder().decode([Self].self, from: data) else { return [] }
        return Array(records.filter(\.valid).prefix(20))
    }

    func save(in directory: URL = folder) throws {
        guard valid else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let entries = [self] + Self.history(in: directory).prefix(19)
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
