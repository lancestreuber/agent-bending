import Darwin
import Foundation

@MainActor enum DiagnosticLog {
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func record(_ event: String, gesture: GestureTemplate? = nil, state: String = "") {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/AgentBending", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("events-\(dayFormatter.string(from: Date())).jsonl")
        var row = ["time": ISO8601DateFormatter().string(from: Date()), "event": event]
        if let gesture {
            row["gestureID"] = gesture.id.uuidString
            row["gesture"] = gesture.name
            row["action"] = gesture.action.rawValue
        }
        if !state.isEmpty { row["state"] = state }
        guard let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { return }
        var line = data
        line.append(0x0A)
        file.path.withCString { path in
            let handle = Darwin.open(path, O_WRONLY | O_APPEND | O_CREAT, mode_t(0o600))
            guard handle >= 0 else { return }
            line.withUnsafeBytes { buffer in
                if let pointer = buffer.baseAddress { _ = Darwin.write(handle, pointer, buffer.count) }
            }
            _ = Darwin.close(handle)
        }
    }
}
