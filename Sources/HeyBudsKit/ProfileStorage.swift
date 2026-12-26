// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation

/// One writer (the active Helper), atomic snapshots for the menu bar app.
/// Read existing 1.4 development preferences until the first shared save.
/// An empty snapshot after removal prevents old preferences from resurfacing.
@MainActor @Observable final class ProfileStorage<Value: Codable & Equatable> {
    private let defaults: UserDefaults
    private let name: String
    private let file: URL?
    private(set) var records: [String: Value] = [:]
    private let limit = 2 * 1024 * 1024

    init(_ name: String, defaults: UserDefaults, directory: URL?) {
        self.name = name
        self.defaults = defaults
        file = directory?.appending(path: name + ".plist")
        reload()
    }

    private func read() throws -> [String: Value] {
        guard let file, FileManager.default.fileExists(atPath: file.path) else {
            return defaults.dictionary(forKey: name) as? [String: Value] ?? [:]
        }
        let size = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard size.isRegularFile == true, size.isSymbolicLink == false, let bytes = size.fileSize, bytes <= limit
        else { throw CocoaError(.fileReadCorruptFile) }
        return try PropertyListDecoder().decode([String: Value].self, from: Data(contentsOf: file))
    }

    @discardableResult func reload() -> Bool {
        let latest = (try? read()) ?? [:]
        guard latest != records else { return false }
        records = latest
        return true
    }

    func save(_ value: Value?, for key: String) throws {
        // Don't overwrite a damaged file or erase records saved by another instance.
        var latest = try read()
        latest[key] = value
        if let file {
            let data = try PropertyListEncoder().encode(latest)
            guard data.count <= limit else { throw CocoaError(.fileWriteOutOfSpace) }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try data.write(to: file, options: .atomic)
        } else {
            defaults.set(latest, forKey: name)
        }
        records = latest
    }
}
