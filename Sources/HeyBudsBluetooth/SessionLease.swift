// SPDX-License-Identifier: GPL-3.0-or-later
import Darwin
import Foundation

/// A process exit releases the lock, even without an orderly app termination.
/// Keep the inode in place so a second process can never lock a replacement.
package final class SessionLease {
    package static let directory = URL.applicationSupportDirectory.appending(path: "HeyBuds", directoryHint: .isDirectory)
    package enum Kind: String { case controller, setup }
    private let descriptor: Int32

    package init?(_ kind: Kind, directory: URL = SessionLease.directory) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        let fd = Darwin.open(directory.appending(path: kind.rawValue + ".lock").path,
                             O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { Darwin.close(fd); return nil }
        descriptor = fd
    }
    deinit { Darwin.close(descriptor) }
}
