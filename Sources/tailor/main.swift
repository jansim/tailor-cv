import Foundation
import TailorCore

// tailor: builds a project's PDFs (the CV and the cover letter) and checks its translations, like the app does.

let usage = """
    usage: tailor [options] project.cv.json

    Compiles the project's template once per language and writes name-<language>.pdf,
    and name-letter-<language>.pdf if the project has a cover letter.

      -o, --output <folder>     where to write the PDFs (default: the current folder)
      -l, --languages <en,de>   which languages (default: all of the project's)
      --check                   only list problems in the project's files and missing
                                translations; exits with 1 if there are any
      -h, --help                show this help
    """

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("tailor: \(message)\n".utf8))
    exit(2)
}

var args = Array(CommandLine.arguments.dropFirst())
var output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
var languages: [String]? = nil
var checkOnly = false
var projectPath: String? = nil
while !args.isEmpty {
    let arg = args.removeFirst()
    switch arg {
    case "-h", "--help": print(usage); exit(0)
    case "-o", "--output":
        guard !args.isEmpty else { fail("\(arg) needs a folder") }
        output = URL(fileURLWithPath: args.removeFirst())
    case "-l", "--languages":
        guard !args.isEmpty else { fail("\(arg) needs languages") }
        languages = args.removeFirst().split(separator: ",").map(String.init)
    case "--check": checkOnly = true
    default:
        if arg.hasPrefix("-") || projectPath != nil { fail("unexpected \(arg)\n\n\(usage)") }
        projectPath = arg
    }
}
guard let projectPath else { print(usage); exit(2) }

let url = URL(fileURLWithPath: projectPath)
let document: CVDocument
do { document = try CVDocument(url: url) } catch { fail("\(projectPath): \(error)") }
let chosen = languages ?? document.languages
let unknown = chosen.filter { !document.languages.contains($0) }
guard unknown.isEmpty else {
    fail("\(projectPath) has no language \(unknown.joined(separator: ", ")); it has \(document.languages.joined(separator: ", "))")
}

let problems = document.problems
for problem in problems { print("problem: \(problem)") }
let missing = chosen.flatMap { language in document.missingTranslations(language).map { (language, $0) } }
for (language, m) in missing {
    let place = m.entry.map { "\(document.label($0)) (\(m.section))" } ?? m.section
    print("missing \(language.uppercased()): \(place), \(m.what)")
}
let missingInLetter = chosen.flatMap { language in document.missingLetterTranslations(language).map { (language, $0) } }
for (language, field) in missingInLetter { print("missing \(language.uppercased()): cover letter, \(field.label)") }
if checkOnly { exit(missing.isEmpty && missingInLetter.isEmpty && problems.isEmpty ? 0 : 1) }

guard let tool = Tool.locate("typst", custom: ProcessInfo.processInfo.environment["TAILOR_TYPST"]) else {
    fail("typst not found. \(Typst.installHint)")
}
let name = CVDocument.baseName(url.lastPathComponent)
let semaphore = DispatchSemaphore(value: 0)
Task {
    do {
        for kind in document.project.documents {
            let pdfs = try await Typst(tool: tool).compileAll(
                project: document.project, fileName: url.lastPathComponent, folder: url.deletingLastPathComponent(),
                kind: kind, languages: chosen, into: output, name: { "\(name)\(kind == .letter ? "-letter" : "")-\($0).pdf" })
            for language in chosen { print(pdfs[language]!.path) }
        }
    } catch {
        fail("\(error)")
    }
    semaphore.signal()
}
semaphore.wait()
