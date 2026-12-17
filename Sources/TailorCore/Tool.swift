import Foundation

/// A command-line tool Tailor runs but doesn't bundle: typst or git, installed e.g. with Homebrew.
public struct Tool: Hashable, Sendable {
    public var name: String
    public var url: URL

    public init(name: String, url: URL) {
        self.name = name
        self.url = url
    }

    /// Finds a tool: at `custom` if that is set, else in Homebrew's and MacPorts' folders, then on
    /// `PATH`. Apps started from the Finder get a `PATH` without Homebrew's folders, so those are always searched.
    public static func locate(_ name: String, custom: String? = nil,
                              environment: [String: String] = ProcessInfo.processInfo.environment) -> Tool? {
        let fm = FileManager.default
        if let custom, !custom.isEmpty {
            return fm.isExecutableFile(atPath: custom) ? Tool(name: name, url: URL(fileURLWithPath: custom)) : nil
        }
        let folders = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"]
            + (environment["PATH"] ?? "").split(separator: ":").map(String.init) + ["/usr/bin"]
        return folders.lazy.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
            .first { fm.isExecutableFile(atPath: $0.path) }
            .map { Tool(name: name, url: $0) }
    }

    public struct Result: Sendable {
        public var status: Int32
        public var stdout: Data
        public var stderr: String

        public var output: String { String(decoding: stdout, as: UTF8.self) }
    }

    public struct Failure: Error, CustomStringConvertible {
        public var description: String

        public init(description: String) {
            self.description = description
        }
    }

    /// Runs the tool and waits for it, without blocking a thread. Cancelling the task stops the tool.
    /// `environment` adds to or replaces variables of the app's own environment.
    public func run(_ arguments: [String], in folder: URL? = nil,
                    environment: [String: String] = [:]) async throws -> Result {
        let process = Process()
        process.executableURL = url
        process.arguments = arguments
        process.currentDirectoryURL = folder
        if !environment.isEmpty {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        }
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // Read both pipes while the tool runs, so a full pipe can't stall it.
                let group = DispatchGroup()
                let output = Output()
                for (pipe, isOut) in [(out, true), (err, false)] {
                    group.enter()
                    DispatchQueue.global().async {
                        let data = pipe.fileHandleForReading.readDataToEndOfFile()
                        if isOut { output.stdout = data } else { output.stderr = data }
                        group.leave()
                    }
                }
                process.terminationHandler = { process in
                    group.notify(queue: .global()) {
                        continuation.resume(returning: Result(status: process.terminationStatus, stdout: output.stdout,
                                                              stderr: String(decoding: output.stderr, as: UTF8.self)))
                    }
                }
                do {
                    try process.run()
                } catch {
                    try? out.fileHandleForWriting.close()
                    try? err.fileHandleForWriting.close()
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    /// What a tool wrote; each property is written by one reader thread, then read after both finished.
    private final class Output: @unchecked Sendable {
        var stdout = Data()
        var stderr = Data()
    }

    /// Runs the tool and returns its output, or throws its error message if it fails.
    @discardableResult
    public func output(_ arguments: [String], in folder: URL? = nil,
                       environment: [String: String] = [:]) async throws -> String {
        let result = try await run(arguments, in: folder, environment: environment)
        guard result.status == 0 else {
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure(description: message.isEmpty ? "\(name) failed (\(result.status))" : message)
        }
        return result.output
    }

    /// The version a tool prints with `--version`, e.g. "0.14.2" for "typst 0.14.2 (b33de9de)".
    public func version() async -> String? {
        guard let output = try? await output(["--version"]) else { return nil }
        return output.split(separator: " ").first { $0.first?.isNumber == true }.map(String.init)
    }
}
