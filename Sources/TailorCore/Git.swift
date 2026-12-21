import Foundation

/// A version of the project: a git commit that changed something in the project folder.
public struct Version: Hashable, Sendable, Identifiable {
    public var hash: String
    public var author: String
    public var date: Date
    public var subject: String

    public var id: String { hash }
    public var shortHash: String { String(hash.prefix(7)) }
}

/// A file of the project folder changed since the last commit, with the lines it gained and lost;
/// no line counts for binary files.
public struct FileChange: Hashable, Sendable {
    public enum Kind: Sendable { case added, modified, deleted }

    /// The file's path in the project folder.
    public var path: String
    public var kind: Kind
    public var added: Int?
    public var removed: Int?

    public init(path: String, kind: Kind, added: Int? = nil, removed: Int? = nil) {
        self.path = path
        self.kind = kind
        self.added = added
        self.removed = removed
    }
}

/// The git repository the project folder is in. Every command is limited to the project folder, so
/// a project can share its repository with other files.
public struct Git: Sendable {
    public var tool: Tool
    public var folder: URL

    public init(tool: Tool, folder: URL) {
        self.tool = tool
        self.folder = folder
    }

    public static let installHint = "Install it with Homebrew (brew install git) or the Xcode command line tools."

    @discardableResult
    private func git(_ args: [String]) async throws -> String {
        try await tool.output(args, in: folder)
    }

    /// Runs a command that talks to the remote. There is no terminal to type a password in, so git
    /// fails instead of waiting for one; credentials come from a helper such as the macOS keychain.
    @discardableResult
    private func remote(_ args: [String]) async throws -> String {
        try await tool.output(args, in: folder, environment: ["GIT_TERMINAL_PROMPT": "0"])
    }

    /// The project folder's path inside its repository ("" at the top, "cv/" in a subfolder), or nil
    /// when it isn't in a repository.
    public func prefix() async -> String? {
        try? await git(["rev-parse", "--show-prefix"]).trimmingCharacters(in: .newlines)
    }

    /// The repository's git directories, where commits, checkouts and fetches change files: its own
    /// (`.git`) and, for a linked worktree, the one it shares with the main checkout. Empty when the
    /// project folder isn't in a repository.
    public func directories() async -> [URL] {
        guard let output = try? await git(["rev-parse", "--absolute-git-dir", "--git-common-dir"]) else { return [] }
        let paths = output.split(separator: "\n").map {
            URL(fileURLWithPath: String($0), relativeTo: folder).standardizedFileURL.resolvingSymlinksInPath().path
        }
        return paths.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    public func initRepository() async throws {
        try await git(["init", "-q"])
    }

    /// Files in the project folder that changed since the last commit.
    public func changedFiles() async throws -> [String] {
        try await git(["status", "--porcelain", "--untracked-files=all", "--", "."])
            .split(separator: "\n").map { String($0.dropFirst(3)) }
    }

    /// What changed in the project folder's files since the last commit, by file, with line counts.
    /// `prefix` is the folder's path in the repository, as `prefix()` gives it.
    public func fileChanges(prefix: String) async throws -> [FileChange] {
        // -z: paths as they are, also with spaces or umlauts; both lists are by path in the repository.
        let status = try await git(["status", "--porcelain", "-z", "--no-renames", "--untracked-files=all", "--", "."])
        // Fails before the first commit, when every file is new.
        let numstat = (try? await git(["diff", "--numstat", "-z", "--no-renames", "HEAD", "--", "."])) ?? ""
        var lines: [String: (Int?, Int?)] = [:]
        for entry in numstat.split(separator: "\0") {
            let parts = entry.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            if parts.count == 3 { lines[parts[2]] = (Int(parts[0]), Int(parts[1])) }
        }
        return status.split(separator: "\0").compactMap { entry in
            guard entry.count > 3 else { return nil }
            let code = entry.prefix(2), repoPath = String(entry.dropFirst(3))
            let path = repoPath.hasPrefix(prefix) ? String(repoPath.dropFirst(prefix.count)) : repoPath
            if code.contains("D") { return FileChange(path: path, kind: .deleted, removed: lines[repoPath]?.1) }
            if code == "??" || code.first == "A" {
                // Not in the last commit: all its lines are new. Untracked files aren't in the diff.
                let count = lines[repoPath]?.0 ?? Self.lineCount(folder.appendingPathComponent(path))
                return FileChange(path: path, kind: .added, added: count, removed: count.map { _ in 0 })
            }
            return FileChange(path: path, kind: .modified, added: lines[repoPath]?.0, removed: lines[repoPath]?.1)
        }
    }

    /// The lines of a text file, as git counts them; nil for a binary or large file.
    private static func lineCount(_ url: URL) -> Int? {
        guard let data = try? Data(contentsOf: url), data.count < 5_000_000, !data.contains(0) else { return nil }
        guard let last = data.last else { return 0 }
        return data.reduce(0) { $1 == UInt8(ascii: "\n") ? $0 + 1 : $0 } + (last == UInt8(ascii: "\n") ? 0 : 1)
    }

    /// The commits that changed something in `paths` (the project folder by default), newest first.
    public func log(limit: Int = 500, paths: [String] = ["."]) async throws -> [Version] {
        try await git(["log", "-n", String(limit), "--format=%H%x1f%an%x1f%at%x1f%s", "--"] + paths)
            .split(separator: "\n").compactMap { line in
                let parts = line.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 4, let time = TimeInterval(parts[2]) else { return nil }
                return Version(hash: parts[0], author: parts[1], date: Date(timeIntervalSince1970: time), subject: parts[3])
            }
    }

    /// Commits everything that changed in the project folder. Returns false when nothing changed.
    @discardableResult
    public func commit(_ message: String) async throws -> Bool {
        try await git(["add", "-A", "--", "."])
        guard !(try await changedFiles()).isEmpty else { return false }
        try await git(["commit", "-q", "-m", message, "--", "."])
        return true
    }

    /// The remote branch, e.g. "origin/main", or nil without one.
    public func upstream() async -> String? {
        (try? await git(["rev-parse", "--abbrev-ref", "@{upstream}"]))?.trimmingCharacters(in: .newlines)
    }

    /// Commits not pushed yet, or nil without an upstream.
    public func unpushed() async -> Int? {
        (try? await git(["rev-list", "--count", "@{upstream}..HEAD"])).flatMap { Int($0.trimmingCharacters(in: .newlines)) }
    }

    /// Commits on the remote branch not pulled yet, as of the last fetch, or nil without an upstream.
    public func unpulled() async -> Int? {
        (try? await git(["rev-list", "--count", "HEAD..@{upstream}"])).flatMap { Int($0.trimmingCharacters(in: .newlines)) }
    }

    /// The URL of the remote that pulls and pushes go to, as configured (e.g. "git@github.com:me/cv.git"),
    /// or nil without a remote.
    public func remoteURL() async -> String? {
        // The upstream's remote ("origin" of "origin/main"), else the first one there is.
        var remote = await upstream()?.split(separator: "/").first.map(String.init)
        if remote == nil { remote = (try? await git(["remote"]))?.split(separator: "\n").first.map(String.init) }
        guard let remote,
              let url = try? await git(["remote", "get-url", remote]).trimmingCharacters(in: .whitespacesAndNewlines),
              !url.isEmpty else { return nil }
        return url
    }

    /// The web page of a remote repository, for opening in a browser: "git@github.com:me/cv.git" and
    /// "ssh://git@github.com/me/cv.git" become https://github.com/me/cv. Nil for a remote that has none,
    /// such as a folder.
    public static func webURL(remote: String) -> URL? {
        let remote = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        var components = URLComponents()
        components.scheme = "https"
        var path: String
        if remote.contains("://") {
            guard let url = URLComponents(string: remote), let host = url.host, !host.isEmpty,
                  let scheme = url.scheme?.lowercased(), ["http", "https", "ssh", "git", "git+ssh", "ssh+git"].contains(scheme)
            else { return nil }
            components.host = host
            // A web server's port is the page's too; an ssh or git port isn't.
            if scheme == "http" || scheme == "https" {
                components.scheme = scheme
                components.port = url.port
            }
            path = url.path
        } else {
            // scp-like: [user@]host:path
            guard let colon = remote.firstIndex(of: ":"), !remote.hasPrefix("/") else { return nil }
            let host = remote[..<colon].split(separator: "@").last.map(String.init) ?? ""
            guard host.count > 1, !host.contains("/") else { return nil }
            components.host = host
            path = String(remote[remote.index(after: colon)...])
        }
        path = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.hasSuffix(".git") { path.removeLast(4) }
        guard !path.isEmpty else { return nil }
        components.path = "/" + path
        return components.url
    }

    public func push() async throws {
        try await remote(["push", "-q"])
    }

    /// Gets the remote branch's new commits without changing any files, so `unpulled` is up to date.
    public func fetch() async throws {
        try await remote(["fetch", "-q"])
    }

    /// Brings in the remote branch's new commits. Commits not pushed yet are put on top of them, and
    /// uncommitted changes are kept. If that conflicts, everything is left as it was before.
    public func pull() async throws {
        do {
            try await remote(["pull", "-q", "--rebase", "--autostash"])
        } catch {
            // A conflict stops the rebase halfway; aborting puts back the commits and changes.
            if await isRebasing {
                try? await git(["rebase", "--abort"])
                throw Tool.Failure(description: "The remote's versions conflict with yours, so nothing was pulled. Pull with a git client or in the terminal to resolve the conflict.")
            }
            throw error
        }
    }

    /// Whether a rebase stopped halfway, e.g. on a conflict.
    private var isRebasing: Bool {
        get async {
            guard let path = try? await git(["rev-parse", "--git-path", "rebase-merge"]).trimmingCharacters(in: .newlines)
            else { return false }
            return FileManager.default.fileExists(atPath: URL(fileURLWithPath: path, relativeTo: folder).path)
        }
    }

    /// A file of the project folder as it was in a version, or nil if it didn't exist then.
    public func file(_ path: String, at revision: String, prefix: String) async -> Data? {
        guard let result = try? await tool.run(["show", "\(revision):\(prefix)\(path)"], in: folder),
              result.status == 0 else { return nil }
        return result.stdout
    }

    /// The versions of the cover letter: the commits that changed the `letter` part of the project file,
    /// newest first. `known` holds letters read before, by commit, so only new commits are read; the
    /// letters read are returned with the versions to pass in next time.
    public func letterVersions(_ fileName: String, prefix: String, known: [String: JSON?] = [:],
                               limit: Int = 300) async -> (versions: [LetterVersion], letters: [String: JSON?]) {
        guard let commits = try? await log(limit: limit, paths: [fileName]) else { return ([], known) }
        var letters = known
        var history: [(Version, JSON?)] = []
        for commit in commits {
            if letters[commit.hash] == nil {
                let json = await file(fileName, at: commit.hash, prefix: prefix).flatMap { try? JSON(parsing: $0) }
                letters[commit.hash] = .some(json?["letter"])
            }
            history.append((commit, letters[commit.hash] ?? nil))
        }
        return (LetterVersion.changes(history), letters)
    }

    /// Puts the project folder's files back as they were in a version, without committing.
    public func restore(_ revision: String) async throws {
        try await git(["checkout", revision, "--", "."])
    }

    /// The project as it was in a version, or nil if the project file didn't exist then.
    public func snapshot(_ fileName: String, at revision: String, prefix: String) async -> CVDocument? {
        guard let data = await file(fileName, at: revision, prefix: prefix),
              let json = try? JSON(parsing: data) else { return nil }
        var files = [fileName: data]
        for section in Project(json: json).sections {
            for path in [section.source, section.highlights].compactMap({ $0 }) where !path.isEmpty {
                files[path] = await file(path, at: revision, prefix: prefix)
            }
        }
        return try? CVDocument(fileName: fileName) { files[$0] }
    }
}

/// A version of the cover letter: a commit that changed it, and the letter as it was then; nil when
/// that commit removed it.
public struct LetterVersion: Equatable, Sendable, Identifiable {
    public var version: Version
    public var letter: JSON?

    public var id: String { version.hash }

    public init(version: Version, letter: JSON?) {
        self.version = version
        self.letter = letter
    }

    /// The commits, newest first, whose letter differs from the one before them; the oldest only if it
    /// has a letter.
    public static func changes(_ history: [(Version, JSON?)]) -> [LetterVersion] {
        history.indices.compactMap { i in
            let (version, letter) = history[i]
            let before = i + 1 < history.count ? history[i + 1].1 : nil
            return letter == before ? nil : LetterVersion(version: version, letter: letter)
        }
    }

    /// A field of the letter in a language, or the one value it has for all languages.
    public func text(_ key: String, _ language: String) -> String {
        guard let value = letter?[key] else { return "" }
        return value.string ?? value[language]?.string ?? ""
    }
}
