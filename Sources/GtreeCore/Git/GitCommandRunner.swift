import Foundation
import Darwin

struct GitCommandRunner {
    private let fm = FileManager.default

    func run(_ directory: URL, _ arguments: [String], accepted: Set<Int32> = [0], literalPaths: Bool = false, environment: [String: String] = [:], includeDiagnostics: Bool = false, outputLimit: Int? = nil) throws -> String {
        let data = try runData(directory, arguments, accepted: accepted, literalPaths: literalPaths,
                               environment: environment, includeDiagnostics: includeDiagnostics, outputLimit: outputLimit)
        return String(decoding: data, as: UTF8.self)
    }

    func runData(_ directory: URL, _ arguments: [String], accepted: Set<Int32> = [0],
                 literalPaths: Bool = false, environment: [String: String] = [:],
                 includeDiagnostics: Bool = false, outputLimit: Int? = nil) throws -> Data {
        let process = Process()
        let completion = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in completion.signal() }
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        // Repository-configured filesystem-monitor hooks can run during status
        // inspection. Gtree polls the filesystem itself and does not need them.
        process.arguments = ["git", "--no-pager", "-c", "color.ui=false", "-c", "core.fsmonitor=false"] + arguments
        process.currentDirectoryURL = directory
        var env = ProcessInfo.processInfo.environment
        // The selected repository owns the command context, even when launched from a Git shell.
        let repositoryEnvironmentKeys = [
            "GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR", "GIT_OBJECT_DIRECTORY",
            "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_PREFIX", "GIT_NAMESPACE", "GIT_SHALLOW_FILE",
            "GIT_GRAFT_FILE", "GIT_QUARANTINE_PATH", "GIT_IMPLICIT_WORK_TREE", "GIT_GLOB_PATHSPECS",
            "GIT_NOGLOB_PATHSPECS", "GIT_ICASE_PATHSPECS"
        ]
        for key in repositoryEnvironmentKeys {
            env.removeValue(forKey: key)
        }
        env["PATH"] = (env["PATH"] ?? "") + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_LITERAL_PATHSPECS"] = literalPaths ? "1" : "0"
        for (key, value) in environment { env[key] = value }
        process.environment = env
        let temporary = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: temporary, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temporary) }
        let stdout = temporary.appendingPathComponent("stdout"), stderr = temporary.appendingPathComponent("stderr")
        fm.createFile(atPath: stdout.path, contents: nil)
        fm.createFile(atPath: stderr.path, contents: nil)
        let out = try FileHandle(forWritingTo: stdout), err = try FileHandle(forWritingTo: stderr)
        defer { try? out.close(); try? err.close() }
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        try process.run()
        if completion.wait(timeout: .now() + 120) == .timedOut {
            if process.isRunning { process.terminate() }
            if completion.wait(timeout: .now() + 2) == .timedOut && process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
            throw GitFailure(message: "Git command timed out. Refresh the repository and retry.")
        }
        guard accepted.contains(process.terminationStatus) else {
            let diagnostics = try readDiagnostics(stderr)
            let error = String(decoding: diagnostics, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !error.isEmpty { throw GitFailure(message: error) }
            let output = try readOutput(stdout, limit: outputLimit ?? 1_000_000)
            throw GitFailure(message: output.isEmpty ? "Git command failed." : String(decoding: output, as: UTF8.self))
        }
        let output = try readOutput(stdout, limit: outputLimit)
        return includeDiagnostics ? output + (try readDiagnostics(stderr)) : output
    }

    private func readOutput(_ url: URL, limit: Int?) throws -> Data {
        if let limit, let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > limit {
            throw GitFailure(message: "Git output is too large to display.")
        }
        return try Data(contentsOf: url)
    }

    private func readDiagnostics(_ url: URL) throws -> Data {
        let limit = 256_000
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count > limit else { return data }
        return Data(data.prefix(limit)) + Data("\n[Git diagnostics truncated]\n".utf8)
    }
}
