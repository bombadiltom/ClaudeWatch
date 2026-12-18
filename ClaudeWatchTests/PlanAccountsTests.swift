import XCTest
@testable import ClaudeWatch

final class PlanAccountsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let acme = "0e6f2a1c-0000-4000-8000-00000000acme"
    private let globex = "7d3b9f42-0000-4000-8000-0000000g1bex"

    private func sample(_ org: String?, minutesAgo: Double, fh: Double, sd: Double) -> OrgSample {
        OrgSample(org: org, sample: PlanSample(date: now.addingTimeInterval(-minutesAgo * 60), values: ["fh": fh, "sd": sd]))
    }

    func testFoldersOfOneOrganizationShareAPlan() {
        let folders = [
            DesktopFolder(folder: "Claude", name: "Claude", samples: [
                sample(globex, minutesAgo: 600, fh: 90, sd: 90), // logged in to globex before
                sample(acme, minutesAgo: 30, fh: 10, sd: 40),
            ], sessions: ["a1"]),
            DesktopFolder(folder: "Claude-Test", name: "Test", samples: [sample(acme, minutesAgo: 10, fh: 12, sd: 41)]),
            DesktopFolder(folder: "Claude-Globex", name: "Globex", samples: [sample(globex, minutesAgo: 5, fh: 3, sd: 20)], sessions: ["g1"]),
            DesktopFolder(folder: "Claude-New", name: "New"),
        ]
        let accounts = PlanAccounts.build(folders, claudeCodeOrg: globex)
        XCTAssertEqual(accounts.map(\.id), [acme, globex, "folder:Claude-New"])
        XCTAssertEqual(accounts.map(\.folders), [["Claude", "Claude-Test"], ["Claude-Globex"], ["Claude-New"]])
        XCTAssertEqual(accounts.map(\.tag), ["C", "G", "N"])
        // Claude Code in the terminal is logged in to globex.
        XCTAssertEqual(accounts.map(\.ownsOtherSessions), [false, true, false])
        // Each plan's newest sample of its own organization, from all its folders.
        XCTAssertEqual(accounts[0].desktopUsage?.limit("fh")?.utilization, 12)
        XCTAssertEqual(accounts[0].desktopUsage?.samples.count, 2)
        XCTAssertEqual(accounts[1].desktopUsage?.limit("sd")?.utilization, 20)
        XCTAssertNil(accounts[2].desktopUsage)

        // Without Claude Code's organization, the usual Desktop's plan takes the terminal sessions.
        XCTAssertEqual(PlanAccounts.build(folders, claudeCodeOrg: nil).map(\.ownsOtherSessions), [true, false, false])
    }

    func testReadingsCountForThePlanOfTheirSession() {
        let folders = [
            DesktopFolder(folder: "Claude", name: "Claude", samples: [sample(acme, minutesAgo: 60, fh: 10, sd: 40)], sessions: ["acme-tab"]),
            DesktopFolder(folder: "Claude-Globex", name: "Globex", samples: [sample(globex, minutesAgo: 60, fh: 5, sd: 20)], sessions: ["globex-tab"]),
        ]
        let resets = now.addingTimeInterval(3600)
        func reading(_ id: String, _ value: Double, _ session: String?) -> LimitReading {
            LimitReading(id: id, utilization: value, resetsAt: resets, date: now.addingTimeInterval(-60), session: session)
        }
        let accounts = PlanAccounts.estimate(
            PlanAccounts.build(folders, claudeCodeOrg: acme),
            readings: [reading("fh", 33, "terminal"), reading("fh", 77, "globex-tab"), reading("sd", 45, nil)],
            plan: [], now: now
        )
        XCTAssertEqual(accounts[0].usage?.limit("fh")?.utilization, 33)
        XCTAssertEqual(accounts[0].usage?.limit("sd")?.utilization, 45)
        XCTAssertEqual(accounts[1].usage?.limit("fh")?.utilization, 77)
        XCTAssertEqual(accounts[1].usage?.limit("sd")?.utilization, 20)
    }

    func testTotalsSplitByPlan() {
        let folders = [
            DesktopFolder(folder: "Claude", name: "Private", samples: [sample(acme, minutesAgo: 60, fh: 10, sd: 40)], sessions: ["acme-tab"]),
            DesktopFolder(folder: "Claude-Globex", name: "Globex", samples: [sample(globex, minutesAgo: 60, fh: 5, sd: 20)], sessions: ["globex-tab"]),
        ]
        let accounts = PlanAccounts.build(folders, claudeCodeOrg: acme)
        let entries = [ // $4 each
            UsageEntry.fixture(session: "acme-tab", model: "claude-opus-5-5", input: 1_000_000, entrypoint: "claude-desktop", at: now),
            UsageEntry.fixture(session: "terminal", model: "claude-opus-5-5", input: 1_000_000, at: now),
            UsageEntry.fixture(session: "globex-tab", model: "claude-opus-5-5", input: 1_000_000, entrypoint: "claude-desktop", at: now),
            UsageEntry.fixture(session: "bedrock", model: "claude-opus-5-5", input: 1_000_000, backend: .bedrock, at: now),
        ]
        let report = UsageReport.build(
            entries: entries, period: .all, pinned: [], titles: [:], live: [], cloudSurcharge: 0, accounts: accounts, now: now
        )
        XCTAssertEqual(report.accounts[acme]?.planValue ?? 0, 8, accuracy: 0.0001)
        XCTAssertEqual(report.accounts[acme]?.planTokens, 2_000_000)
        XCTAssertEqual(report.accounts[globex]?.planValue ?? 0, 4, accuracy: 0.0001)
        XCTAssertEqual(report.accounts[globex]?.planTokens, 1_000_000)
        // AWS bills Bedrock, not a plan: it adds no plan tokens.
        XCTAssertEqual(report.accounts[acme]?.cloudCost ?? 0, 4, accuracy: 0.0001)
        XCTAssertEqual(report.overall.planValue, 12, accuracy: 0.0001)
        // The Desktop group, split: terminal sessions aren't in it.
        XCTAssertEqual(report.desktopByAccount.map(\.title), ["Claude Desktop · Private", "Claude Desktop · Globex"])
        XCTAssertEqual(report.desktopByAccount.map(\.totals.planTokens), [1_000_000, 1_000_000])
        XCTAssertEqual(report.desktopByAccount.map { $0.children.first?.children.map(\.id) }, [["acme-tab"], ["globex-tab"]])
        XCTAssertEqual(report.desktop.totals.planTokens, 2_000_000)

        // One plan: nothing to split.
        XCTAssertTrue(UsageReport.build(
            entries: entries, period: .all, pinned: [], titles: [:], live: [], cloudSurcharge: 0, accounts: [accounts[0]], now: now
        ).accounts.isEmpty)
        XCTAssertTrue(UsageReport.build(
            entries: entries, period: .all, pinned: [], titles: [:], live: [], cloudSurcharge: 0, accounts: [accounts[0]], now: now
        ).desktopByAccount.isEmpty)
    }

    func testTheUsualDesktopCanBeRenamed() {
        let accounts = [DesktopAccount(name: " Work "), DesktopAccount(name: ""), DesktopAccount(name: "Work")]
        XCTAssertEqual(DesktopFolder.names(for: accounts).map(\.name), ["Claude", "Work"])
        XCTAssertEqual(DesktopFolder.names(for: accounts, usualName: "  ").map(\.name), ["Claude", "Work"])
        XCTAssertEqual(DesktopFolder.names(for: accounts, usualName: " Private ").map(\.folder), ["Claude", "Claude-Work"])
        XCTAssertEqual(DesktopFolder.names(for: accounts, usualName: " Private ").map(\.name), ["Private", "Work"])
    }

    func testTagsStayApart() {
        XCTAssertEqual(PlanAccounts.tags(for: ["Claude", "Work"]), ["C", "W"])
        XCTAssertEqual(PlanAccounts.tags(for: ["Claude", "Cowork"]), ["CL", "CO"])
        XCTAssertEqual(PlanAccounts.tags(for: ["Claude", "Client"]), ["1", "2"])
        XCTAssertEqual(PlanAccounts.tags(for: ["Claude", "!!"]), ["C", "2"])
    }

    func testDesktopFolderFromItsArguments() {
        XCTAssertEqual(DesktopProcess.folder(fromArguments: ["/Applications/Claude.app/Contents/MacOS/Claude"]), "Claude")
        XCTAssertEqual(DesktopProcess.folder(fromArguments: [
            "/Applications/Claude.app/Contents/MacOS/Claude", "--user-data-dir=/Users/me/Library/Application Support/Claude-Acme",
        ]), "Claude-Acme")
        XCTAssertEqual(DesktopProcess.folder(fromArguments: ["Claude", "--user-data-dir", "/tmp/Claude-Globex/"]), "Claude-Globex")
        // Its own arguments, as a check that reading another process's works.
        XCTAssertEqual(DesktopProcess.arguments(of: getpid())?.first.map { URL(fileURLWithPath: $0).lastPathComponent }, "ClaudeWatch")
    }

    func testLiveReadingsKeepTheirSession() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(#"{"five_hour":{"used_percentage":8,"resets_at":"2026-12-18T12:00:00.000Z"}}"#.utf8)
            .write(to: dir.appendingPathComponent("1b9d6bcd-bbfd-4b2d-9b5d-ab8dfbbd4bed.json"))
        XCTAssertEqual(LiveLimitsReader.read(from: dir, prune: false).map(\.session), ["1b9d6bcd-bbfd-4b2d-9b5d-ab8dfbbd4bed"])
    }
}
