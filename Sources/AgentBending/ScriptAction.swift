import Foundation

struct ScriptRunResult {
    let succeeded: Bool
    let message: String
}

enum ScriptAction {
    private static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AgentBending/actions", isDirectory: true)
    }

    static func url(for gestureID: UUID) -> URL {
        directory.appendingPathComponent("\(gestureID.uuidString.lowercased()).sh")
    }

    static func save(_ script: String, for gestureID: UUID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let destination = url(for: gestureID)
        try Data(script.utf8).write(to: destination, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
    }

    static func run(_ gestureID: UUID) -> ScriptRunResult {
        let script = url(for: gestureID)
        guard FileManager.default.fileExists(atPath: script.path) else {
            return ScriptRunResult(succeeded: false, message: "No script is saved for this gesture.")
        }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("agentbending-action-\(UUID().uuidString).log")
        guard FileManager.default.createFile(atPath: output.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: output) else {
            return ScriptRunResult(succeeded: false, message: "Could not capture the script result.")
        }
        defer {
            try? handle.close()
            try? FileManager.default.removeItem(at: output)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path]
        process.standardOutput = handle
        process.standardError = handle
        do { try process.run() }
        catch { return ScriptRunResult(succeeded: false, message: "Could not start the script: \(error.localizedDescription)") }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
            if process.isRunning { process.terminate() }
        }
        process.waitUntilExit()
        try? handle.synchronize()
        let data = (try? Data(contentsOf: output)) ?? Data()
        let text = String(decoding: data.prefix(2_000), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = process.terminationStatus == 0
        let message = text.isEmpty ? (ok ? "Script completed." : "Script exited with status \(process.terminationStatus).") : text
        return ScriptRunResult(succeeded: ok, message: message)
    }
}
