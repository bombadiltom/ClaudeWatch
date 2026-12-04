import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var store: UsageStore
    let done: () -> Void
    /// Pins showing their folder, model and environment fields.
    @State private var editing: Set<PinnedSession.ID> = []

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
                // Bindings by id, not by index: removing a pin must not leave a field reading a stale index.
                ForEach(store.pinned) { pin in
                    VStack(alignment: .leading, spacing: 4) {
                        let isEditing = editing.contains(pin.id)
                        HStack(spacing: 6) {
                            Button {
                                if isEditing { editing.remove(pin.id) } else { editing.insert(pin.id) }
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .rotationEffect(.degrees(isEditing ? 90 : 0))
                                    .frame(width: 10)
                            }
                            .buttonStyle(.borderless)
                            .help(isEditing ? "Hide folder, model and environment" : "Folder, model and environment")
                            TextField("Label", text: binding(pin.id, \.label)).frame(width: 110)
                            TextField("Session id", text: binding(pin.id, \.sessionID)).font(.caption.monospaced())
                            Button {
                                store.unpin(pin.id)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove")
                        }
                        if isEditing {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    TextField("Folder", text: binding(pin.id, \.folder))
                                    Button("Choose…") { chooseFolder(for: pin.id) }.controlSize(.small)
                                }
                                TextField("Model, e.g. eu.anthropic.claude-opus-5-5 (optional)", text: binding(pin.id, \.model))
                                TextField("Environment: one NAME=value per line (optional)", text: binding(pin.id, \.environment), axis: .vertical)
                                    .lineLimit(1...6)
                                    .font(.caption.monospaced())
                            }
                            .padding(.leading, 16)
                        } else if let summary = Self.summary(pin) {
                            Text(summary)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .padding(.leading, 16)
                        }
                    }
                }
                HStack {
                    Button("Add") {
                        let pin = PinnedSession.new()
                        store.pinned.append(pin)
                        editing.insert(pin.id)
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
                Text("The environment is saved as plain text in ClaudeWatch's settings. Read secrets with a command instead, like `AWS_BEARER_TOKEN_BEDROCK=$(security find-generic-password -s <name> -w)`: the terminal runs it when the session starts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            Picker("Menu bar shows", selection: $store.menuBarDisplay) {
                ForEach(MenuBarDisplay.allCases) { Text($0.title).tag($0) }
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

            if (store.dailyBudget > 0 || store.planAlertPercent > 0 || store.weeklyAlertPercent > 0) && !store.notificationsAllowed {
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
                Link("GitHub", destination: URL(string: "https://github.com/bombadiltom/ClaudeWatch")!)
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

    /// An optional field as text: empty is nil.
    private func binding(_ id: PinnedSession.ID, _ field: WritableKeyPath<PinnedSession, String?>) -> Binding<String> {
        Binding(
            get: { store.pinned.first { $0.id == id }?[keyPath: field] ?? "" },
            set: { value in
                guard let index = store.pinned.firstIndex(where: { $0.id == id }) else { return }
                store.pinned[index][keyPath: field] = value.isEmpty ? nil : value
            }
        )
    }

    private func chooseFolder(for id: PinnedSession.ID) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Choose"
        if let current = store.pinned.first(where: { $0.id == id })?.folder {
            panel.directoryURL = URL(fileURLWithPath: current, isDirectory: true)
        }
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url,
              let index = store.pinned.firstIndex(where: { $0.id == id })
        else { return }
        store.pinned[index].folder = url.path
    }

    private func binding(_ id: PinnedSession.ID, _ field: WritableKeyPath<PinnedSession, String>) -> Binding<String> {
        Binding(
            get: { store.pinned.first { $0.id == id }?[keyPath: field] ?? "" },
            set: { value in
                guard let index = store.pinned.firstIndex(where: { $0.id == id }) else { return }
                store.pinned[index][keyPath: field] = value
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
