import XCTest
@testable import ClaudeWatch

final class SessionLauncherTests: XCTestCase {
    private let pin = PinnedSession(
        label: "acme-main",
        sessionID: "1B9D6BCD-BBFD-4B2D-9B5D-AB8DFBBD4BED",
        folder: "/Users/me/Projects/acme corp",
        model: "eu.anthropic.claude-opus-5-5",
        environment: """
        # Bedrock
        CLAUDE_CODE_USE_BEDROCK=1
        export AWS_REGION=eu-west-1
        AWS_BEARER_TOKEN_BEDROCK="$(security find-generic-password -a "$USER" -s acme-key -w)"

        """
    )

    func testScriptStartsOrResumesTheSession() {
        XCTAssertEqual(SessionLauncher.script(for: pin, shell: "/bin/zsh"), #"""
        #!/bin/zsh -il
        # Started by ClaudeWatch: acme-main
        cd -- '/Users/me/Projects/acme corp' || exit 1
        export CLAUDE_CODE_USE_BEDROCK=1
        export AWS_REGION=eu-west-1
        export AWS_BEARER_TOKEN_BEDROCK="$(security find-generic-password -a "$USER" -s acme-key -w)"
        id='1b9d6bcd-bbfd-4b2d-9b5d-ab8dfbbd4bed'
        if ls ~/.claude/projects/*/"$id".jsonl >/dev/null 2>&1; then
          exec claude --resume "$id" --model 'eu.anthropic.claude-opus-5-5'
        else
          exec claude --session-id "$id" -n 'acme-main' --model 'eu.anthropic.claude-opus-5-5'
        fi

        """#)
    }

    func testScriptWithoutOptions() {
        let script = SessionLauncher.script(for: PinnedSession(label: "", sessionID: "abc"), shell: "/bin/bash")
        XCTAssertTrue(script.hasPrefix("#!/bin/bash -il\n"))
        XCTAssertFalse(script.contains("cd --"))
        XCTAssertTrue(script.contains(#"exec claude --session-id "$id""# + "\n"))
    }

    func testFolderInHomeIsExpanded() {
        let script = SessionLauncher.script(for: PinnedSession(label: "", sessionID: "abc", folder: "~/Projects/acme"))
        XCTAssertTrue(script.contains("cd -- '\(NSHomeDirectory())/Projects/acme' || exit 1"))
    }

    /// Runs the script without the user's shell setup, with a stand-in `claude` that prints its
    /// arguments, in a temporary home.
    func testScriptCreatesTheSessionThenResumesIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin"), folder = root.appendingPathComponent("acme")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fake = bin.appendingPathComponent("claude")
        try "#!/bin/sh\necho \"$PWD|$AWS_REGION|$*\"\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)

        var pin = PinnedSession(label: "acme-main", sessionID: "11111111-2222-4333-8444-555555555555", folder: folder.path)
        pin.environment = "AWS_REGION=eu-west-1"
        let script = root.appendingPathComponent("start.command")
        try SessionLauncher.script(for: pin).write(to: script, atomically: true, encoding: .utf8)

        func run() throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-f", script.path]
            process.environment = ["HOME": root.path, "PATH": "\(bin.path):/usr/bin:/bin"]
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            process.waitUntilExit()
            return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }

        let realFolder = folder.resolvingSymlinksInPath().path
        XCTAssertEqual(try run(), "\(realFolder)|eu-west-1|--session-id 11111111-2222-4333-8444-555555555555 -n acme-main\n")

        let project = root.appendingPathComponent(".claude/projects/-acme")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try "".write(to: project.appendingPathComponent("11111111-2222-4333-8444-555555555555.jsonl"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try run(), "\(realFolder)|eu-west-1|--resume 11111111-2222-4333-8444-555555555555\n")
    }

    func testNewPinsGetALowercaseSessionID() throws {
        let id = PinnedSession.new().sessionID
        XCTAssertNotNil(UUID(uuidString: id))
        XCTAssertEqual(id, id.lowercased())
        XCTAssertNotEqual(PinnedSession.new().sessionID, id)
    }

    @MainActor
    func testDuplicateKeepsSettingsWithANewSessionID() throws {
        let store = UsageStore(defaults: try XCTUnwrap(UserDefaults(suiteName: "ClaudeWatchTests.\(UUID().uuidString)")))
        store.pinned = [pin, PinnedSession(label: "globex", sessionID: "abc")]
        let copyID = try XCTUnwrap(store.duplicate(pin.id))

        XCTAssertEqual(store.pinned.map(\.label), ["acme-main", "acme-main copy", "globex"])
        let copy = store.pinned[1]
        XCTAssertEqual(copy.id, copyID)
        XCTAssertNotEqual(copy.sessionID.lowercased(), pin.sessionID.lowercased())
        XCTAssertEqual([copy.folder, copy.model, copy.environment], [pin.folder, pin.model, pin.environment])
    }

    func testPinsSavedBeforeFoldersStillLoad() throws {
        let old = #"[{"id":"9F1C6A2E-3B4D-4E5F-8A6B-7C8D9E0F1A2B","label":"acme","sessionID":"abc"}]"#
        let pins = try JSONDecoder().decode([PinnedSession].self, from: Data(old.utf8))
        XCTAssertEqual(pins.first?.label, "acme")
        XCTAssertNil(pins.first?.folder)
    }

    func testAssignments() {
        XCTAssertTrue(SessionLauncher.isAssignment("AWS_REGION=eu-west-1"))
        XCTAssertFalse(SessionLauncher.isAssignment("export AWS_REGION=eu-west-1"))
        XCTAssertFalse(SessionLauncher.isAssignment("source ~/.acme"))
        XCTAssertFalse(SessionLauncher.isAssignment("1A=b"))
    }
}
