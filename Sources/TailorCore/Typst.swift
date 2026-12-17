import Foundation

/// Compiles a project's templates with Typst, once per document and language.
public struct Typst: Sendable {
    public var tool: Tool

    public init(tool: Tool) {
        self.tool = tool
    }

    public static let installHint = "Install it with Homebrew: brew install typst"

    /// The arguments for compiling a document of the project file `fileName` in `folder` to `output`: the
    /// template reads the project file named by `--input project=/name.cv.json` and the language from
    /// `--input lang=xx`.
    public static func arguments(project: Project, fileName: String, folder: URL, kind: DocumentKind = .cv,
                                 language: String, output: URL) -> [String] {
        var args = ["compile", "--root", folder.path]
        for fonts in project.fontPaths {
            args += ["--font-path", folder.appendingPathComponent(fonts).path]
        }
        args += ["--input", "project=/\(fileName)", "--input", "lang=\(language)",
                 folder.appendingPathComponent(project.templateFile(kind)).path, output.path]
        return args
    }

    /// Compiles a document in one language to a PDF at `output`. Throws Typst's error messages.
    public func compile(project: Project, fileName: String, folder: URL, kind: DocumentKind = .cv, language: String,
                        to output: URL) async throws {
        let args = Self.arguments(project: project, fileName: fileName, folder: folder, kind: kind, language: language, output: output)
        try await tool.output(args + ["--diagnostic-format", "short"], in: folder)
    }

    /// Compiles a document in every language at once, to `name(language)` in `folder`, and returns the
    /// PDFs by language.
    public func compileAll(project: Project, fileName: String, folder: URL, kind: DocumentKind = .cv, languages: [String],
                           into outputFolder: URL, name: (String) -> String) async throws -> [String: URL] {
        try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        let outputs = languages.map { ($0, outputFolder.appendingPathComponent(name($0))) }
        return try await withThrowingTaskGroup(of: (String, URL).self) { group in
            for (language, url) in outputs {
                group.addTask {
                    try await compile(project: project, fileName: fileName, folder: folder, kind: kind, language: language, to: url)
                    return (language, url)
                }
            }
            return try await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
    }
}
