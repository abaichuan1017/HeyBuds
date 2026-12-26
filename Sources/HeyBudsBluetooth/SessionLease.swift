// SPDX-License-Identifier: GPL-3.0-or-later
import Darwin
import Foundation

/// The OS releases the lock on process exit. Never unlink a lock in use.
package final class SessionLease {
    package static let directory = URL.applicationSupportDirectory.appending(path: "HeyBuds", directoryHint: .isDirectory)
    package enum Kind: String { case controller, setup, application, helper }
    package enum Status: Equatable { case free, held(pid_t?), unavailable }
    private let descriptor: Int32

    private static func openFile(_ kind: Kind, in directory: URL) -> Int32? {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        let fd = Darwin.open(directory.appending(path: kind.rawValue + ".lock").path,
                             O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { return nil }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG,
              metadata.st_uid == getuid(), metadata.st_nlink == 1 else {
            Darwin.close(fd); return nil
        }
        return fd
    }

    package init?(_ kind: Kind, directory: URL = SessionLease.directory) {
        guard let fd = Self.openFile(kind, in: directory) else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { Darwin.close(fd); return nil }
        if kind == .application || kind == .helper {
            // Only the PID of a process holding a live lock counts. The app
            // at its installation path might already have been replaced.
            var pid = getpid()
            guard pwrite(fd, &pid, MemoryLayout<pid_t>.size, 0) == MemoryLayout<pid_t>.size else {
                Darwin.close(fd); return nil
            }
        }
        descriptor = fd
    }

    package static func status(_ kind: Kind, directory: URL = SessionLease.directory) -> Status {
        guard let fd = openFile(kind, in: directory) else { return .unavailable }
        defer { Darwin.close(fd) }
        if flock(fd, LOCK_SH | LOCK_NB) == 0 { return .free }
        guard errno == EWOULDBLOCK else { return .unavailable }
        var owner: pid_t = 0
        let known = pread(fd, &owner, MemoryLayout<pid_t>.size, 0) == MemoryLayout<pid_t>.size && owner > 0
        return .held(known ? owner : nil)
    }

    deinit { Darwin.close(descriptor) }
}
