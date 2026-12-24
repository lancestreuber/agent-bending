import Foundation

struct CodexActionProposal: Codable {
    let action: String
    let argument: String
    let appFilter: String
    let summary: String
    let steps: [String]
    let access: String
    let changes: String
    let script: String
    let question: String
    let reply: String?

    var chatReply: String {
        if action == "question" {
            guard let reply, !reply.isEmpty else { return question }
            return reply.contains(question) ? reply : "\(reply)\n\(question)"
        }
        if let reply, !reply.isEmpty { return reply }
        return summary
    }

    var resolvedAction: GestureAction? {
        switch action {
        case "typeText": return .typeText
        case "openApp": return .openApp
        case "shortcut": return .shortcut
        case "browser": return .browser
        case "herdr": return .herdr
        case "wisprStart": return .wisprStart
        case "wisprFinish": return .wisprFinish
        case "wisprCancel": return .wisprCancel
        case "toggleArm": return .toggleArm
        case "script": return .runScript
        default: return nil
        }
    }

    func validate() throws {
        if action == "chat" || action == "unsupported" {
            guard !chatReply.isEmpty else { throw PlannerError.invalid("Codex returned an empty reply.") }
            return
        }
        if action == "question" {
            guard !question.isEmpty else { throw PlannerError.invalid("Codex returned an empty question.") }
            return
        }
        guard resolvedAction != nil else { throw PlannerError.unsupported(summary) }
        if ["typeText", "openApp", "shortcut"].contains(action) && argument.isEmpty {
            throw PlannerError.invalid("Codex returned an action without its text, app, or shortcut.")
        }
        if action == "typeText" && argument.utf16.count > 500 {
            throw PlannerError.invalid("Text is too long for a gesture action.")
        }
        if action == "script" && (script.isEmpty || script.utf8.count > 16_000 || script.contains("\0") || !script.hasPrefix("#!/bin/bash\n")) {
            throw PlannerError.invalid("Codex returned an invalid or overly long script.")
        }
        if action == "script" && (summary.isEmpty || summary.count > 200 || steps.isEmpty || steps.count > 5 ||
                                  steps.contains(where: { $0.isEmpty || $0.count > 180 }) ||
                                  access.isEmpty || access.count > 300 || changes.isEmpty || changes.count > 300) {
            throw PlannerError.invalid("Codex did not explain what the workflow does, uses, and changes.")
        }
        if action == "script" { try ScriptSyntaxValidator.check(script) }
        let commands: [String: Set<String>] = [
            "browser": ["nextTab", "previousTab", "newTab", "back", "forward", "reload"],
            "herdr": ["nextTab", "previousTab", "nextPane", "previousPane", "workspaces"]
        ]
        if let allowed = commands[action], !allowed.contains(argument) {
            throw PlannerError.invalid("Codex returned an unsupported \(action) command.")
        }
    }
}

struct CodexTurn {
    let proposal: CodexActionProposal
    let sessionID: String
}

enum PlannerError: LocalizedError {
    case missingCLI
    case failed
    case unsupported(String)
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .missingCLI: "Install the Codex CLI, then run codex login in Terminal."
        case .failed: "Codex could not prepare this action. Check codex login in Terminal and try again."
        case .unsupported(let summary): summary.isEmpty ? "That action needs a custom integration." : summary
        case .invalid(let message): message
        }
    }
}

enum CodexActionPlanner {
    static func plan(_ message: String, sessionID: String?, history: [CodexChatMessage], gestureName: String,
                     currentBinding: String, savedScript: String, computerContext: String,
                     otherGestures: String, testResult: String = "", imageURL: URL? = nil,
                     onProgress: @escaping (String) -> Void = { _ in }) throws -> CodexTurn {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent(".local/bin/codex"),
            URL(fileURLWithPath: "/opt/homebrew/bin/codex"),
            URL(fileURLWithPath: "/usr/local/bin/codex")
        ]
        guard let cli = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw PlannerError.missingCLI
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("agentbending-codex-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let schemaURL = directory.appendingPathComponent("action.schema.json")
        let allowedActions = ["chat", "typeText", "openApp", "shortcut", "browser", "herdr", "wisprStart", "wisprFinish", "wisprCancel", "toggleArm", "script", "question", "unsupported"]
        let schema: [String: Any] = [
            "type": "object", "additionalProperties": false,
            "properties": [
                "action": ["type": "string", "enum": allowedActions],
                "argument": ["type": "string"],
                "appFilter": ["type": "string"],
                "summary": ["type": "string"],
                "steps": ["type": "array", "items": ["type": "string"]],
                "access": ["type": "string"],
                "changes": ["type": "string"],
                "script": ["type": "string"],
                "question": ["type": "string"],
                "reply": ["type": "string"]
            ],
            "required": ["action", "argument", "appFilter", "summary", "steps", "access", "changes", "script", "question", "reply"]
        ]
        try JSONSerialization.data(withJSONObject: schema).write(to: schemaURL)
        let instructions = """
        You are the continuing Codex chat inside Agent Bending Gesture Studio. Help the person configure the selected gesture. Respond conversationally in reply, and return the requested JSON object. Keep track of what has already been said. Do not ask for details the person already supplied. If a detail is essential, ask one specific question. Research relevant documentation when useful. Inspect this Mac with read-only shell commands to learn what apps and local files exist; do not claim to see the live screen or test a workflow unless you actually did. Do not send messages or change files yourself. A proposal is reviewed by the person before the app saves it.
        Use a built-in action only when it exactly fits. Otherwise create a real Bash workflow script. For a question or explanation without a ready action, use chat or question. Never pretend a proposed script has been executed.
        Supported actions:
        - typeText: insert the exact requested text or emoji at the focused text cursor. argument is the exact text.
        - openApp: activate an installed Mac app by name. argument is the app name.
        - shortcut: send a keyboard shortcut. argument uses cmd, ctrl, opt, shift, fn plus one key, such as cmd+shift+t.
        - browser: argument is nextTab, previousTab, newTab, back, forward, or reload.
        - herdr: argument is nextTab, previousTab, nextPane, previousPane, or workspaces.
        - wisprStart, wisprFinish, wisprCancel, toggleArm: argument is empty. Wispr start and finish use the app's hands-free URL routes, not simulated Fn+Space.
        - script: a custom local workflow. Put a complete Bash script in script, starting with #!/bin/bash and set -euo pipefail. The app stores it locally and runs it only after the user approves it. Do not include credentials, hardcoded home paths, destructive file operations, or unexpected network calls. Do only what the request requires.
        - question: if a detail needed to make the action work is missing. Put one clear question in question. The user can reply and you will get another turn.
        - chat: a conversational answer when no new action is ready. Put the answer in reply.
        For a custom Wispr Flow workflow, the installed Mac app accepts wispr-flow://start-hands-free and wispr-flow://stop-hands-free. Use /usr/bin/open -g with those URLs so the text field keeps focus.
        For a script, summary is one plain sentence about the result. steps lists 1-4 specific actions in the order they happen. access names the apps, permissions, network services, or files it uses; say "Only local Mac apps" if nothing else is needed. changes names any files or settings created or changed; say "No files or settings changed" if none. These explanations must match the script exactly. Do not claim the script has been tested or that the action succeeded. Avoid shell jargon in these fields.
        appFilter controls which app must be frontmost when the gesture is made. Use it only if the person explicitly asks for the gesture to work only while a specific app is frontmost. Merely mentioning an app that the workflow opens or controls does not restrict where the gesture can start. Otherwise use an empty string.
        Use empty strings for unused argument, access, changes, script, and question fields, and an empty array for unused steps. Always include a plain-language reply. If the request cannot be implemented locally, return unsupported with a short explanation in summary and reply. Do not invent an app shortcut or claim the action is configured. For Messages workflows, distinguish a display name from a verified conversation or handle; ask for the missing recipient detail when needed. Do not claim a send succeeded from script syntax alone. If a test failed, use its result to revise the script or ask for needed context.
        """
        let priorChat = history.suffix(24).map { "\($0.role): \($0.text)" }.joined(separator: "\n")
        let context = """
        Selected gesture: \(gestureName)
        Current action: \(currentBinding)
        Current saved workflow script (empty if none): \(savedScript)
        Mac context: \(computerContext)
        Other gestures (you may refer to these if relevant): \(otherGestures)
        Other gesture chat files are in ~/Library/Application Support/AgentBending/chats, named by the gesture IDs above. Read a relevant one only if the person refers to it.
        Latest saved-script test: \(testResult.isEmpty ? "none" : testResult)
        """
        var correction = ""
        var activeSessionID = sessionID
        let projectRoot = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let workingDirectory = FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("Package.swift").path) ? projectRoot : home
        for attempt in 0..<3 {
            let recentChat = history.suffix(6).map { "\($0.role): \($0.text)" }.joined(separator: "\n")
            let prompt = (activeSessionID == nil ? "\(instructions)\nEarlier Studio chat (if any):\n\(priorChat)\n" : "Recent Studio chat for reference:\n\(recentChat)\n")
                + "\(context)\nNew message from the person: \(message)"
            let outputURL = directory.appendingPathComponent("action-\(attempt).json")
            let process = Process()
            process.executableURL = cli
            process.currentDirectoryURL = workingDirectory
            if let activeSessionID {
                process.arguments = ["exec", "resume", "--json", "--web-search", "live", "--skip-git-repo-check", "--output-schema", schemaURL.path, "--output-last-message", outputURL.path, activeSessionID, "-"]
            } else {
                process.arguments = ["exec", "--json", "--web-search", "live", "--sandbox", "read-only", "--no-subagents", "--skip-git-repo-check", "--output-schema", schemaURL.path, "--output-last-message", outputURL.path, "-"]
            }
            if let imageURL { process.arguments?.insert(contentsOf: ["--image", imageURL.path], at: activeSessionID == nil ? 2 : 3) }
            let events = Pipe()
            process.standardOutput = events
            process.standardError = FileHandle.nullDevice
            let input = Pipe()
            process.standardInput = input
            do { try process.run() } catch { throw PlannerError.failed }
            DispatchQueue.global().asyncAfter(deadline: .now() + 300) {
                if process.isRunning { process.terminate() }
            }
            input.fileHandleForWriting.write(Data((prompt + correction).utf8))
            try? input.fileHandleForWriting.close()
            var pending = Data()
            while true {
                let chunk = events.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                pending.append(chunk)
                while let newline = pending.firstIndex(of: 10) {
                    let line = pending.prefix(upTo: newline)
                    pending.removeSubrange(...newline)
                    guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                    if event["type"] as? String == "thread.started", let started = event["thread_id"] as? String {
                        activeSessionID = started
                    }
                    if let progress = progressLabel(for: event) { onProgress(progress) }
                }
            }
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let data = try? Data(contentsOf: outputURL),
                  let proposal = try? JSONDecoder().decode(CodexActionProposal.self, from: data) else {
                if activeSessionID != nil && attempt == 0 {
                    activeSessionID = nil
                    continue
                }
                throw PlannerError.failed
            }
            do { try proposal.validate() }
            catch {
                guard proposal.action == "script", attempt < 2 else { throw error }
                correction = """

                The previous script failed a local validation check: \(error.localizedDescription)
                Fix it and return a complete new JSON proposal. Keep the user's intended behavior.
                Previous proposal: \(String(decoding: data, as: UTF8.self))
                """
                continue
            }
            guard let activeSessionID else { throw PlannerError.failed }
            return CodexTurn(proposal: proposal, sessionID: activeSessionID)
        }
        throw PlannerError.failed
    }

    private static func progressLabel(for event: [String: Any]) -> String? {
        let type = event["type"] as? String ?? ""
        let item = event["item"] as? [String: Any] ?? [:]
        let itemType = item["type"] as? String ?? ""
        if type == "turn.started" { return "Thinking…" }
        if type == "item.started" {
            switch itemType {
            case "command_execution": return "Inspecting this Mac…"
            case "web_search": return "Researching online…"
            case "tool_call": return "Using a tool…"
            case "reasoning": return "Working through the details…"
            default: break
            }
        }
        if type == "item.completed" {
            switch itemType {
            case "command_execution", "web_search": return "Reviewing what I found…"
            case "agent_message": return "Preparing reply…"
            default: break
            }
        }
        return nil
    }
}
