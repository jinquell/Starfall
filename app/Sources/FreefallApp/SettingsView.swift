import FreefallClient
import FreefallCore
import SwiftUI

/// One setting: its name on the left, its controls on the right.
struct SettingRow<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(sfText(title)).frame(width: 100, alignment: .trailing).multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 9) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(sfText(title))
    }
}

/// Settings: what the AI gets, drawn, over the five choices that matter day
/// to day. The rest is in Advanced (`SettingsPage`).
struct SettingsView: View {
    static let width: CGFloat = 640

    @ObservedObject var state: AppState
    @ViewState private var setUp: ModelSettings.AI?  // the AI whose setup the models page opens on
    @ViewState private var permissions: InputReadiness.Permissions?
    @StateObject private var mic = MicrophonePermission()
    @ViewState private var clearsMemory = false
    @Environment(\.colorScheme) private var scheme

    private var busy: Bool { state.live || state.listening || state.conversation || state.claudeTicket != nil }

    var body: some View {
        VStack(spacing: 0) {
            SettingsSky(state: state)
            VStack(alignment: .leading, spacing: 19) {
                let found = problems
                if !found.isEmpty { SettingRow(title: "To fix") { ForEach(found) { problem($0) } } }
                SettingRow(title: "AI") { aiRow }
                SettingRow(title: "Screen to share") { screenRows }
                SettingRow(title: "Talk") { talkRows }
                SettingRow(title: "While working") { workRows }
                SettingRow(title: "Memory") { memoryRow }
            }
            .padding(.horizontal, 40).padding(.top, 26).padding(.bottom, 22)
            VStack(spacing: 15) {
                Divider()
                HStack {
                    Text(sfText("Starglint never pays, signs or enters passwords. Press Esc twice to stop it."))
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button(sfText("Advanced…")) { state.settingsPage = .advanced }
                }
            }
            .padding(.horizontal, 40).padding(.bottom, 20)
        }
        .toggleStyle(.checkbox)
        .tint(P.canopy)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(item: $state.settingsPage, onDismiss: { setUp = nil }) { SettingsPage(kind: $0, state: state, ai: setUp) }
        .confirmationDialog(sfText("Clear everything Starglint remembers?"), isPresented: $clearsMemory, titleVisibility: .visible) {
            Button(sfText("Clear memory"), role: .destructive) { state.clearMemory() }
            Button(sfText("Cancel"), role: .cancel) {}
        } message: {
            Text(sfText("Your saved tasks and preferences are deleted. This cannot be undone."))
        }
        .onAppear { look(); state.lookForModels() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
    }

    private func look() {
        permissions = state.currentPermissions()
        mic.refresh()
    }

    // MARK: - AI

    @ViewBuilder private var aiRow: some View {
        HStack(spacing: 10) {
            Picker(sfText("AI"), selection: Binding(get: { ModelSettings.inUse(state) }, set: pick)) {
                Section(sfText("With a plan you have")) {
                    item(.provider(ChatGPTPlan.providerName), sfText("ChatGPT plan"))
                    item(.claude, sfText("Claude plan"))
                }
                Section(sfText("Free, and the screen stays here")) {
                    item(.provider("Local"), sfText(state.localModels.isEmpty ? "Model on this Mac (needs Ollama)" : "Model on this Mac"))
                }
                Section {
                    ForEach(ModelSettings.keyed.filter { ModelSettings.ready($0, state) || $0 == ModelSettings.inUse(state) }, id: \.self) {
                        item($0, ModelSettings.title($0))
                    }
                    if !ModelSettings.plans.contains(ModelSettings.inUse(state)), ModelSettings.inUse(state) != .provider("Local"),
                       !ModelSettings.keyed.contains(ModelSettings.inUse(state)) {
                        Text(state.provider).tag(ModelSettings.inUse(state))  // the Demo model
                    }
                    Text(sfText("Use an API key…")).tag(ModelSettings.AI.provider(""))
                }
            }
            .labelsHidden().fixedSize()
            let models = ModelSettings.models(state)
            if models.count > 1 {
                Picker(sfText("Model"), selection: Binding(get: { ModelSettings.model(state) }, set: { ModelSettings.pick(model: $0, state) })) {
                    ForEach(models, id: \.id) { Text($0.title).tag($0.id) }
                }
                .labelsHidden().frame(maxWidth: 170)
            }
            if ModelSettings.inUse(state) == .provider(ChatGPTPlan.providerName) {
                Button(sfText("See usage")) { NSWorkspace.shared.open(ChatGPTPlan.usagePage) }
            }
        }
        .disabled(busy)
        if busy { Text(sfText("End the current conversation before switching models.")).font(.callout).foregroundStyle(.secondary) }
    }

    /// An AI that is not set up yet opens its setup; the present one stays in use until then.
    private func pick(_ ai: ModelSettings.AI) {
        if ai != .provider(""), ModelSettings.ready(ai, state) { return ModelSettings.use(ai, state) }
        setUp = ai == .provider("") ? ModelSettings.keyed.first : ai
        state.settingsPage = .models
    }

    private func item(_ ai: ModelSettings.AI, _ title: String) -> some View {
        Label { Text(title) } icon: { Image(nsImage: Self.icon(ai, scheme)) }.labelStyle(.titleAndIcon).tag(ai)
    }

    /// A menu draws images only, so the mark is rendered to one.
    private static func icon(_ ai: ModelSettings.AI, _ scheme: ColorScheme) -> NSImage {
        var mark = ModelMark.claude
        if case .provider(let name) = ai { mark = ModelMark(provider: name, claudeWidget: false) }
        let renderer = ImageRenderer(content: ModelIcon(mark: mark, size: 14).environment(\.colorScheme, scheme))
        renderer.scale = 2
        let image = renderer.nsImage ?? NSImage()
        image.isTemplate = mark == .chatgpt
        return image
    }

    // MARK: - The other rows

    /// One choice of a group whose choices have controls beside them.
    private func radio<V: Hashable>(_ title: String, _ value: V, _ choice: Binding<V>) -> some View {
        Picker("", selection: choice) { Text(title).tag(value) }.pickerStyle(.radioGroup).labelsHidden().fixedSize()
    }

    @ViewBuilder private var screenRows: some View {
        radio(sfText("Whole screen"), CaptureMode.screen, $state.captureMode)
        HStack(spacing: 10) {
            radio(sfText("One app only"), CaptureMode.app, Binding(get: { state.captureMode }, set: { _ in
                state.shareOneApp(windowOwners: Self.windowOwners())
            }))
            if state.captureMode == .app {
                Picker(sfText("App to share"), selection: $state.privateApp) {
                    Text(sfText("Pick an app")).tag("")
                    ForEach(Self.appChoices(state.privateApp), id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().frame(maxWidth: 200, alignment: .leading)
            }
        }
        Toggle(sfText("Black out password managers"), isOn: $state.hidePasswordManagers)
            .help(sfText("Blacks out password apps such as 1Password, Bitwarden, KeePassXC and Passwords, and windows that ask for a password. Browser extension popups are not covered."))
    }

    @ViewBuilder private var talkRows: some View {
        ShortcutRecorder(current: state.companion.talk, others: [state.companion.stop, state.companion.open], clearable: false,
                         caption: sfText("Listens while you hold it")) { s in
            if let s { state.companion.talk = s }
        }
        if let note = state.shortcutNote { Text(sfMessage(note)).font(.callout).foregroundStyle(P.cutawayText) }
        Toggle(sfText("Read answers out loud"), isOn: $state.voiceOn)
    }

    @ViewBuilder private var workRows: some View {
        let choice = Binding(get: { state.mode }, set: { state.chooseWork($0) })
        radio(sfText("Work behind the app I am using"), InputMode.background, choice)
        radio(sfText("Move my mouse and keyboard"), InputMode.drive, choice)
        // Picked in the menu bar window: shown here so one choice is always on.
        if state.mode == .dryRun || state.mode == .guide { radio(state.mode.title + ": " + state.mode.note, state.mode, choice) }
        if state.mode == .drive, let why = state.driveNotice {
            Text(why).font(.callout).foregroundStyle(P.holdText).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var memoryRow: some View {
        HStack(spacing: 10) {
            Toggle(sfText("Use recent tasks in the next request"), isOn: $state.companion.memoryEnabled)
            Button(sfText("Clear…")) { clearsMemory = true }.disabled(state.memory.load().isEmpty)
        }
    }

    /// The apps with a window on screen, front first.
    private static func windowOwners() -> [String] {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return all.filter { $0[kCGWindowLayer as String] as? Int == 0 }.compactMap { $0[kCGWindowOwnerName as String] as? String }
    }

    /// Running apps for the Private mode picker, keeping the saved one listed.
    static func appChoices(_ saved: String) -> [String] {
        var apps = AppState.shareableApps()
        if !saved.isEmpty, !apps.contains(saved) { apps.insert(saved, at: 0) }
        return apps
    }

    // MARK: - What keeps Starglint from working

    struct Problem: Identifiable, Equatable {
        enum Fix: Equatable { case retry, setUpAI, page(String) }
        let text: String, button: String, fix: Fix
        var id: String { text }
    }

    /// Nothing is reported before it has been looked up.
    static func problems(_ state: AppState, permissions: InputReadiness.Permissions?, microphoneRefused: Bool) -> [Problem] {
        var found: [Problem] = []
        if case .unreachable = state.status {
            found.append(Problem(text: state.brainNote ?? "Starglint's brain is not answering.", button: "Retry", fix: .retry))
        }
        if let codex = state.agentAccounts[.codex], codex != .checking {
            let ai = ModelSettings.inUse(state)
            if !ModelSettings.ready(ai, state) { found.append(Problem(text: "The AI in use is not set up.", button: "Set it up", fix: .setUpAI)) }
        }
        if let p = permissions {
            if !p.screenRecordingWorks {
                found.append(Problem(text: "macOS does not let Starglint see the screen.", button: "Open Settings", fix: .page("Privacy_ScreenCapture")))
            }
            if !p.accessibility {
                found.append(Problem(text: "macOS does not let Starglint press buttons and type.", button: "Open Settings", fix: .page("Privacy_Accessibility")))
            }
        }
        if microphoneRefused {
            found.append(Problem(text: "macOS does not let Starglint use the microphone.", button: "Open Settings", fix: .page("Privacy_Microphone")))
        }
        return found
    }

    private var problems: [Problem] { Self.problems(state, permissions: permissions, microphoneRefused: [.denied, .restricted].contains(mic.status)) }

    private func problem(_ p: Problem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(P.holdText).accessibilityHidden(true)
            Text(sfMessage(p.text)).fixedSize(horizontal: false, vertical: true)
            Button(sfText(p.button)) {
                switch p.fix {
                case .retry: state.connect()
                case .setUpAI: state.settingsPage = .models
                case .page(let page): PermissionsModel.open(page)
                }
            }
            .fixedSize()
        }
    }
}

extension AppState {
    /// One app only. With none picked yet it takes the front one, so the
    /// choice works at once; the menu beside it changes it.
    func shareOneApp(windowOwners: [String], apps: [String] = AppState.shareableApps()) {
        if privateApp.isEmpty, let front = windowOwners.first(where: apps.contains) { privateApp = front }
        captureMode = .app
    }

    /// Settings' own choice of how to work: picking the mouse and keyboard is
    /// the user's yes to Drive, and picking another takes it back.
    func chooseWork(_ m: InputMode) {
        if m == .drive {
            modeChosen = true  // before the yes, so the mode changes once
            driveConsent = true
            chooseMode(m)
        } else {
            chooseMode(m)
            driveConsent = false
        }
    }
}
