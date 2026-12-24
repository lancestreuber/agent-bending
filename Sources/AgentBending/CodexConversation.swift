import Foundation

struct CodexChatMessage: Codable, Identifiable {
    let id: UUID
    let role: String
    let text: String
    let createdAt: Date

    init(role: String, text: String) {
        id = UUID()
        self.role = role
        self.text = text
        createdAt = Date()
    }
}

struct CodexConversation: Codable {
    var sessionID: String?
    var messages: [CodexChatMessage] = []
    var proposal: CodexActionProposal?
    var lastTestResult = ""

    init() {}

    private enum CodingKeys: String, CodingKey { case sessionID, messages, proposal, lastTestResult }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try values.decodeIfPresent(String.self, forKey: .sessionID)
        messages = try values.decodeIfPresent([CodexChatMessage].self, forKey: .messages) ?? []
        proposal = try values.decodeIfPresent(CodexActionProposal.self, forKey: .proposal)
        lastTestResult = try values.decodeIfPresent(String.self, forKey: .lastTestResult) ?? ""
    }
}

enum CodexConversationStore {
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AgentBending/chats", isDirectory: true)
    }

    static func url(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString.lowercased()).json")
    }

    static func load(_ id: UUID) -> CodexConversation {
        guard let data = try? Data(contentsOf: url(for: id)),
              let conversation = try? JSONDecoder().decode(CodexConversation.self, from: data) else {
            return CodexConversation()
        }
        return conversation
    }

    static func save(_ conversation: CodexConversation, for id: UUID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let destination = url(for: id)
        try JSONEncoder().encode(conversation).write(to: destination, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
    }
}
