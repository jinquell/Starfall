import FreefallClient
import FreefallCore
import SwiftUI

/// Settings > Advanced: what is set once and left alone.
struct AdvancedSettings: View {
    @ObservedObject var state: AppState
    @ViewState private var page: SettingsPage.Kind?
    @ViewState private var microphones: [AudioInputDevice] = []
    @ViewState private var launchAtLogin = false
    @ViewState private var launchNote: String?
    @ViewState private var reportNote: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                look
                voice
                shortcuts
                working
                startup
                records
                expert
            }
            .padding(.horizontal, 28).padding(.vertical, 14)
        }
        .toggleStyle(.checkbox)
        .sheet(item: $page) { SettingsPage(kind: $0, state: state) }
        .onAppear {
            microphones = state.microphones.inputDevices()
            launchAtLogin = state.loginItem.isOn
            launchNote = state.loginItem.note
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func opens(_ title: String, _ kind: SettingsPage.Kind, _ about: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button(sfText(title)) { page = kind }.fixedSize()
            note(sfText(about))
        }
    }

    @ViewBuilder private var look: some View {
        SettingRow(title: "Widget") {
            Toggle(sfText("Show widget when idle"), isOn: $state.showWidget)
            Picker(sfText("Position"), selection: $state.widgetDock) {
                ForEach(WidgetDock.allCases, id: \.self) { Text(sfText($0.rawValue)).tag($0) }
            }.fixedSize()
        }
        SettingRow(title: "On screen") {
            Toggle(sfText("Draw arrows and notes on the screen"), isOn: $state.drawingOn)
            Toggle(sfText("Show Starglint pointer at action location"), isOn: $state.showBuddy)
            // No longer offered; whoever has it on can still turn it off.
            if state.letModelSeeFreefall { Toggle(sfText("Let the model see Starglint"), isOn: $state.letModelSeeFreefall) }
        }
        SettingRow(title: "Interface language") {
            Picker(sfText("Interface language"), selection: $state.interfaceLanguage) {
                Text(sfText("Follow system")).tag(InterfaceLanguage.system)
                Text(verbatim: "한국어").tag(InterfaceLanguage.ko)
                Text(verbatim: "English").tag(InterfaceLanguage.en)
            }.labelsHidden().fixedSize()
        }
    }

    @ViewBuilder private var voice: some View {
        SettingRow(title: "Voice") { opens("Voice options…", .voice, "Speech recognition, and the voice that reads answers") }
        SettingRow(title: "Microphone") {
            Picker(sfText("Microphone"), selection: Binding(get: { state.companion.microphoneUID ?? "" },
                                                            set: { state.companion.microphoneUID = $0.isEmpty ? nil : $0 })) {
                Text(sfText("System default")).tag("")
                ForEach(microphones) { Text($0.name).tag($0.uid) }
                if let uid = state.companion.microphoneUID, MicrophoneChoice.resolve(uid: uid, in: microphones) == nil {
                    Text(sfText("Not connected (system default)")).tag(uid)
                }
            }.labelsHidden().fixedSize()
        }
    }

    @ViewBuilder private var shortcuts: some View {
        SettingRow(title: "Command box") {
            ShortcutRecorder(current: state.companion.open, others: [state.companion.talk, state.companion.stop], clearable: true) {
                state.companion.open = $0
            }
            if let why = state.openShortcutNote { Text(sfMessage(why)).font(.callout).foregroundStyle(P.cutawayText) }
        }
        SettingRow(title: "Also stop with") {
            ShortcutRecorder(current: state.companion.stop, others: [state.companion.talk, state.companion.open], clearable: true) {
                state.companion.stop = $0
            }
            note(sfText("Esc twice, always on"))
        }
    }

    /// The user's own requests with a ChatGPT or Claude plan never ask; Live and
    /// other clients still do (the brain's `never_asks`).
    private var neverAsks: Bool { state.claudeWidget || state.useChatGPTPlan }

    @ViewBuilder private var working: some View {
        SettingRow(title: "Speed") {
            Picker(sfText("Speed"), selection: $state.speed) {
                Text(sfText("Careful")).tag(0.0)
                Text(sfText("Normal")).tag(0.5)
                Text(sfText("Fast")).tag(1.0)
            }.labelsHidden().fixedSize()
            note(sfText("Careful waits for the screen to settle after every step."))
        }
        SettingRow(title: "Asking first") {
            Toggle(sfText("Ask before sending, deleting, paying or entering a password"), isOn: $state.confirmRisky)
            note(sfText(neverAsks
                ? "Requests with your ChatGPT or Claude plan never ask, and payments, signatures and passwords are left to you. This is for Live and requests from other apps."
                : "Off: Starglint asks only before quitting an app or closing a window or tab."))
        }
    }

    @ViewBuilder private var startup: some View {
        SettingRow(title: "Startup") {
            Toggle(sfText("Open Starglint at login"), isOn: Binding(get: { launchAtLogin }, set: { on in
                state.loginItem.set(on)
                launchAtLogin = state.loginItem.isOn
                launchNote = state.loginItem.note
            }))
            if let launchNote { note(sfText(launchNote)) }
            if UpdateController.offered { Toggle(sfText("Check for updates once a day"), isOn: $state.updateDaily) }
            Button(sfText("Run setup again…")) { state.runOnboarding() }
                .accessibilityHint(sfText("Opens the first-run setup from the start. Your settings and consent stay."))
        }
    }

    @ViewBuilder private var records: some View {
        SettingRow(title: "Memory") { opens("See what it remembers…", .memory, "Recent tasks and what you told it to prefer") }
        SettingRow(title: "App notes") { opens("Edit notes…", .notes, "Instructions to follow in one app only") }
        SettingRow(title: "Sent data") { opens("See details…", .sending, "What goes to which company, and macOS permissions") }
    }

    @ViewBuilder private var expert: some View {
        SettingRow(title: "AI account") { opens("Manage account…", .models, "Sign in, sign out or change the model") }
        SettingRow(title: "API keys") { opens("Manage keys…", .keys, "Not needed with a plan") }
        SettingRow(title: "Brain") { opens("Change address…", .engine, state.status == .connected ? "Connected" : "Not connected") }
        SettingRow(title: "Problem report") {
            HStack(spacing: 10) {
                Button(sfText("Copy a report")) { reportNote = state.pasteboard.write(state.diagnosticReport()) ? sfText("Copied") : sfText("Could not copy") }
                    .help(sfText(DiagnosticReport.contents))
                note(reportNote ?? sfText("Leaves out keys and what you asked"))
            }
            note("Starglint " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? Freefall.version))
        }
    }
}
