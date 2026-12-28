import Foundation

/// What a project's files held when Tailor last read or wrote them. The files on disk are what counts:
/// comparing them with this tells changes made by another app (an editor, `git checkout`) from
/// Tailor's own saves, whose file system events arrive a moment later.
public struct DiskState: Equatable, Sendable {
    /// Contents by path relative to the project folder; a file that didn't exist has none.
    public private(set) var files: [String: Data] = [:]

    public init() {}

    /// Records what a file holds, nil when it doesn't exist.
    public mutating func record(_ path: String, _ data: Data?) {
        files[path] = data
    }

    /// Reads a file of `folder` and records it; nil when it doesn't exist.
    public mutating func read(_ path: String, in folder: URL) throws -> Data? {
        let data = try Self.contents(of: path, in: folder)
        record(path, data)
        return data
    }

    /// The paths among `paths` whose files hold something else than recorded: changed, created or removed
    /// since. A file that can't be read counts as changed.
    public func changed(_ paths: some Sequence<String>, in folder: URL) -> Set<String> {
        Set(paths.filter { path in
            do {
                return try Self.contents(of: path, in: folder) != files[path]
            } catch {
                return true
            }
        })
    }

    public static func contents(of path: String, in folder: URL) throws -> Data? {
        let file = folder.appendingPathComponent(path)
        return exists(path, in: folder) ? try Data(contentsOf: file) : nil
    }

    private static func exists(_ path: String, in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path)
    }
}

/// Which changed files matter, for watching a project folder and its git repository.
public enum WatchedPath {
    /// Whether a file in the project folder, by path relative to it, may change what Typst renders: any
    /// file but hidden ones (`.git`, `.DS_Store`, editors' swap files), editors' backups (`cv.typ~`),
    /// Tailor's own previews in `cache/`, and the files macOS writes to before putting them in place
    /// (`cv.pdf.sb-6930a8c8-74RMlX`), after which the file itself is reported. Counting the last two would
    /// render again after every render.
    public static func affectsRendering(_ relativePath: String) -> Bool {
        let components = relativePath.split(separator: "/")
        guard let last = components.last else { return false }
        return !components.contains { $0.hasPrefix(".") } && !last.hasSuffix("~")
            && components[0] != PreviewCache.folderName
            && last.range(of: #"\.sb-[0-9a-f]+-[0-9A-Za-z]+$"#, options: .regularExpression) == nil
    }

    /// Whether a file in a git directory (`.git`), by path relative to it, tells that versions changed: a
    /// commit, checkout, pull or fetch. The index and objects are left out; `git status` touches the index.
    public static func isGitState(_ relativePath: String) -> Bool {
        guard !relativePath.hasSuffix(".lock") else { return false }
        return ["HEAD", "ORIG_HEAD", "FETCH_HEAD", "packed-refs"].contains(relativePath)
            || relativePath.hasPrefix("refs/") || relativePath.hasPrefix("logs/")
    }
}
