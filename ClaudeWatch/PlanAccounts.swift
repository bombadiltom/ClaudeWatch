import Darwin
import Foundation

/// What one Claude Desktop data folder says about its login (see `DesktopLauncher`).
struct DesktopFolder: Sendable, Equatable {
    /// "Claude" for the usual Desktop, "Claude-Work" for another account.
    var folder: String
    /// The name the menu shows: the usual Desktop's ("Claude" unless renamed), or the account's.
    var name: String
    /// Desktop's plan samples (`plan-usage-history.json`).
    var samples: [OrgSample] = []
    /// Claude Code session ids of its Code tab.
    var sessions: Set<String> = []

    /// The organization of the newest sample: who is logged in, as far as the folder tells.
    var org: String? { samples.max { $0.sample.date < $1.sample.date }?.org }

    static let usual = "Claude"

    /// The usual Desktop's folder and one per account with a usable name, each once. `usualName`
    /// names the usual Desktop; empty means "Claude".
    static func names(for accounts: [DesktopAccount], usualName: String = "") -> [(folder: String, name: String)] {
        let usualName = usualName.trimmingCharacters(in: .whitespaces)
        var result = [(folder: usual, name: usualName.isEmpty ? usual : usualName)]
        for account in accounts {
            guard let folder = DesktopLauncher.folderName(for: account.name),
                  !result.contains(where: { $0.folder == folder })
            else { continue }
            result.append((folder, account.name.trimmingCharacters(in: .whitespaces)))
        }
        return result
    }
}

/// One plan: a Claude organization, with the Desktop folders logged in to it. Folders logged in to
/// the same organization share one plan, so they are one account here.
struct PlanAccount: Identifiable, Sendable, Equatable {
    /// The organization id, or "folder:<folder>" while its Desktop hasn't saved a sample.
    var id: String
    var name: String
    var folders: [String]
    /// Claude Code sessions its Desktops started.
    var sessions: Set<String> = []
    /// True for the plan Claude Code in the terminal is logged in to: sessions no Desktop started
    /// count against it.
    var ownsOtherSessions = false
    /// Desktop's samples of this organization, from all its folders.
    var desktopUsage: PlanUsage?
    /// `desktopUsage` brought up to date (see `PlanEstimator`).
    var usage: PlanUsage?
    /// One or two letters for the menu bar, e.g. "W" for Work.
    var tag = ""

    /// Whether a reading or request of this session counts against this plan. `claimed` holds the
    /// sessions any Desktop started.
    func owns(session: String?, claimed: Set<String>) -> Bool {
        guard let session, claimed.contains(session) else { return ownsOtherSessions }
        return sessions.contains(session)
    }
}

enum PlanAccounts {
    /// The plans of the given Desktop folders, in the folders' order. `claudeCodeOrg` is the
    /// organization Claude Code in the terminal is logged in to; without it, or if no folder is
    /// logged in to it, the first folder's plan owns the terminal sessions.
    static func build(_ folders: [DesktopFolder], claudeCodeOrg: String?) -> [PlanAccount] {
        var accounts: [PlanAccount] = []
        for folder in folders {
            let id = folder.org ?? "folder:\(folder.folder)"
            if let index = accounts.firstIndex(where: { $0.id == id }) {
                accounts[index].folders.append(folder.folder)
                accounts[index].sessions.formUnion(folder.sessions)
            } else {
                accounts.append(PlanAccount(id: id, name: folder.name, folders: [folder.folder], sessions: folder.sessions))
            }
        }
        if let owner = accounts.firstIndex(where: { $0.id == claudeCodeOrg }) ?? accounts.indices.first {
            accounts[owner].ownsOtherSessions = true
        }
        for index in accounts.indices {
            let org: String? = accounts[index].id.hasPrefix("folder:") ? nil : accounts[index].id
            let samples = folders.filter { accounts[index].folders.contains($0.folder) }.flatMap(\.samples)
            accounts[index].desktopUsage = PlanUsageReader.usage(from: samples.filter { $0.org == org })
        }
        let tags = tags(for: accounts.map(\.name))
        for index in accounts.indices { accounts[index].tag = tags[index] }
        return accounts
    }

    /// The id of the plan a session's requests count against: the one whose Desktop started it, else
    /// the one that owns the other sessions.
    static func owner(of session: String, in accounts: [PlanAccount], claimed: Set<String>) -> String? {
        accounts.first { $0.owns(session: session, claimed: claimed) }?.id
    }

    /// Brings each plan up to date with the readings and requests of its own sessions.
    static func estimate(
        _ accounts: [PlanAccount], readings: [LimitReading], plan: [PlanEstimator.Usage], now: Date = .now
    ) -> [PlanAccount] {
        let claimed = accounts.reduce(into: Set<String>()) { $0.formUnion($1.sessions) }
        return accounts.map { account in
            var account = account
            account.usage = PlanEstimator.estimate(
                account.desktopUsage,
                plan: plan.filter { account.owns(session: $0.session, claimed: claimed) },
                readings: readings.filter { account.owns(session: $0.session, claimed: claimed) },
                now: now
            )
            return account
        }
    }

    /// The first letter of each name, or the first two where first letters repeat, or the position.
    static func tags(for names: [String]) -> [String] {
        func initials(_ length: Int) -> [String] {
            names.enumerated().map { index, name in
                let letters = name.filter { $0.isLetter || $0.isNumber }
                return letters.isEmpty ? "\(index + 1)" : String(letters.prefix(length)).uppercased()
            }
        }
        for length in [1, 2] {
            let tags = initials(length)
            if Set(tags).count == tags.count { return tags }
        }
        return names.indices.map { "\($0 + 1)" }
    }
}

/// Which Desktop data folder a running Claude Desktop process uses, from its command line.
enum DesktopProcess {
    /// "Claude" for the usual instance, "Claude-Work" for one started with `--user-data-dir`.
    static func folder(of pid: pid_t) -> String? {
        arguments(of: pid).map(folder(fromArguments:))
    }

    static func folder(fromArguments arguments: [String]) -> String {
        for (index, argument) in arguments.enumerated() {
            var path: String?
            if argument.hasPrefix("--user-data-dir=") {
                path = String(argument.dropFirst("--user-data-dir=".count))
            } else if argument == "--user-data-dir", index + 1 < arguments.count {
                path = arguments[index + 1]
            }
            if let path, !path.isEmpty {
                return URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.lastPathComponent
            }
        }
        return DesktopFolder.usual
    }

    /// A process's arguments, argv[0] included (`KERN_PROCARGS2`, as `ps` reads them).
    static func arguments(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        let argc = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var index = MemoryLayout<Int32>.size
        // The executable path, then NUL padding, then the arguments.
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var arguments: [String] = []
        while arguments.count < argc, index < size {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            arguments.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return arguments
    }
}
