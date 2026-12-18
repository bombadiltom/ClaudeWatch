import Darwin
import Foundation

/// A Claude Code process that is running right now (from `~/.claude/sessions/<pid>.json`).
struct LiveSession: Sendable, Equatable {
    var pid: Int32
    var sessionID: String
    var name: String?
    /// `busy`, `idle`, `waiting`, … as Claude Code reports it.
    var status: String?
    var cwd: String?
    var entrypoint: String?
}

enum SessionDirectory {
    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// Sessions whose process is still alive.
    static func liveSessions() -> [LiveSession] {
        let dir = home.appendingPathComponent(".claude/sessions", isDirectory: true)
        guard let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        return urls.filter { $0.pathExtension == "json" }.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pid = (object["pid"] as? NSNumber)?.int32Value,
                  let session = object["sessionId"] as? String,
                  isAlive(pid)
            else { return nil }
            return LiveSession(
                pid: pid,
                sessionID: session,
                name: object["name"] as? String,
                status: object["status"] as? String,
                cwd: object["cwd"] as? String,
                entrypoint: object["entrypoint"] as? String
            )
        }
    }

    /// The Code-tab sessions of one Claude Desktop data folder: Claude Code session id → title
    /// (empty if it has none yet).
    static func desktopSessions(in folder: URL) -> [String: String] {
        let dir = folder.appendingPathComponent("claude-code-sessions", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else {
            return [:]
        }
        var sessions: [String: String] = [:]
        for case let url as URL in enumerator
        where url.pathExtension == "json" && url.lastPathComponent.hasPrefix("local_") {
            guard let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let session = object["cliSessionId"] as? String
            else { continue }
            sessions[session] = object["title"] as? String ?? ""
        }
        return sessions
    }

    /// The organization Claude Code in the terminal is logged in to, from `~/.claude.json`. Only its
    /// id is read: it tells which plan the sessions no Desktop started count against.
    static func claudeCodeOrg(config: URL = home.appendingPathComponent(".claude.json")) -> String? {
        guard let data = try? Data(contentsOf: config),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = object["oauthAccount"] as? [String: Any]
        else { return nil }
        return account["organizationUuid"] as? String
    }

    private static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
