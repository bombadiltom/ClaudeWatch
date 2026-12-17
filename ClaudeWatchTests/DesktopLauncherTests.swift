import XCTest
@testable import ClaudeWatch

final class DesktopLauncherTests: XCTestCase {
    private let base = URL(fileURLWithPath: "/Users/me/Library/Application Support")

    func testUsualInstanceHasNoArguments() throws {
        XCTAssertEqual(try DesktopLauncher.arguments(for: nil, in: base), [])
    }

    func testAccountGetsItsOwnDataFolder() throws {
        XCTAssertEqual(
            try DesktopLauncher.arguments(for: DesktopAccount(name: "Acme Corp"), in: base),
            ["--user-data-dir=/Users/me/Library/Application Support/Claude-Acme Corp"]
        )
    }

    func testNamesCantLeaveApplicationSupport() {
        XCTAssertEqual(DesktopLauncher.folderName(for: "../globex/x"), "Claude-globexx")
        XCTAssertEqual(DesktopLauncher.folderName(for: " Work "), "Claude-Work")
        XCTAssertNil(DesktopLauncher.folderName(for: " / "))
        XCTAssertThrowsError(try DesktopLauncher.arguments(for: DesktopAccount(name: ""), in: base))
    }

    @MainActor
    func testAccountsAreSaved() throws {
        let suite = "ClaudeWatchTests.\(UUID().uuidString)"
        let store = UsageStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        store.desktopAccounts = [DesktopAccount(name: "Work")]
        let reloaded = UsageStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(reloaded.desktopAccounts.map(\.name), ["Work"])
    }
}
