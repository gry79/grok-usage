import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

private func posixOpen(_ path: UnsafePointer<CChar>, _ flags: Int32, _ mode: mode_t) -> Int32 {
    open(path, flags, mode)
}

private func posixWrite(_ fd: Int32, _ buffer: UnsafeRawPointer, _ count: Int) -> Int {
    write(fd, buffer, count)
}

private func posixClose(_ fd: Int32) -> Int32 {
    close(fd)
}

private func posixChmod(_ path: UnsafePointer<CChar>, _ mode: mode_t) -> Int32 {
    chmod(path, mode)
}

private func posixMkdir(_ path: UnsafePointer<CChar>, _ mode: mode_t) -> Int32 {
    mkdir(path, mode)
}

private func posixRename(_ from: UnsafePointer<CChar>, _ to: UnsafePointer<CChar>) -> Int32 {
    rename(from, to)
}

private func posixUnlink(_ path: UnsafePointer<CChar>) -> Int32 {
    unlink(path)
}

private func posixLstat(_ path: UnsafePointer<CChar>, _ info: UnsafeMutablePointer<stat>) -> Int32 {
    lstat(path, info)
}

private func posixFsync(_ fd: Int32) -> Int32 {
    fsync(fd)
}

public enum SecureFileError: Error, Equatable {
    case posix(Int32)
    case symlinkRefused(String)
    case notADirectory(String)
    /// The Grok CLI credential file. This app must never read or write it.
    case forbiddenGrokCLIAuth(String)
}

/// Private on-disk files for `~/.grok-usage`.
///
/// The directory is `0700` and every file is `0600`. Permissions are applied
/// on create and again after every write, because a process umask can loosen
/// a mode requested at `open`. `~/.grok/auth.json` is refused even if a caller
/// points a store at it.
public enum SecureFile {
    public static let directoryMode: UInt16 = 0o700
    public static let fileMode: UInt16 = 0o600

    public static func isGrokCLIAuthFile(_ url: URL) -> Bool {
        let standardized = url.standardizedFileURL
        let name = standardized.lastPathComponent
        let parent = standardized.deletingLastPathComponent().lastPathComponent
        return name.caseInsensitiveCompare("auth.json") == .orderedSame
            && parent.caseInsensitiveCompare(".grok") == .orderedSame
    }

    public static func rejectGrokCLIAuth(_ url: URL) throws {
        if isGrokCLIAuthFile(url) {
            throw SecureFileError.forbiddenGrokCLIAuth(url.path)
        }
    }

    public static func ensureDirectory(_ url: URL) throws {
        try rejectGrokCLIAuth(url)
        let path = url.path
        var info = stat()
        if posixLstat(path, &info) == 0 {
            let kind = info.st_mode & S_IFMT
            if kind == S_IFLNK {
                throw SecureFileError.symlinkRefused(path)
            }
            if kind != S_IFDIR {
                throw SecureFileError.notADirectory(path)
            }
        } else {
            let parent = url.deletingLastPathComponent()
            if parent.path != path {
                var parentInfo = stat()
                if posixLstat(parent.path, &parentInfo) != 0 {
                    try ensureDirectory(parent)
                }
            }
            if posixMkdir(path, mode_t(directoryMode)) != 0 {
                throw SecureFileError.posix(errno)
            }
        }
        if posixChmod(path, mode_t(directoryMode)) != 0 {
            throw SecureFileError.posix(errno)
        }
    }

    public static func write(_ data: Data, to url: URL) throws {
        try rejectGrokCLIAuth(url)
        let directory = url.deletingLastPathComponent()
        try ensureDirectory(directory)
        try rejectSymlinkIfPresent(url)

        let temporary = directory.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let fd = posixOpen(temporary.path, O_CREAT | O_WRONLY | O_TRUNC | O_EXCL, mode_t(fileMode))
        if fd < 0 {
            throw SecureFileError.posix(errno)
        }
        var closed = false
        do {
            try writeAll(fd, data)
            if posixFsync(fd) != 0 {
                throw SecureFileError.posix(errno)
            }
            if posixClose(fd) != 0 {
                closed = true
                throw SecureFileError.posix(errno)
            }
            closed = true
        } catch {
            if !closed {
                _ = posixClose(fd)
            }
            _ = posixUnlink(temporary.path)
            throw error
        }
        if posixChmod(temporary.path, mode_t(fileMode)) != 0 {
            _ = posixUnlink(temporary.path)
            throw SecureFileError.posix(errno)
        }
        if posixRename(temporary.path, url.path) != 0 {
            let code = errno
            _ = posixUnlink(temporary.path)
            throw SecureFileError.posix(code)
        }
        if posixChmod(url.path, mode_t(fileMode)) != 0 {
            throw SecureFileError.posix(errno)
        }
        if posixChmod(directory.path, mode_t(directoryMode)) != 0 {
            throw SecureFileError.posix(errno)
        }
    }

    /// Appends bytes. Creates the file as mode 0600 when it is missing.
    public static func append(_ data: Data, to url: URL) throws {
        try rejectGrokCLIAuth(url)
        let directory = url.deletingLastPathComponent()
        try ensureDirectory(directory)
        try rejectSymlinkIfPresent(url)
        let fd = posixOpen(url.path, O_CREAT | O_WRONLY | O_APPEND, mode_t(fileMode))
        if fd < 0 {
            throw SecureFileError.posix(errno)
        }
        do {
            try writeAll(fd, data)
            if posixFsync(fd) != 0 {
                throw SecureFileError.posix(errno)
            }
            if posixClose(fd) != 0 {
                throw SecureFileError.posix(errno)
            }
        } catch {
            _ = posixClose(fd)
            throw error
        }
        if posixChmod(url.path, mode_t(fileMode)) != 0 {
            throw SecureFileError.posix(errno)
        }
    }

    public static func read(_ url: URL) throws -> Data {
        try rejectGrokCLIAuth(url)
        try rejectSymlinkIfPresent(url)
        return try Data(contentsOf: url)
    }

    public static func remove(_ url: URL) throws {
        try rejectGrokCLIAuth(url)
        try rejectSymlinkIfPresent(url)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Tighten an existing regular file. Missing files are left missing.
    /// `true` when a regular file is at `url`. A symlink throws.
    /// A missing path returns `false`.
    public static func regularFileExists(_ url: URL) throws -> Bool {
        try rejectGrokCLIAuth(url)
        var info = stat()
        if posixLstat(url.path, &info) != 0 {
            return false
        }
        let kind = info.st_mode & S_IFMT
        if kind == S_IFLNK {
            throw SecureFileError.symlinkRefused(url.path)
        }
        return kind == S_IFREG
    }

    public static func enforceFileMode(_ url: URL) throws {
        try rejectGrokCLIAuth(url)
        var info = stat()
        if posixLstat(url.path, &info) != 0 {
            return
        }
        let kind = info.st_mode & S_IFMT
        if kind == S_IFLNK {
            throw SecureFileError.symlinkRefused(url.path)
        }
        if kind == S_IFREG && posixChmod(url.path, mode_t(fileMode)) != 0 {
            throw SecureFileError.posix(errno)
        }
    }

    private static func rejectSymlinkIfPresent(_ url: URL) throws {
        var info = stat()
        if posixLstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK {
            throw SecureFileError.symlinkRefused(url.path)
        }
    }

    private static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                let written = posixWrite(fd, base.advanced(by: offset), buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw SecureFileError.posix(errno)
                }
                offset += written
            }
        }
    }
}
