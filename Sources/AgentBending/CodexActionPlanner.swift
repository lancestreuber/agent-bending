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
    static func plan(_ description: String, previous: CodexActionProposal? = nil, feedback: String = "", testResult: String = "", forceScript: Bool = false) throws -> CodexActionProposal {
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
        let allowedActions = forceScript
            ? ["script", "question", "unsupported"]
            : ["typeText", "openApp", "shortcut", "browser", "herdr", "wisprStart", "wisprFinish", "wisprCancel", "toggleArm", "script", "question", "unsupported"]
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
                "question": ["type": "string"]
            ],
            "required": ["action", "argument", "appFilter", "summary", "steps", "access", "changes", "script", "question"]
        ]
        try JSONSerialization.data(withJSONObject: schema).write(to: schemaURL)
        let priorJSON = previous.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? "none"
        let prompt = """
        Help a Mac user set up one gesture action. Return only the requested JSON object. Explain it for someone who does not read code.
        \(forceScript ? "Create a new Bash workflow script for this request. Do not select a built-in action. Ask one question if a needed detail is missing." : "Use a built-in action when it exactly fits; otherwise create a Bash workflow script.")
        Supported actions:
        - typeText: insert the exact requested text or emoji at the focused text cursor. argument is the exact text.
        - openApp: activate an installed Mac app by name. argument is the app name.
        - shortcut: send a keyboard shortcut. argument uses cmd, ctrl, opt, shift, fn plus one key, such as cmd+shift+t.
        - browser: argument is nextTab, previousTab, newTab, back, forward, or reload.
        - herdr: argument is nextTab, previousTab, nextPane, previousPane, or workspaces.
        - wisprStart, wisprFinish, wisprCancel, toggleArm: argument is empty. Wispr start and finish use the app's hands-free URL routes, not simulated Fn+Space.
        - script: a custom local workflow. Put a complete Bash script in script, starting with #!/bin/bash and set -euo pipefail. The app stores it locally and runs it only after the user approves it. Do not include credentials, hardcoded home paths, destructive file operations, or unexpected network calls. Do only what the request requires.
        - question: if a detail needed to make the action work is missing. Put one clear question in question. The user can reply and you will get another turn.
        For a custom Wispr Flow workflow, the installed Mac app accepts wispr-flow://start-hands-free and wispr-flow://stop-hands-free. Use /usr/bin/open -g with those URLs so the text field keeps focus.
        For a script, summary is one plain sentence about the result. steps lists 1-4 specific actions in the order they happen. access names the apps, permissions, network services, or files it uses; say "Only local Mac apps" if nothing else is needed. changes names any files or settings created or changed; say "No files or settings changed" if none. These explanations must match the script exactly. Do not claim the script has been tested or that the action succeeded. Avoid shell jargon in these fields.
        appFilter controls which app must be frontmost when the gesture is made. Use it only if the person explicitly asks for the gesture to work only while a specific app is frontmost. Merely mentioning an app that the workflow opens or controls does not restrict where the gesture can start. Otherwise use an empty string.
        Use empty strings for unused argument, access, changes, script, and question fields, and an empty array for unused steps. If the request cannot be implemented locally, return unsupported with a short explanation in summary. Do not invent an app shortcut or claim the action is configured. If feedback reports a failure, revise the previous proposal or ask for needed context.
        Request: \(description)
        Previous proposal: \(priorJSON)
        User feedback: \(feedback.isEmpty ? "none" : feedback)
        Last test result: \(testResult.isEmpty ? "none" : testResult)
        """
        var correction = ""
        for attempt in 0..<3 {
            let outputURL = directory.appendingPathComponent("action-\(attempt).json")
            let process = Process()
            process.executableURL = cli
            process.currentDirectoryURL = directory
            process.arguments = ["exec", "--sandbox", "read-only", "--ephemeral", "--ignore-user-config", "--ignore-rules", "--skip-git-repo-check", "--output-schema", schemaURL.path, "--output-last-message", outputURL.path, "-"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            let input = Pipe()
            process.standardInput = input
            do { try process.run() } catch { throw PlannerError.failed }
            DispatchQueue.global().asyncAfter(deadline: .now() + 60) {
                if process.isRunning { process.terminate() }
            }
            input.fileHandleForWriting.write(Data((prompt + correction).utf8))
            try? input.fileHandleForWriting.close()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let data = try? Data(contentsOf: outputURL),
                  let proposal = try? JSONDecoder().decode(CodexActionProposal.self, from: data) else {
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
            if forceScript && !["script", "question"].contains(proposal.action) {
                throw PlannerError.invalid("Codex did not create a custom script. Try a more specific request.")
            }
            return proposal
        }
        throw PlannerError.failed
    }
}
