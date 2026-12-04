import AppKit

/// The terminal apps ClaudeWatch can start a pinned session in.
enum TerminalApp: String, CaseIterable, Identifiable, Sendable {
    case terminal = "com.apple.Terminal"
    case iTerm = "com.googlecode.iterm2"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .terminal: "Terminal"
        case .iTerm: "iTerm"
        }
    }

    var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: rawValue) }
    var isInstalled: Bool { url != nil }
}

/// Starts a pinned session in a terminal, as a shell alias would: in its folder, with its environment,
/// resuming the session if Claude Code has a transcript for its id and creating it with that id and
/// the pin's label as its name otherwise.
///
/// It writes a `.command` script to ClaudeWatch's cache folder and hands it to the terminal: Terminal
/// opens it like a double-click, iTerm gets it through AppleScript (macOS asks once to allow that).
/// The script runs in an interactive login shell, so the shell's own setup (PATH, aliases) applies.
/// ClaudeWatch never runs the environment lines itself.
enum SessionLauncher {
    enum LaunchError: LocalizedError {
        case noSessionID
        case terminalMissing(TerminalApp)
        case appleScript(String)

        var errorDescription: String? {
            switch self {
            case .noSessionID: "The pin has no session id."
            case .terminalMissing(let app): "\(app.title) isn't installed."
            case .appleScript(let message): "ClaudeWatch couldn't open iTerm: \(message)"
            }
        }
    }

    static var directory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(LegacyMigration.bundleID, isDirectory: true)
            .appendingPathComponent("launch", isDirectory: true)
    }

    /// The user's login shell, e.g. `/bin/zsh`.
    static var loginShell: String {
        if let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell {
            let path = String(cString: shell)
            if path.hasPrefix("/") { return path }
        }
        return "/bin/zsh"
    }

    /// The script that starts the session.
    static func script(for pin: PinnedSession, shell: String = loginShell) -> String {
        let quote = StatusLineSetup.shellQuoted
        var lines = ["#!\(shell) -il", "# Started by ClaudeWatch: \(pin.label.isEmpty ? "pinned session" : pin.label)"]
        if let folder = pin.folder?.trimmingCharacters(in: .whitespaces), !folder.isEmpty {
            lines.append("cd -- \(quote((folder as NSString).expandingTildeInPath)) || exit 1")
        }
        for line in (pin.environment ?? "").split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            lines.append(isAssignment(line) ? "export \(line)" : line)
        }
        var options = ""
        if let model = pin.model?.trimmingCharacters(in: .whitespaces), !model.isEmpty {
            options = " --model \(quote(model))"
        }
        let name = pin.label.isEmpty ? "" : " -n \(quote(pin.label))"
        lines += [
            "id=\(quote(pin.sessionID.lowercased()))",
            #"if ls ~/.claude/projects/*/"$id".jsonl >/dev/null 2>&1; then"#,
            #"  exec claude --resume "$id"\#(options)"#,
            "else",
            #"  exec claude --session-id "$id"\#(name)\#(options)"#,
            "fi",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    /// `NAME=value`, which the script exports.
    static func isAssignment(_ line: String) -> Bool {
        line.range(of: #"^[A-Za-z_][A-Za-z0-9_]*="#, options: .regularExpression) != nil
    }

    @MainActor
    static func launch(_ pin: PinnedSession, in app: TerminalApp) throws {
        guard !pin.sessionID.trimmingCharacters(in: .whitespaces).isEmpty else { throw LaunchError.noSessionID }
        guard let appURL = app.url else { throw LaunchError.terminalMissing(app) }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let scriptURL = directory.appendingPathComponent("\(pin.id.uuidString).command")
        try Data(script(for: pin).utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        switch app {
        case .terminal:
            NSWorkspace.shared.open([scriptURL], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
        case .iTerm:
            let path = scriptURL.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let source = """
            tell application id "\(app.rawValue)"
                activate
                create window with default profile command "\(path)"
            end tell
            """
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
            if let error {
                throw LaunchError.appleScript(error[NSAppleScript.errorMessage] as? String ?? "error \(error[NSAppleScript.errorNumber] ?? "?")")
            }
        }
    }
}
