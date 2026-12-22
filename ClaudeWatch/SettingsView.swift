import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var store: UsageStore
    let done: () -> Void
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Settings").font(.headline)
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Pinned sessions").font(.subheadline.weight(.semibold))
                Text("Right-click a session in the menu to pin it, or add one with a new session id. A session counts toward a pin if its id matches, or if its name (`claude -n <name>`) equals the label. The ▶ button in the menu starts the session in \(store.terminalApp.title), in its folder, and resumes it once Claude Code has saved it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(store.pinned) { pin in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(pin.label.isEmpty ? "Untitled" : pin.label)
                                .foregroundStyle(pin.label.isEmpty ? .secondary : .primary)
                            Text(Self.summary(pin) ?? (pin.sessionID.isEmpty ? "No session id" : pin.sessionID))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button {
                            edit(pin.id)
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.borderless)
                        .help("Edit label, session id, folder, model and environment")
                        Button {
                            if let copy = store.duplicate(pin.id) { edit(copy) }
                        } label: {
                            Image(systemName: "plus.square.on.square")
                        }
                        .buttonStyle(.borderless)
                        .help("Duplicate: a new session with the same folder, model and environment")
                        Button {
                            store.unpin(pin.id)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove")
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { edit(pin.id) }
                }
                HStack {
                    Button("Add") {
                        let pin = PinnedSession.new()
                        store.pinned.append(pin)
                        edit(pin.id)
                    }
                    .controlSize(.small)
                    Spacer()
                    Picker("Start in", selection: $store.terminalApp) {
                        ForEach(TerminalApp.allCases.filter { $0.isInstalled || $0 == store.terminalApp }) {
                            Text($0.title).tag($0)
                        }
                    }
                    .fixedSize()
                }
            }

            Divider()

            DesktopAccountsView(store: store)

            Divider()

            Picker("Menu bar shows", selection: $store.menuBarDisplay) {
                ForEach(MenuBarDisplay.allCases) { Text($0.title).tag($0) }
            }

            if store.planAccounts.count > 1 {
                Picker("Plan limits of", selection: $store.menuBarAccount) {
                    Text("Active Desktop window").tag("")
                    ForEach(store.planAccounts) { Text($0.name).tag($0.id) }
                }
                .help("Which plan's limits the menu bar shows. Active Desktop window switches to the account of the Claude Desktop window you used last.")
            }

            HStack {
                Text("Bedrock surcharge")
                Spacer()
                TextField("0", value: $store.cloudSurchargePercent, format: .number.precision(.fractionLength(0...1)))
                    .frame(width: 50)
                    .multilineTextAlignment(.trailing)
                Text("%")
            }
            .help("Added to Anthropic list prices for Bedrock requests. Geographic (eu., us., jp. …) and in-region inference profiles cost 10% more than global ones for current Claude models, so set 10 if you use them.")

            HStack {
                Text("Notify when today's AWS cost passes")
                Spacer()
                TextField("off", value: $store.dailyBudget, format: .number.precision(.fractionLength(0...2)))
                    .frame(width: 60)
                    .multilineTextAlignment(.trailing)
                Text("$")
            }
            .help("0 turns the alert off. You get one notification per day.")

            HStack {
                Text("Notify when 5-hour plan usage reaches")
                Spacer()
                TextField("off", value: $store.planAlertPercent, format: .number.precision(.fractionLength(0)))
                    .frame(width: 50)
                    .multilineTextAlignment(.trailing)
                Text("%")
            }
            .help("0 turns the alert off. You get one notification per 5-hour window.")

            HStack {
                Text("Notify when weekly plan usage reaches")
                Spacer()
                TextField("off", value: $store.weeklyAlertPercent, format: .number.precision(.fractionLength(0)))
                    .frame(width: 50)
                    .multilineTextAlignment(.trailing)
                Text("%")
            }
            .help("0 turns the alert off. You get one notification per week.")

            Toggle("Notify when Claude Desktop pauses its readings", isOn: $store.desktopPausedAlert)
                .toggleStyle(.checkbox)
                .help("Claude Desktop stops recording plan usage when its menu bar icon wasn't opened for a day. The notification reminds you to click it, at most once a day, and only while Desktop runs and there's no recent reading from Claude Code either.")

            if store.hasAlerts && !store.notificationsAllowed {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "bell.slash").foregroundStyle(.orange)
                    Text("Notifications are off for ClaudeWatch.").font(.callout)
                    Button("Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.link)
                }
            }

            Divider()

            LiveLimitsSetupView(lastReading: store.liveLimitsUpdated)

            Divider()

            Toggle(
                "Launch at login",
                isOn: Binding(get: { store.launchAtLogin }, set: { store.setLaunchAtLogin($0) })
            )
            .toggleStyle(.checkbox)

            Divider()

            HStack {
                Text(Self.version).font(.caption).foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 12) {
                    Link("Buy Me a Coffee", destination: URL(string: "https://buymeacoffee.com/idiotentruppe")!)
                    Link("PayPal", destination: URL(string: "https://paypal.me/idiotentruppe")!)
                    Link("GitHub", destination: URL(string: "https://github.com/bombadiltom/ClaudeWatch")!)
                }
                .font(.caption)
            }
        }
    }

    /// "ClaudeWatch 1.4 (52)"
    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "ClaudeWatch \(short) (\(build))"
    }

    /// "~/Projects/acme · eu.anthropic.claude-opus-5-5 · 3 environment lines" for a collapsed pin.
    static func summary(_ pin: PinnedSession) -> String? {
        var parts: [String] = []
        if let folder = pin.folder, !folder.isEmpty { parts.append(UsageReport.displayPath(folder)) }
        if let model = pin.model, !model.isEmpty { parts.append(model) }
        let lines = (pin.environment ?? "").split(whereSeparator: \.isNewline)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        if lines > 0 { parts.append(lines == 1 ? "1 environment line" : "\(lines) environment lines") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Opens the pin's editor window. The app has no Dock icon, so it has to come forward first.
    private func edit(_ id: PinnedSession.ID) {
        NSApp.activate()
        openWindow(id: PinEditorView.windowID, value: id)
    }
}

/// Other Claude Desktop logins, started from the menu's Desktop accounts section.
struct DesktopAccountsView: View {
    @Bindable var store: UsageStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Claude Desktop accounts").font(.subheadline.weight(.semibold))
            Text("The ▶ buttons under Desktop accounts in the menu start Claude Desktop. Add another account to run a second Desktop next to it, with its own login: it keeps its data in a folder of its own. The menu shows each account's plan limits, and its plan tokens and their value. Desktop doesn't officially support this, so an update could break it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                row(title: TextField("Claude", text: $store.usualDesktopName), folder: "~/Library/Application Support/Claude", account: nil)
                // Lines its field up with the accounts', which have a remove button.
                Image(systemName: "minus.circle").hidden()
            }
            ForEach(store.desktopAccounts) { account in
                HStack(spacing: 8) {
                    row(
                        title: TextField("Name, e.g. Work", text: name(account.id)),
                        folder: DesktopLauncher.folderName(for: account.name).map { "~/Library/Application Support/\($0)" } ?? "Needs a name",
                        account: account
                    )
                    Button {
                        store.desktopAccounts.removeAll { $0.id == account.id }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove from ClaudeWatch. Its data folder and login stay.")
                }
            }
            Button("Add") { store.desktopAccounts.append(DesktopAccount(name: "")) }
                .controlSize(.small)
        }
    }

    private func row<Title: View>(title: Title, folder: String, account: DesktopAccount?) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                title
                Text(folder).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Button {
                store.startDesktop(account)
            } label: {
                Image(systemName: "play.circle")
            }
            .buttonStyle(.borderless)
            .disabled(account.map { DesktopLauncher.folderName(for: $0.name) == nil } ?? false)
            .help("Start this Desktop, or bring it forward")
        }
    }

    /// By id, not index: removing an account must not leave a field reading a stale index.
    private func name(_ id: DesktopAccount.ID) -> Binding<String> {
        Binding(
            get: { store.desktopAccounts.first { $0.id == id }?.name ?? "" },
            set: { value in
                guard let index = store.desktopAccounts.firstIndex(where: { $0.id == id }) else { return }
                store.desktopAccounts[index].name = value
            }
        )
    }
}

/// Sets up the two ways Claude Code hands ClaudeWatch the exact plan limits: the plugin (every
/// session, Desktop's Code tab included, see `PluginSetup`) and the status line (terminal sessions,
/// see `StatusLineSetup`). Only ever on a click: both change Claude Code's settings, not ClaudeWatch's.
struct LiveLimitsSetupView: View {
    let lastReading: Date?
    var setup = StatusLineSetup()
    var plugin = PluginSetup()
    @State private var state: StatusLineSetup.State?
    @State private var pluginState: PluginSetup.State?
    @State private var pluginBusy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Live plan limits").font(.subheadline.weight(.semibold))
            Text("Claude Code gets your exact plan limits, Desktop chats and Cowork included, with every response. Either of these hands them to ClaudeWatch. \(readingText)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            row("Claude Code plugin", caption: pluginExplanation) {
                if pluginBusy {
                    ProgressView().controlSize(.small)
                } else if pluginState == .setUp {
                    Button("Remove") { runPlugin { [plugin] in try plugin.remove() } }.controlSize(.small)
                } else if pluginState == .notSetUp {
                    Button("Set Up") { runPlugin { [plugin] in try plugin.install() } }.controlSize(.small)
                }
            }

            row("Status line", caption: statusLineExplanation) {
                switch state {
                case .setUp:
                    Button("Remove") { run(setup.remove) }.controlSize(.small)
                case .notSetUp, .otherStatusLine:
                    Button("Set Up") { run(setup.install) }.controlSize(.small)
                case .unreadable, nil:
                    EmptyView()
                }
            }

            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            state = setup.state()
            pluginState = plugin.state()
        }
    }

    private func row<Buttons: View>(_ title: String, caption: String, @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.callout)
                Spacer()
                buttons()
            }
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
    }

    private var readingText: String {
        guard let lastReading else {
            if case .setUp = state { return "The first reading comes with the next response." }
            return pluginState == .setUp ? "The first reading comes with the next response." : ""
        }
        return "Last reading \(Self.time(lastReading))."
    }

    private var pluginExplanation: String {
        pluginState == .setUp
            ? "Runs in every Claude Code session, Claude Desktop's Code tab included."
            : "Runs in every Claude Code session, Claude Desktop's Code tab included. Set Up installs it with the claude command, from a copy in ~/.claude/claudewatch-plugin/."
    }

    private var statusLineExplanation: String {
        switch state {
        case .setUp(let wrapping):
            let yours = wrapping.map { " Your own status line (“\(Self.short($0))”) keeps running." } ?? ""
            return "Shows the folder and the limits under the prompt in terminal sessions.\(yours)"
        case .otherStatusLine(let command):
            return "Shows the limits in terminal sessions. Set Up adds ClaudeWatch's script to ~/.claude/settings.json and keeps your status line (“\(Self.short(command))”) running."
        case .unreadable:
            return "ClaudeWatch can't read ~/.claude/settings.json (or its status line has no command), so it can't set up the status line. Its README shows how to set it up by hand."
        case .notSetUp, nil:
            return "Shows the folder and the limits under the prompt in terminal sessions. Set Up copies ClaudeWatch's script to ~/.claude/ and adds it to ~/.claude/settings.json."
        }
    }

    private func run(_ action: () throws -> Void) {
        do {
            try action()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        state = setup.state()
    }

    /// The plugin runs `claude`, which takes a few seconds, so off the main thread.
    private func runPlugin(_ action: @escaping @Sendable () throws -> Void) {
        pluginBusy = true
        let plugin = plugin
        Task {
            let message = await Task.detached { () -> String? in
                do {
                    try action()
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            error = message
            pluginState = plugin.state()
            pluginBusy = false
        }
    }

    private static func short(_ command: String) -> String {
        command.count > 48 ? command.prefix(47) + "…" : command
    }

    /// "14:51" today, "Mon 14:51" on another day.
    private static func time(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}
