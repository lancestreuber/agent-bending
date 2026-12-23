import Foundation

enum ScriptSyntaxValidator {
    static func check(_ source: String) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("agentbending-syntax-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let script = directory.appendingPathComponent("action.sh")
        try source.write(to: script, atomically: true, encoding: .utf8)
        try run("/bin/bash", ["-n", script.path], label: "Bash", source: script, in: directory)

        for (index, body) in try appleScriptBodies(in: source).enumerated() {
            let file = directory.appendingPathComponent("embedded-\(index).applescript")
            let compiled = directory.appendingPathComponent("embedded-\(index).scpt")
            try body.write(to: file, atomically: true, encoding: .utf8)
            try run("/usr/bin/osacompile", ["-o", compiled.path, file.path],
                    label: "AppleScript", source: file, in: directory)
        }
    }

    private static func appleScriptBodies(in source: String) throws -> [String] {
        let lines = source.components(separatedBy: "\n")
        var bodies: [String] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            guard line.contains("osascript"), let markerStart = line.range(of: "<<") else {
                index += 1
                continue
            }
            let remainder = line[markerStart.upperBound...].trimmingCharacters(in: .whitespaces)
            let token = String(remainder.split(whereSeparator: \.isWhitespace).first ?? "")
            let marker = token.trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
            guard !marker.isEmpty else { throw PlannerError.invalid("AppleScript block has no closing marker.") }
            let start = index + 1
            index = start
            while index < lines.count && lines[index].trimmingCharacters(in: .whitespaces) != marker {
                index += 1
            }
            guard index < lines.count else { throw PlannerError.invalid("AppleScript block \(marker) is not closed.") }
            bodies.append(lines[start..<index].joined(separator: "\n") + "\n")
            index += 1
        }
        return bodies
    }

    private static func run(_ executable: String, _ arguments: [String], label: String,
                            source: URL, in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let errors = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        do { try process.run() }
        catch { throw PlannerError.invalid("Could not check \(label) syntax: \(error.localizedDescription)") }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
            if process.isRunning { process.terminate() }
        }
        process.waitUntilExit()
        let output = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: source.path, with: label)
            .replacingOccurrences(of: directory.path + "/", with: "")
        guard process.terminationStatus == 0 else {
            throw PlannerError.invalid("\(label) syntax check failed: \(output.isEmpty ? "compiler exited with status \(process.terminationStatus)" : output)")
        }
    }
}
