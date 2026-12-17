import Foundation
import Observation

/// App-wide preferences. What belongs to a CV (template, options, sections) is in its project file.
@Observable
@MainActor
final class AppSettings {
    /// Paths of typst and git chosen in Settings; empty means found automatically.
    var typstPath: String { didSet { store(typstPath, "typstPath") } }
    var gitPath: String { didSet { store(gitPath, "gitPath") } }
    var pushAfterCommit: Bool { didSet { store(pushAfterCommit, "pushAfterCommit") } }
    var reopenLastProject: Bool { didSet { store(reopenLastProject, "reopenLastProject") } }
    /// How long to wait after the last change before the preview is rendered again, in milliseconds.
    var renderDelay: Int { didSet { store(renderDelay, "renderDelay") } }
    var lastProject: URL? { didSet { store(lastProject?.path, "lastProject") } }

    init() {
        let d = UserDefaults.standard
        typstPath = d.string(forKey: "typstPath") ?? ""
        gitPath = d.string(forKey: "gitPath") ?? ""
        pushAfterCommit = d.object(forKey: "pushAfterCommit") as? Bool ?? true
        reopenLastProject = d.object(forKey: "reopenLastProject") as? Bool ?? true
        renderDelay = d.object(forKey: "renderDelay") as? Int ?? 300
        lastProject = d.string(forKey: "lastProject").map { URL(fileURLWithPath: $0) }
    }

    /// Where and how a project's PDFs were exported last, remembered per project file.
    struct Export: Codable, Equatable {
        var languages: [String] = []
        /// File names by language, and of the cover letter by "letter-" and the language.
        var names: [String: String] = [:]
        var folder: String?
        var keepUpdated = false
        var commit = true
        /// Whether the cover letter is exported too; nil (settings from before there were letters) is yes.
        var letter: Bool?

        var includesLetter: Bool {
            get { letter ?? true }
            set { letter = newValue }
        }
    }

    func export(for project: URL) -> Export {
        UserDefaults.standard.data(forKey: "export:" + project.path)
            .flatMap { try? JSONDecoder().decode(Export.self, from: $0) } ?? Export()
    }

    func setExport(_ export: Export, for project: URL) {
        store(try? JSONEncoder().encode(export), "export:" + project.path)
    }

    private func store(_ value: Any?, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }
}
