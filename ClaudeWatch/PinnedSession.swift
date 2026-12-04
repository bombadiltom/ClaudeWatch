import Foundation

/// A Claude Code session you start with a fixed `--session-id`, shown as its own row. ClaudeWatch can
/// start it in a terminal (`SessionLauncher`): in `folder`, with `environment` and `model`.
struct PinnedSession: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var label: String
    var sessionID: String
    // Optional, so pins saved before they existed still decode (synthesized Decodable has no defaults).
    /// The folder the session runs in, as an absolute path.
    var folder: String?
    /// Passed as `--model`, e.g. `eu.anthropic.claude-opus-5-5` on Bedrock.
    var model: String?
    /// Shell lines run before Claude Code starts. `NAME=value` lines are exported, so
    /// `AWS_BEARER_TOKEN_BEDROCK=$(security find-generic-password …)` reads the keychain in the terminal.
    var environment: String?

    init(label: String, sessionID: String, folder: String? = nil, model: String? = nil, environment: String? = nil) {
        self.label = label
        self.sessionID = sessionID
        self.folder = folder
        self.model = model
        self.environment = environment
    }

    /// A new pin with a fresh session id, the way `uuidgen | tr A-Z a-z` makes one.
    static func new(label: String = "") -> PinnedSession {
        PinnedSession(label: label, sessionID: UUID().uuidString.lowercased())
    }

    /// A session belongs to this pin if its id matches, or if its title (`-n <name>`) equals the label.
    /// The title match keeps a pin working when the id was never applied, e.g. a typo in the shell config.
    func matches(sessionID other: String, title: String?) -> Bool {
        if !sessionID.isEmpty, other.caseInsensitiveCompare(sessionID) == .orderedSame { return true }
        if let title, !label.isEmpty, title == label { return true }
        return false
    }
}
