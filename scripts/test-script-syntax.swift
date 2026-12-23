import Foundation

@main struct ScriptSyntaxChecks {
    static func main() throws {
        let valid = """
        #!/bin/bash
        set -euo pipefail
        /usr/bin/osascript <<'APPLESCRIPT'
        tell application "Messages"
            return count of chats
        end tell
        APPLESCRIPT

        """
        try ScriptSyntaxValidator.check(valid)

        let invalidBash = "#!/bin/bash\nif true; then\n"
        do {
            try ScriptSyntaxValidator.check(invalidBash)
            preconditionFailure("Invalid Bash was accepted")
        } catch {}

        let invalidAppleScript = valid.replacingOccurrences(of: "return count of chats", with: "show targetChat")
        do {
            try ScriptSyntaxValidator.check(invalidAppleScript)
            preconditionFailure("Invalid AppleScript was accepted")
        } catch {}
        print("Script syntax checks passed")
    }
}
