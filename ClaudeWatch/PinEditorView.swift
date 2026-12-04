import AppKit
import SwiftUI

/// A window of its own for one pinned session, opened from Settings: the popover is too narrow for
/// the folder, model and environment. Edits apply as you type.
struct PinEditorView: View {
    static let windowID = "pinned-session"

    @Bindable var store: UsageStore
    let id: PinnedSession.ID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let pin = store.pinned.first(where: { $0.id == id }) {
            form(pin)
        } else {
            ContentUnavailableView("This pin was removed", systemImage: "pin.slash")
                .frame(minWidth: 480, minHeight: 200)
        }
    }

    private func form(_ pin: PinnedSession) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("Label").gridColumnAlignment(.trailing)
                    TextField("e.g. acme-main, also the name of a new session", text: binding(\.label))
                }
                GridRow {
                    Text("Session id")
                    TextField("Session id", text: binding(\.sessionID)).font(.body.monospaced())
                }
                GridRow {
                    Text("Folder")
                    HStack {
                        TextField("The folder the session runs in", text: binding(\.folder))
                        Button("Choose…", action: chooseFolder)
                    }
                }
                GridRow {
                    Text("Model")
                    TextField("Claude Code's default, or e.g. eu.anthropic.claude-opus-5-5", text: binding(\.model))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Environment")
                TextEditor(text: binding(\.environment))
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
                    .frame(minHeight: 150)
                Text("Shell lines the terminal runs before Claude Code starts, one per line. `NAME=value` lines are exported. They're saved as plain text in ClaudeWatch's settings, so read secrets with a command, like `AWS_BEARER_TOKEN_BEDROCK=\"$(security find-generic-password -s <name> -w)\"`.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            HStack {
                Button("Start in \(store.terminalApp.title)") { store.start(id) }
                    .disabled(pin.sessionID.trimmingCharacters(in: .whitespaces).isEmpty)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 520, minHeight: 420)
        .navigationTitle(pin.label.isEmpty ? "Pinned Session" : pin.label)
    }

    private func binding(_ field: WritableKeyPath<PinnedSession, String>) -> Binding<String> {
        Binding(
            get: { store.pinned.first { $0.id == id }?[keyPath: field] ?? "" },
            set: { value in
                guard let index = store.pinned.firstIndex(where: { $0.id == id }) else { return }
                store.pinned[index][keyPath: field] = value
            }
        )
    }

    /// An optional field as text: empty is nil.
    private func binding(_ field: WritableKeyPath<PinnedSession, String?>) -> Binding<String> {
        Binding(
            get: { store.pinned.first { $0.id == id }?[keyPath: field] ?? "" },
            set: { value in
                guard let index = store.pinned.firstIndex(where: { $0.id == id }) else { return }
                store.pinned[index][keyPath: field] = value.isEmpty ? nil : value
            }
        )
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Choose"
        if let current = store.pinned.first(where: { $0.id == id })?.folder {
            panel.directoryURL = URL(fileURLWithPath: (current as NSString).expandingTildeInPath, isDirectory: true)
        }
        guard panel.runModal() == .OK, let url = panel.url,
              let index = store.pinned.firstIndex(where: { $0.id == id })
        else { return }
        store.pinned[index].folder = url.path
    }
}
