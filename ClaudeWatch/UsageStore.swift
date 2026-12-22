import AppKit
import Observation
import ServiceManagement
@preconcurrency import UserNotifications

enum MenuBarDisplay: String, CaseIterable, Identifiable {
    case planAndCloud, plan
    case cloud = "cloudToday"
    case iconOnly

    var id: String { rawValue }
    var title: String {
        switch self {
        case .planAndCloud: "Plan limits + AWS cost"
        case .plan: "Plan limits"
        case .cloud: "AWS cost"
        case .iconOnly: "Icon only"
        }
    }
}

@MainActor
@Observable
final class UsageStore {
    static let scanInterval: TimeInterval = 30
    /// Plan limits change with every request anywhere on the account, and their sources are two
    /// small files, so they're re-read more often than the transcripts.
    static let planInterval: TimeInterval = 5

    private(set) var report = UsageReport.empty
    /// AWS cost of each period, for the menu bar (which shows the selected period).
    private(set) var cloudCostByPeriod: [Period: Double] = [:]
    private(set) var isScanning = false
    private(set) var hasScanned = false
    private(set) var lastUpdated: Date?
    /// Each plan: the usual Desktop's, and one per other Desktop account logged in to another
    /// organization (see `PlanAccounts`).
    private(set) var planAccounts: [PlanAccount] = []
    /// The plan the menu bar shows: the chosen one, or the one of the Desktop window last active.
    var shownAccount: PlanAccount? {
        planAccounts.first { $0.id == menuBarAccount }
            ?? planAccounts.first { $0.folders.contains(activeDesktopFolder) }
            ?? planAccounts.first
    }
    /// Plan utilization of the shown plan from Claude Desktop or Claude Code's own readings, brought
    /// up to date with the Claude Code usage since (see `PlanEstimator`); nil if neither has
    /// recorded any.
    var planUsage: PlanUsage? { shownAccount?.usage }
    /// What each Desktop data folder holds: plan samples and Code-tab sessions.
    private var desktopFolders: [DesktopFolder] = []
    /// The organization Claude Code in the terminal is logged in to.
    private var claudeCodeOrg: String?
    /// Limits Claude Code saw, from the plugin or the status line (see `LiveLimitsReader`).
    private var liveReadings: [LimitReading] = []
    /// When the plugin or the status line last saved the limits, for Settings.
    var liveLimitsUpdated: Date? { liveReadings.map(\.date).max() }
    /// When Claude Desktop paused its plan usage samples, from its log (see `DesktopSampling`).
    private(set) var desktopPausedSince: Date?
    private var desktopLog = DesktopSampling.Reader()
    private var desktopLogChecked = Date.distantPast
    /// The last week's plan requests, kept between scans for `refreshPlan`.
    private var planRequestCache: [PlanEstimator.Usage] = []
    private var isReadingPlan = false
    private(set) var notificationsAllowed = true
    private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled

    var period: Period {
        didSet { defaults.set(period.rawValue, forKey: Keys.period); rebuild() }
    }

    var pinned: [PinnedSession] {
        didSet { save(pinned, forKey: Keys.pinned); rebuild() }
    }

    /// Extra charge on Bedrock/Vertex requests over Anthropic list price, in percent.
    var cloudSurchargePercent: Double {
        didSet { defaults.set(cloudSurchargePercent, forKey: Keys.surcharge); rebuild() }
    }

    var menuBarDisplay: MenuBarDisplay {
        didSet { defaults.set(menuBarDisplay.rawValue, forKey: Keys.display) }
    }

    /// Where pinned sessions start (see `SessionLauncher`).
    var terminalApp: TerminalApp {
        didSet { defaults.set(terminalApp.rawValue, forKey: Keys.terminal) }
    }

    /// Other Claude Desktop logins, each started with a data folder of its own (see `DesktopLauncher`).
    var desktopAccounts: [DesktopAccount] {
        didSet {
            save(desktopAccounts, forKey: Keys.desktopAccounts)
            if desktopAccounts.map(\.name) != oldValue.map(\.name) { refresh() }
        }
    }

    /// What the menu calls the usual Desktop, e.g. "Private"; empty for "Claude".
    var usualDesktopName: String {
        didSet {
            defaults.set(usualDesktopName, forKey: Keys.usualDesktopName)
            rebuild()
        }
    }

    var usualDesktopTitle: String { DesktopFolder.names(for: [], usualName: usualDesktopName)[0].name }

    /// The plan the menu bar shows: an account id, or "" to follow the Desktop window last active.
    var menuBarAccount: String {
        didSet { defaults.set(menuBarAccount, forKey: Keys.menuBarAccount) }
    }

    /// The data folder of the Desktop window last active, e.g. "Claude-Work".
    private(set) var activeDesktopFolder: String {
        didSet { defaults.set(activeDesktopFolder, forKey: Keys.activeDesktopFolder) }
    }

    /// Notify once a day when today's AWS cost passes this many dollars. 0 turns it off.
    var dailyBudget: Double {
        didSet {
            defaults.set(dailyBudget, forKey: Keys.budget)
            if dailyBudget > 0 { requestNotificationPermission() }
            evaluateBudget()
        }
    }

    /// Notify when the 5-hour plan usage reaches this percentage. 0 turns it off.
    var planAlertPercent: Double {
        didSet {
            defaults.set(planAlertPercent, forKey: Keys.planAlert)
            if planAlertPercent > 0 { requestNotificationPermission() }
            evaluatePlanAlert()
        }
    }

    /// Notify when the weekly plan usage reaches this percentage. 0 turns it off.
    var weeklyAlertPercent: Double {
        didSet {
            defaults.set(weeklyAlertPercent, forKey: Keys.weeklyAlert)
            if weeklyAlertPercent > 0 { requestNotificationPermission() }
            evaluatePlanAlert()
        }
    }

    /// Remind the user to click Claude Desktop's menu bar icon when Desktop paused its readings.
    var desktopPausedAlert: Bool {
        didSet {
            defaults.set(desktopPausedAlert, forKey: Keys.desktopPausedAlert)
            if desktopPausedAlert { requestNotificationPermission() }
            evaluateDesktopPaused()
        }
    }

    private let scanner = TranscriptScanner()
    private var scan = ScanResult(entries: [], titles: [:])
    private var factors: [String: Double] = [:]
    private var live: [LiveSession] = []
    private var desktopTitles: [String: String] = [:]
    private var timers: [Timer] = []
    private let notificationDelegate = NotificationDelegate()

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.pinned),
           let stored = try? JSONDecoder().decode([PinnedSession].self, from: data) {
            pinned = stored
        } else {
            pinned = []
        }
        if let data = defaults.data(forKey: Keys.desktopAccounts),
           let stored = try? JSONDecoder().decode([DesktopAccount].self, from: data) {
            desktopAccounts = stored
        } else {
            desktopAccounts = []
        }
        period = Period(rawValue: defaults.string(forKey: Keys.period) ?? "") ?? .today
        cloudSurchargePercent = defaults.double(forKey: Keys.surcharge)
        menuBarDisplay = MenuBarDisplay(rawValue: defaults.string(forKey: Keys.display) ?? "") ?? .planAndCloud
        terminalApp = TerminalApp(rawValue: defaults.string(forKey: Keys.terminal) ?? "") ?? .terminal
        usualDesktopName = defaults.string(forKey: Keys.usualDesktopName) ?? ""
        menuBarAccount = defaults.string(forKey: Keys.menuBarAccount) ?? ""
        activeDesktopFolder = defaults.string(forKey: Keys.activeDesktopFolder) ?? DesktopFolder.usual
        dailyBudget = defaults.double(forKey: Keys.budget)
        planAlertPercent = defaults.object(forKey: Keys.planAlert) as? Double ?? 80
        weeklyAlertPercent = defaults.object(forKey: Keys.weeklyAlert) as? Double ?? 80
        desktopPausedAlert = defaults.object(forKey: Keys.desktopPausedAlert) as? Bool ?? true

        UNUserNotificationCenter.current().delegate = notificationDelegate
        Task { await updateNotificationStatus() }
        if hasAlerts { requestNotificationPermission() }

        refresh()
        timers.append(Timer.scheduledTimer(withTimeInterval: Self.scanInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
        timers.append(Timer.scheduledTimer(withTimeInterval: Self.planInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPlan() }
        })
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == DesktopLauncher.bundleID
            else { return }
            let pid = app.processIdentifier
            Task { @MainActor in self?.desktopActivated(pid: pid) }
        }
        if let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == DesktopLauncher.bundleID {
            desktopActivated(pid: app.processIdentifier)
        }
    }

    /// A Claude Desktop window came to the front: the menu bar follows its plan, if it's one of the
    /// accounts set up here.
    private func desktopActivated(pid: pid_t) {
        guard let folder = DesktopProcess.folder(of: pid),
              DesktopFolder.names(for: desktopAccounts).contains(where: { $0.folder == folder }),
              folder != activeDesktopFolder
        else { return }
        activeDesktopFolder = folder
        evaluatePlanAlert()
    }

    // MARK: - Refreshing

    func refresh() {
        guard !isScanning else { return }
        isScanning = true
        let names = DesktopFolder.names(for: desktopAccounts, usualName: usualDesktopName).map { DesktopFolder(folder: $0.folder, name: $0.name) }
        let readOrg = names.count > 1
        Task {
            let result = await scanner.scan()
            let (live, folders, titles, org, factors, readings) = await Task.detached(priority: .utility) {
                var titles: [String: String] = [:]
                let folders = names.map { folder in
                    var folder = folder
                    let sessions = SessionDirectory.desktopSessions(in: Self.url(of: folder.folder))
                    titles.merge(sessions.filter { !$0.value.isEmpty }) { first, _ in first }
                    folder.sessions = Set(sessions.keys)
                    folder.samples = PlanUsageReader.samples(from: Self.planFile(of: folder.folder))
                    return folder
                }
                return (SessionDirectory.liveSessions(), folders, titles, readOrg ? SessionDirectory.claudeCodeOrg() : nil,
                        SideRequests.factors(entries: result.entries, snapshots: result.snapshots),
                        LiveLimitsReader.read(prune: !Self.isTesting))
            }.value
            self.scan = result
            self.desktopFolders = folders
            self.claudeCodeOrg = org
            self.liveReadings = readings
            self.factors = factors
            self.live = live
            self.desktopTitles = titles
            self.isScanning = false
            self.hasScanned = true
            self.lastUpdated = .now
            self.rebuild()
        }
    }

    private func rebuild() {
        let titles = scan.titles.merging(desktopTitles) { _, desktop in desktop }
        let surcharge = cloudSurchargePercent / 100
        report = UsageReport.build(
            entries: scan.entries, period: period, pinned: pinned, titles: titles, live: live,
            cloudSurcharge: surcharge, factors: factors, accounts: namedAccounts()
        )
        cloudCostByPeriod = UsageReport.cloudCosts(entries: scan.entries, cloudSurcharge: surcharge, factors: factors)
        planRequestCache = planRequests()
        updatePlanUsage()
        evaluateBudget()
    }

    /// Re-reads only the plan limits: Desktop's samples and Claude Code's readings.
    func refreshPlan() {
        guard hasScanned, !isScanning, !isReadingPlan else { return }
        isReadingPlan = true
        // Desktop's log is larger and says little that's new, so once a minute.
        let readLog = Date.now.timeIntervalSince(desktopLogChecked) > 60 && !Self.isTesting
        if readLog { desktopLogChecked = .now }
        let folders = desktopFolders
        let desktopLog = desktopLog
        Task {
            let (folders, readings, log) = await Task.detached(priority: .utility) {
                var log = desktopLog
                if readLog { log.update() }
                return (folders.map { folder in
                    var folder = folder
                    folder.samples = PlanUsageReader.samples(from: Self.planFile(of: folder.folder))
                    return folder
                 },
                 LiveLimitsReader.read(prune: false), log)
            }.value
            self.isReadingPlan = false
            self.desktopFolders = folders
            self.liveReadings = readings
            self.desktopLog = log
            if self.desktopPausedSince != log.pausedSince { self.desktopPausedSince = log.pausedSince }
            // Even without new readings, a window may just have reset.
            self.updatePlanUsage()
            if readLog { self.evaluateDesktopPaused() }
        }
    }

    /// The plans of the folders as last read, with the current names: a rename shows before the
    /// next read of the folders.
    private func namedAccounts() -> [PlanAccount] {
        let names = Dictionary(uniqueKeysWithValues: DesktopFolder.names(for: desktopAccounts, usualName: usualDesktopName))
        let folders = desktopFolders.map { folder in
            var folder = folder
            folder.name = names[folder.folder] ?? folder.name
            return folder
        }
        return PlanAccounts.build(folders, claudeCodeOrg: claudeCodeOrg)
    }

    private func updatePlanUsage() {
        let accounts = PlanAccounts.estimate(
            namedAccounts(),
            readings: scan.limitReadings + liveReadings, plan: planRequestCache
        )
        if planAccounts != accounts { planAccounts = accounts }
        evaluatePlanAlert()
    }

    private nonisolated static func url(of folder: String) -> URL {
        DesktopLauncher.applicationSupport.appendingPathComponent(folder, isDirectory: true)
    }

    private nonisolated static func planFile(of folder: String) -> URL {
        url(of: folder).appendingPathComponent("plan-usage-history.json")
    }

    private nonisolated static var isTesting: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// The last week's plan (non-cloud) requests with their API value, for `PlanEstimator`.
    private func planRequests(now: Date = .now) -> [PlanEstimator.Usage] {
        let since = now.addingTimeInterval(-7 * 86_400)
        return scan.entries.compactMap { entry in
            guard !entry.backend.isCloudBilled, entry.timestamp > since else { return nil }
            let value = (Pricing.cost(of: entry) ?? 0) * (factors[entry.messageID] ?? 1)
            return PlanEstimator.Usage(date: entry.timestamp, value: value, session: entry.sessionID)
        }
    }

    // MARK: - Settings

    func pin(sessionID: String, label: String) {
        guard !pinned.contains(where: { $0.sessionID.caseInsensitiveCompare(sessionID) == .orderedSame }) else { return }
        pinned.append(PinnedSession(label: label, sessionID: sessionID))
    }

    /// A copy of the pin with a fresh session id, right after it: same folder, model and environment.
    @discardableResult
    func duplicate(_ id: PinnedSession.ID) -> PinnedSession.ID? {
        guard let index = pinned.firstIndex(where: { $0.id == id }) else { return nil }
        let original = pinned[index]
        var copy = PinnedSession.new(label: original.label.isEmpty ? "" : "\(original.label) copy")
        copy.folder = original.folder
        copy.model = original.model
        copy.environment = original.environment
        pinned.insert(copy, at: index + 1)
        return copy.id
    }

    func unpin(_ id: PinnedSession.ID) {
        pinned.removeAll { $0.id == id }
    }

    /// Starts Claude Desktop, the usual instance (nil) or another account's, or says why it can't.
    func startDesktop(_ account: DesktopAccount?) {
        Task {
            do {
                try await DesktopLauncher.start(account)
            } catch {
                let alert = NSAlert()
                alert.messageText = "ClaudeWatch couldn't start Claude Desktop\(account.map { " for “\($0.name)”" } ?? "")"
                alert.informativeText = error.localizedDescription
                NSApp.activate()
                alert.runModal()
            }
        }
    }

    /// Starts the pinned session in the chosen terminal, or says why it can't.
    func start(_ id: PinnedSession.ID) {
        guard let pin = pinned.first(where: { $0.id == id }) else { return }
        do {
            try SessionLauncher.launch(pin, in: terminalApp)
        } catch {
            let alert = NSAlert()
            alert.messageText = "ClaudeWatch couldn't start “\(pin.label.isEmpty ? "the session" : pin.label)”"
            alert.informativeText = error.localizedDescription
            NSApp.activate()
            alert.runModal()
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("ClaudeWatch: launch-at-login change failed: \(error)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: - Budget alert

    private func evaluateBudget() {
        let today = cloudCostByPeriod[.today] ?? 0
        guard dailyBudget > 0, hasScanned, today >= dailyBudget else { return }
        let day = Self.dayKey(.now)
        guard defaults.string(forKey: Keys.budgetAlertDay) != day else { return }
        defaults.set(day, forKey: Keys.budgetAlertDay)

        let content = UNMutableNotificationContent()
        content.title = "AWS spend today: \(Format.money(today))"
        content.body = "Your Claude Code sessions on Bedrock passed your daily budget of \(Format.money(dailyBudget))."
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "budget-\(day)", content: content, trigger: nil)
        )
    }

    // MARK: - Plan alerts

    /// Notifies once when the 5-hour or weekly usage reaches its threshold, and again only after it
    /// has dropped below (a new window).
    /// Each plan has alerts of its own; the first keeps the keys from before there were several.
    private func evaluatePlanAlert() {
        for (index, account) in planAccounts.enumerated() {
            guard let usage = account.usage else { continue }
            let suffix = index == 0 ? "" : "-\(account.id)"
            let plan = planAccounts.count > 1 ? account.name : nil
            alert(
                usage: usage.fiveHour(), threshold: planAlertPercent, firedKey: Keys.planAlertFired + suffix,
                name: "5-hour", plan: plan, resetsAt: usage.limit(PlanUsageReader.fiveHour)?.resetsAt
            )
            alert(
                usage: usage.limit(PlanUsageReader.weekly)?.utilization, threshold: weeklyAlertPercent,
                firedKey: Keys.weeklyAlertFired + suffix, name: "weekly", plan: plan, resetsAt: nil
            )
        }
    }

    private func alert(usage: Double?, threshold: Double, firedKey: String, name: String, plan: String?, resetsAt: Date?) {
        guard threshold > 0, let usage else { return }
        let fired = defaults.bool(forKey: firedKey)
        if usage < threshold {
            if fired { defaults.set(false, forKey: firedKey) }
            return
        }
        guard !fired else { return }
        defaults.set(true, forKey: firedKey)

        let content = UNMutableNotificationContent()
        content.title = "\(plan.map { "\($0): " } ?? "")\(name.prefix(1).uppercased() + name.dropFirst()) plan usage at \(Int(usage.rounded()))%"
        if let resetsAt {
            content.body = "The window resets at about \(resetsAt.formatted(date: .omitted, time: .shortened))."
        } else {
            content.body = "You've passed \(Int(threshold))% of your plan's \(name) limit."
        }
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "\(firedKey)-\(Int(Date.now.timeIntervalSince1970))", content: content, trigger: nil)
        )
    }

    // MARK: - Desktop paused alert

    private func evaluateDesktopPaused() {
        guard desktopPausedAlert, let since = desktopPausedSince else { return }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: DesktopLauncher.bundleID).compactMap { app in
            DesktopProcess.folder(of: app.processIdentifier).map { DesktopSampling.Running(folder: $0, launched: app.launchDate) }
        }
        var reminded = defaults.dictionary(forKey: Keys.desktopPausedReminded) as? [String: Date] ?? [:]
        let plans = DesktopSampling.plansToRemind(pausedSince: since, running: running, accounts: planAccounts, reminded: reminded)
        guard !plans.isEmpty else { return }
        for plan in plans {
            reminded[plan.id] = .now
            let content = UNMutableNotificationContent()
            content.title = "Click Claude Desktop's menu bar icon"
            content.body = PlanUsageView.pausedReminder(since: since, plan: planAccounts.count > 1 ? plan.name : nil)
            content.sound = .default
            // The same identifier each time, so a new reminder replaces an old one.
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: "desktop-paused-\(plan.id)", content: content, trigger: nil)
            )
        }
        defaults.set(reminded, forKey: Keys.desktopPausedReminded)
    }

    /// Whether any notification is turned on.
    var hasAlerts: Bool {
        dailyBudget > 0 || planAlertPercent > 0 || weeklyAlertPercent > 0 || desktopPausedAlert
    }

    private static func dayKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    private func requestNotificationPermission() {
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            await updateNotificationStatus()
        }
    }

    private func updateNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationsAllowed = settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
            || settings.authorizationStatus == .notDetermined
    }

    private func save<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    private enum Keys {
        static let pinned = "pinnedSessions"
        static let surcharge = "cloudSurchargePercent"
        static let display = "menuBarDisplay"
        static let terminal = "terminalApp"
        static let desktopAccounts = "desktopAccounts"
        static let menuBarAccount = "menuBarAccount"
        static let usualDesktopName = "usualDesktopName"
        static let activeDesktopFolder = "activeDesktopFolder"
        static let budget = "dailyBudget"
        static let budgetAlertDay = "budgetAlertDay"
        static let period = "period"
        static let planAlert = "planAlertPercent"
        static let planAlertFired = "planAlertFired"
        static let weeklyAlert = "weeklyAlertPercent"
        static let weeklyAlertFired = "weeklyAlertFired"
        static let desktopPausedAlert = "desktopPausedAlert"
        static let desktopPausedReminded = "desktopPausedReminded"
    }
}

/// Shows banners even if the app happens to be active.
private final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

enum Format {
    static func money(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(value >= 100 ? 0 : 2)))
    }

    static func tokens(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
    }
}
