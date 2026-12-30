import Darwin
import Foundation

/// Reads one kind of log line. One per file pass; what it must remember
/// between passes is its `context`.
protocol UsageLineDecoder {
    mutating func decode(_ line: Data) -> ReplyLineDecoder.Result
    /// Handed back to the next pass that carries on in the same file.
    var context: String? { get }
}

/// Whose logs a scanner counts: which files they are and how a line reads.
enum UsageLogFormat: Sendable {
    case claudeCode, codex

    func decoder(context: String?) -> any UsageLineDecoder {
        switch self {
        case .claudeCode: ReplyLineDecoder()
        case .codex: CodexLineDecoder(context: context)
        }
    }

    /// The log files under a folder, by their path in it.
    struct Listing {
        var files: [String] = []
        /// Folders that could not be listed: what is in them is unknown, not gone.
        var unlisted = 0
    }

    /// Regular files only, listed through the open folder; links are skipped,
    /// never followed.
    func logFiles(in folder: Int32) throws -> Listing {
        switch self {
        case .claudeCode:
            return try Self.regularFiles(in: folder, under: "") { $0.hasSuffix(".jsonl") }
        case .codex:
            // Codex's folder also holds its login and settings: only the two
            // session folders are listed, and only rollout logs opened.
            return try Self.codexFolders.reduce(into: Listing()) { listing, name in
                let found = try Self.regularFiles(in: folder, under: name) { name in
                    name.hasPrefix("rollout-") && (name.hasSuffix(".jsonl") || name.hasSuffix(".jsonl.zst"))
                }
                listing.files += found.files
                listing.unlisted += found.unlisted
            }
        }
    }

    static let codexFolders = ["sessions", "archived_sessions"]

    /// `include` is asked about a file's name. A folder that is not there
    /// holds nothing.
    private static func regularFiles(in folder: Int32, under start: String, where include: (String) -> Bool) throws -> Listing {
        var listing = Listing()
        var waiting = [start]
        while let path = waiting.popLast() {
            let fd = openat(folder, path.isEmpty ? "." : path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY)
            guard fd >= 0, let stream = fdopendir(fd) else {
                if errno != ENOENT { listing.unlisted += 1 }
                if fd >= 0 { close(fd) }
                continue
            }
            defer { closedir(stream) }
            while true {
                try Task.checkCancellation()
                errno = 0
                guard let entry = readdir(stream) else {
                    if errno != 0 { listing.unlisted += 1 }
                    break
                }
                let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                    pointer.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
                }
                guard name != ".", name != ".." else { continue }
                var type = entry.pointee.d_type
                if type == DT_UNKNOWN {
                    var info = stat()
                    guard fstatat(dirfd(stream), name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                        if errno != ENOENT { listing.unlisted += 1 }
                        continue
                    }
                    type = switch info.st_mode & S_IFMT {
                    case S_IFDIR: UInt8(DT_DIR)
                    case S_IFREG: UInt8(DT_REG)
                    default: UInt8(DT_LNK)
                    }
                }
                let child = path.isEmpty ? name : path + "/" + name
                if type == DT_DIR { waiting.append(child) } else if type == DT_REG, include(name) { listing.files.append(child) }
            }
        }
        listing.files.sort()
        return listing
    }
}

/// A folder of logs as it was when it was granted: where it really is, with no
/// link on the way, and which folder it is.
struct LogFolder: Sendable {
    /// The path holds another folder now: access has to be granted again.
    struct Replaced: Error {}

    let path: String
    private let device: dev_t
    private let inode: ino_t

    init?(_ url: URL) {
        let fd = Darwin.open(url.path(percentEncoded: false), O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var held = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var info = stat()
        guard fcntl(fd, F_GETPATH, &held) == 0, fstat(fd, &info) == 0 else { return nil }
        path = String(decoding: held.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        device = info.st_dev
        inode = info.st_ino
    }

    /// The folder itself, for the caller to close.
    func open() throws -> Int32 {
        let fd = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY)
        guard fd >= 0 else {
            if errno == ELOOP { throw Replaced() }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_dev == device, info.st_ino == inode else {
            close(fd)
            throw Replaced()
        }
        return fd
    }
}

extension ReplyLineDecoder: UsageLineDecoder {
    var context: String? { nil }
}
