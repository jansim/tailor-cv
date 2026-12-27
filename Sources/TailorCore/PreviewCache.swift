import Foundation

/// The latest rendered PDFs, kept as files in the project's `cache` folder so other apps, such as the
/// Finder, can get at them. Git ignores them, so they are never part of a version.
public struct PreviewCache: Sendable {
    public static let folderName = "cache"

    public let folder: URL
    private let baseName: String

    /// The cache of the project file `fileName` in `projectFolder`. Projects sharing a folder share the
    /// cache, as their PDFs are named after the project file.
    public init(projectFolder: URL, fileName: String) {
        folder = projectFolder.appendingPathComponent(Self.folderName, isDirectory: true)
        baseName = CVDocument.baseName(fileName)
    }

    /// Where a document's PDF is kept: `jane-doe-en.pdf`, `jane-doe-letter-en.pdf`.
    public func file(_ kind: DocumentKind, _ language: String) -> URL {
        folder.appendingPathComponent("\(baseName)\(kind == .letter ? "-letter" : "")-\(language).pdf")
    }

    /// Makes the folder if needed, with a `.gitignore` for the PDFs and itself, unless it has one.
    public func prepare() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ignore = folder.appendingPathComponent(".gitignore")
        if !FileManager.default.fileExists(atPath: ignore.path) {
            try Data("# Tailor's latest previews\n*.pdf\n.gitignore\n".utf8).write(to: ignore, options: .atomic)
        }
    }

    /// Replaces a document's PDF; one that is open in another app is never half written.
    public func write(_ data: Data, _ kind: DocumentKind, _ language: String) throws {
        try data.write(to: file(kind, language), options: .atomic)
    }

    /// Removes the PDF of a document or language the project no longer has.
    public func remove(_ kind: DocumentKind, _ language: String) {
        try? FileManager.default.removeItem(at: file(kind, language))
    }
}
