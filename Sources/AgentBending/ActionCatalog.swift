import Foundation

struct ActionChoice: Identifiable {
    let id: String
    let category: String
    let title: String
    let detail: String
    let action: GestureAction
    let argument: String
    let appFilter: String

    init(_ id: String, _ category: String, _ title: String, _ detail: String = "", _ action: GestureAction, _ argument: String = "", _ appFilter: String = "") {
        self.id = id
        self.category = category
        self.title = title
        self.detail = detail
        self.action = action
        self.argument = argument
        self.appFilter = appFilter
    }
}

enum ActionCatalog {
    static func available() -> [ActionChoice] {
        var choices: [ActionChoice] = [
            .init("arm", "Agent Bending", "Arm or disarm gestures", "", .toggleArm),
            .init("wispr.start", "Wispr Flow", "Start dictation", "Uses your configured Wispr toggle", .wisprStart),
            .init("wispr.finish", "Wispr Flow", "Finish dictation", "Uses your configured Wispr toggle", .wisprFinish),
            .init("wispr.cancel", "Wispr Flow", "Cancel dictation", "Uses your configured cancel shortcut", .wisprCancel),
            .init("browser.next", "Browser", "Next tab", "Brave, Chrome, or Safari", .browser, "nextTab"),
            .init("browser.previous", "Browser", "Previous tab", "Brave, Chrome, or Safari", .browser, "previousTab"),
            .init("browser.new", "Browser", "New tab", "Brave, Chrome, or Safari", .browser, "newTab"),
            .init("browser.back", "Browser", "Back", "Brave, Chrome, or Safari", .browser, "back"),
            .init("browser.forward", "Browser", "Forward", "Brave, Chrome, or Safari", .browser, "forward"),
            .init("browser.reload", "Browser", "Reload page", "Brave, Chrome, or Safari", .browser, "reload"),
            .init("herdr.nextTab", "Herdr", "Next tab", "Only in a Herdr terminal", .herdr, "nextTab"),
            .init("herdr.previousTab", "Herdr", "Previous tab", "Only in a Herdr terminal", .herdr, "previousTab"),
            .init("herdr.nextPane", "Herdr", "Next pane", "Only in a Herdr terminal", .herdr, "nextPane"),
            .init("herdr.previousPane", "Herdr", "Previous pane", "Only in a Herdr terminal", .herdr, "previousPane"),
            .init("herdr.workspaces", "Herdr", "Workspace picker", "Only in a Herdr terminal", .herdr, "workspaces"),
            .init("mac.nextApp", "Mac", "Next app", "Command + Tab", .shortcut, "cmd+tab"),
            .init("mac.mission", "Mac", "Mission Control", "Control + Up", .shortcut, "ctrl+up"),
            .init("custom.shortcut", "Custom", "Keyboard shortcut…", "Enter the shortcut below", .shortcut),
            .init("custom.text", "Custom", "Type text…", "Insert text at the focused text cursor", .typeText),
            .init("custom.app", "Custom", "Open app…", "Enter the app name below", .openApp)
        ]
        choices += karabinerCommands()
        return choices
    }

    private static func karabinerCommands() -> [ActionChoice] {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/karabiner/karabiner.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profiles = root["profiles"] as? [[String: Any]],
              let profile = profiles.first(where: { $0["selected"] as? Bool == true }),
              let modifications = profile["complex_modifications"] as? [String: Any],
              let rules = modifications["rules"] as? [[String: Any]] else { return [] }
        var result: [ActionChoice] = []
        for rule in rules {
            for manipulator in rule["manipulators"] as? [[String: Any]] ?? [] {
                guard let from = manipulator["from"] as? [String: Any],
                      let key = from["key_code"] as? String,
                      let modifiers = from["modifiers"] as? [String: Any],
                      let required = modifiers["mandatory"] as? [String],
                      Set(required) == Set(["left_command", "left_control", "left_option", "left_shift"]),
                      manipulator["conditions"] == nil,
                      let to = manipulator["to"] as? [[String: Any]], to.count == 1 else { continue }
                if key.count == 1, let command = to[0]["shell_command"] as? String,
                   let app = appName(from: command) {
                    result.append(.init("karabiner.\(key)", "Karabiner", "Caps + \(key.uppercased()) → \(app)", "Opens the same app as your Karabiner rule", .openApp, app))
                } else if let targetKey = to[0]["key_code"] as? String,
                          let targetModifiers = to[0]["modifiers"] as? [String],
                          let shortcut = shortcut(targetKey, targetModifiers) {
                    result.append(.init("karabiner.\(key)", "Karabiner", "Caps + \(key.replacingOccurrences(of: "_arrow", with: "")) → \(shortcut)", "Sends the shortcut from your Karabiner rule", .shortcut, shortcut))
                }
            }
        }
        return result.sorted { $0.title < $1.title }
    }

    private static func shortcut(_ key: String, _ modifiers: [String]) -> String? {
        let keys = ["left_arrow": "left", "right_arrow": "right", "up_arrow": "up", "down_arrow": "down"]
        let names = ["left_command": "cmd", "left_control": "ctrl", "left_option": "opt", "left_shift": "shift", "fn": "fn"]
        guard let normalizedKey = keys[key] ?? (key.count == 1 ? key : nil),
              modifiers.allSatisfy({ names[$0] != nil }) else { return nil }
        return (modifiers.compactMap { names[$0] } + [normalizedKey]).joined(separator: "+")
    }

    private static func appName(from command: String) -> String? {
        guard command.hasPrefix("open -a ") else { return nil }
        let raw = String(command.dropFirst("open -a ".count))
        guard raw.count >= 3, let quote = raw.first, quote == "'" || quote == "\"", raw.last == quote else { return nil }
        let name = String(raw.dropFirst().dropLast())
        guard !name.isEmpty, name.rangeOfCharacter(from: CharacterSet(charactersIn: "\\\n\r`$;")) == nil else { return nil }
        return name
    }
}
