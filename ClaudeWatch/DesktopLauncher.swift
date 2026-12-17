import AppKit

/// Another Claude Desktop login: Desktop started with a data folder of its own,
/// `~/Library/Application Support/Claude-<name>`. The folder holds the login, so renaming the account
/// starts a fresh, logged-out instance.
struct DesktopAccount: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
}

/// Starts Claude Desktop, the usual instance or one for another account, like
/// `open -n -a Claude --args --user-data-dir=<folder>`.
///
/// Every start is a new process. Desktop allows one instance per data folder, so starting one that
/// is already running brings it forward instead. The data folder switch is Chromium's: Desktop
/// doesn't document it, and an update could stop honouring it.
enum DesktopLauncher {
    static let bundleID = "com.anthropic.claudefordesktop"

    enum LaunchError: LocalizedError {
        case notInstalled
        case noName

        var errorDescription: String? {
            switch self {
            case .notInstalled: "Claude Desktop isn't installed."
            case .noName: "The account has no name, so it has no data folder."
            }
        }
    }

    static var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }

    static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    /// "Claude-Work" for "Work"; nil for a name that leaves nothing usable.
    static func folderName(for name: String) -> String? {
        let cleaned = name
            .components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined()
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? nil : "Claude-\(cleaned)"
    }

    static func dataFolder(for account: DesktopAccount, in base: URL = applicationSupport) -> URL? {
        folderName(for: account.name).map { base.appendingPathComponent($0, isDirectory: true) }
    }

    /// The command-line arguments for an account; none for the usual instance.
    static func arguments(for account: DesktopAccount?, in base: URL = applicationSupport) throws -> [String] {
        guard let account else { return [] }
        guard let folder = dataFolder(for: account, in: base) else { throw LaunchError.noName }
        return ["--user-data-dir=\(folder.path)"]
    }

    @MainActor
    static func start(_ account: DesktopAccount?) async throws {
        guard let appURL else { throw LaunchError.notInstalled }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = try arguments(for: account)
        try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
    }
}
