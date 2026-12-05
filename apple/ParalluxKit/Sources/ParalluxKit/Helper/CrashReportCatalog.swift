import Darwin
import Foundation

/// The crash reports libbox archives in `<working>/crash_reports`
/// (experimental/libbox/log.go), read by the root helper for the app.
public enum CrashReportCatalog {
    /// Why 50: a settings list, not an archive browser; older ones stay on disk.
    public static let maxListed = 50
    /// Why 256 KiB: a Go panic with all goroutines is tens of KiB; the cap
    /// keeps one XPC reply small. Assumed value.
    public static let maxReadBytes = 256 << 10

    public struct Entry: Codable, Equatable, Sendable {
        public var name: String
        public var size: Int64
        public var modified: Date
        public init(name: String, size: Int64, modified: Date) {
            self.name = name
            self.size = size
            self.modified = modified
        }
    }

    public struct Report: Codable, Equatable, Sendable {
        public var name: String
        public var text: String
        public var truncated: Bool
        public init(name: String, text: String, truncated: Bool) {
            self.name = name
            self.text = text
            self.truncated = truncated
        }
    }

    public enum Failure: Error, Equatable {
        case invalidName
        case notFound
    }

    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    private static let fileFlags = O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC

    private static func valid(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\0")
    }

    /// The caller supplies one opaque report name, never a path. Pin the
    /// directory and leaf by fd so a rename cannot redirect a privileged read.
    /// A libbox archive also contains metadata and possibly a configuration:
    /// the *only* file we read from it is the regular file go.log.
    private static func withLog<T>(_ name: String, in root: Int32, _ body: (Int32, stat) throws -> T) rethrows -> T? {
        var info = stat()
        guard valid(name), fstatat(root, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        let fd: Int32
        switch info.st_mode & S_IFMT {
        case S_IFDIR:
            let archive = openat(root, name, directoryFlags)
            guard archive >= 0 else { return nil }
            defer { close(archive) }
            fd = openat(archive, "go.log", fileFlags)
        case S_IFREG where name.hasSuffix(".log"):
            fd = openat(root, name, fileFlags)
        default:
            return nil
        }
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return try body(fd, info)
    }

    /// Newest log first. Retain at most the list limit even on a long-used Mac.
    public static func list(in directory: URL, limit: Int = maxListed) -> [Entry] {
        let cap = min(maxListed, limit)
        guard cap > 0 else { return [] }
        let root = open(directory.path, directoryFlags)
        guard root >= 0 else { return [] }
        defer { close(root) }
        guard let names = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [],
                                                        options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) else { return [] }
        var entries: [Entry] = []
        for case let url as URL in names {
            let name = url.lastPathComponent
            guard let entry = withLog(name, in: root, { _, info in
                let time = info.st_mtimespec
                return Entry(name: name, size: info.st_size,
                             modified: Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9))
            }) else { continue }
            let index = entries.firstIndex { entry.modified != $0.modified ? entry.modified > $0.modified : name < $0.name } ?? entries.count
            guard index < cap else { continue }
            if entries.count == cap { entries.removeLast() }
            entries.insert(entry, at: index)
        }
        return entries
    }

    public static func read(_ name: String, in directory: URL, limit: Int = maxReadBytes) throws -> Report {
        guard valid(name) else { throw Failure.invalidName }
        let root = open(directory.path, directoryFlags)
        guard root >= 0 else { throw Failure.notFound }
        defer { close(root) }
        let cap = max(0, min(limit, maxReadBytes))
        guard let report = try withLog(name, in: root, { fd, _ in
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            let bytes = try file.read(upToCount: cap + 1) ?? Data()
            return Report(name: name, text: String(decoding: bytes.prefix(cap), as: UTF8.self), truncated: bytes.count > cap)
        }) else { throw Failure.notFound }
        return report
    }
}
