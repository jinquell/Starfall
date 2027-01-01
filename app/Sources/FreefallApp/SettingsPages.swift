import FreefallClient
import FreefallCore
import SwiftUI

/// One page of Settings that opens over it: Advanced, and what Advanced and
/// the AI menu open.
struct SettingsPage: View {
    enum Kind: String, Identifiable {
        case advanced = "Advanced", models = "AI account", voice = "Voice", memory = "Memory", notes = "Notes for one app",
             keys = "API keys", engine = "Brain", sending = "What leaves your Mac"
        var id: String { rawValue }
    }

    let kind: Kind
    @ObservedObject var state: AppState
    var ai: ModelSettings.AI?
    @Environment(\.dismiss) private var dismiss
    @StateObject var mic = MicrophonePermission()
    @StateObject var appNotes = AppNotesModel()
    @ViewState var noteApp = ""
    @ViewState var noteText = ""
    /// The app whose notes Remove is about to delete (asks first).
    @ViewState var removeNotesApp: String?

    var body: some View {
        VStack(spacing: 0) {
            Text(sfText(kind.rawValue)).font(.headline).foregroundStyle(P.ink)
                .padding(.top, 18).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
            if kind == .advanced { AdvancedSettings(state: state) } else {
                Form { content }.formStyle(.grouped).toggleStyle(.switch)
            }
            HStack {
                Spacer()
                Button(sfText("Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .tint(P.canopy)
        .frame(width: 560, height: kind == .advanced ? 600 : 520)
        .onExitCommand { dismiss() }
        .onAppear {
            // An open page must not keep Starglint from quitting. Its window exists one turn later.
            DispatchQueue.main.async { NSApp.windows.filter(\.isSheet).forEach { $0.preventsApplicationTerminationWhenModal = false } }
        }
    }

    @ViewBuilder private var content: some View {
        switch kind {
        case .advanced: EmptyView()
        case .models: ModelSettings(state: state, opened: ai)
        case .voice: voice
        case .memory: memorySection
        case .notes: appNotesSection
        case .keys: Section { savedKeys }
        case .engine: Section { engineRows }
        case .sending: sending
        }
    }

    @ViewBuilder private var sending: some View {
        Section {
            Text(sfMessage(state.sendingText) + ".").font(T.callout).foregroundStyle(P.ink2)
            Text(state.captureMode == .screen
                 ? sfText("Starglint sees your whole screen, not just one page or window, so it can work across apps. It also reads the text and controls of the app you ask it to use, even when another window covers it, and your voice.")
                 : sfText("Only that app's windows are sent; everything else is blacked out, and Starglint reads and acts in that app only.") + " " + sfText(Disclosure.privateModeMultiAppNote))
                .font(T.callout).foregroundStyle(P.ink2)
            if state.companion.memoryEnabled {
                Text(sfText(state.shownRecipients.isEmpty ? Disclosure.memoryLocal : Disclosure.memorySent))
                    .font(T.callout).foregroundStyle(P.ink2)
            }
            if appNotes.answer.enabled, !appNotes.answer.apps.isEmpty {
                Text(sfMessage(Disclosure.appNotesLine(recipient: state.notesRecipient)))
                    .font(T.callout).foregroundStyle(P.ink2)
            }
        }
        .onAppear { appNotes.refresh() }
        Section(header: FormHeader(sfText("Permissions"))) {
            let granted = state.currentPermissions()
            permissionRow(sfText("Screen Recording"), granted.screenRecordingWorks) {
                PermissionsModel.open("Privacy_ScreenCapture")
            }
            permissionRow(ControlPermission.name(), granted.accessibility) {
                PermissionsModel.open("Privacy_Accessibility")
            }
            if let note = ControlPermission.note() {
                Text(sfText(note)).font(T.callout).foregroundStyle(P.ink2)
            }
            if let stale = InputReadiness.staleGrantNote(granted) {
                Text(sfMessage(stale)).font(T.callout).foregroundStyle(P.ink2)
            }
            permissionRow(sfText("Microphone"), mic.status == .authorized,
                          button: mic.status == .notDetermined ? sfText("Allow") : sfText("Open")) {
                Task { await mic.resolve { PermissionsModel.open("Privacy_Microphone") } }
            }
            .disabled(mic.requesting)
            .onAppear { mic.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                mic.refresh()
            }
        }
    }

    func permissionRow(_ name: String, _ ok: Bool, button: String = sfText("Open"), action: @escaping () -> Void) -> some View {
        LabeledContent(sfText(name)) {
            HStack {
                Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? P.landedText : P.ink2)
                Button(sfText(button), action: action).accessibilityLabel(sfText(button) + ", " + sfText(name))
            }
        }
    }

    /// Where the brain is, for whoever runs their own.
    @ViewBuilder var engineRows: some View {
        LabeledContent(sfText("Address")) {
            HStack(spacing: 8) {
                statusDot
                TextField("", text: $state.brainURL).font(T.mono).textFieldStyle(.roundedBorder).frame(width: 240)
                    .accessibilityLabel(sfText("Address"))
                if state.offersRetry { Button(sfText("Retry")) { state.connect() } }
            }
        }
        if let remote = state.remoteBrainNote, state.brainNote?.hasPrefix(remote) != true {
            Label(sfMessage(remote), systemImage: "network").font(T.callout).foregroundStyle(P.ink)
        }
        if let host = state.lanHostAwaitingAllow {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(format: sfText("Plain ws:// to %@ is unencrypted: anyone on your network could see your screen frames."), host))
                    .font(T.callout).foregroundStyle(P.ink2)
                Button(String(format: sfText("Allow plain ws:// to %@"), host)) {
                    state.allowedLANBrainHost = host
                    state.connect()
                }
            }
        }
        if let note = state.brainNote {
            Text(sfMessage(note)).font(T.callout).foregroundStyle(P.ink2).textSelection(.enabled)
        }
        Toggle(isOn: $state.autoStartBrain) {
            VStack(alignment: .leading, spacing: 2) {
                Text(sfText("Start the brain automatically"))
                Text(sfText("When none is running on this Mac, Starglint starts its own.")).font(T.callout).foregroundStyle(P.ink2)
            }
        }
    }

    var statusDot: some View {
        let (text, color): (String, Color) = {
            switch state.status {
            case .connected: return (sfText("Connected"), P.landed)
            case .connecting: return (sfText("Connecting"), P.hold)
            case .unreachable: return (sfText("Not reachable"), P.cutaway)
            case .off: return (sfText("Not connected"), P.ink2)
            }
        }()
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(T.caption).foregroundStyle(P.ink2)
        }
    }

    @ViewState var keyDraft = KeychainDraft()
    @ViewState var keyAccount = "OPENAI_API_KEY"

    /// Every key, also one kept for voice only.
    @ViewBuilder var savedKeys: some View {
        Picker(sfText("Key"), selection: $keyAccount) {
            ForEach(BrainLaunch.keyAccounts, id: \.self) { Text($0).font(T.mono) }
        }
        .onChange(of: keyAccount) { _, _ in
            keyDraft = KeychainDraft()
        }
        if !state.quietSessions && KeychainStore.has(account: keyAccount) && !keyDraft.replacing {
            LabeledContent(sfText("Saved in Keychain")) {
                Button(sfText("Replace")) { keyDraft.beginReplacement() }
            }
        } else {
            HStack {
                SecureField(sfText("Paste the key"), text: $keyDraft.value)
                Button(sfText("Save")) {
                    if keyDraft.save(using: { KeychainStore.save($0, account: keyAccount) }) {
                        state.keySaved(account: keyAccount)
                    }
                }.disabled(!keyDraft.canSave)
            }
        }
        if keyDraft.saveFailed { Text(sfText("Could not save to Keychain. Try again.")).foregroundStyle(P.cutawayText) }
        Text(sfText("Keys stay in your login Keychain, never in files or logs. Starglint gives them only to the brain it starts on this Mac, and restarts it when you save one."))
            .font(T.callout).foregroundStyle(P.ink2)
    }

    @ViewBuilder private var voice: some View {
        SpeechRecognitionSection(state: state)
        Section(header: FormHeader(sfText("Spoken replies"))) {
            Toggle(isOn: $state.voiceOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(sfText("Speak replies"))
                    Text(sfText("Answers are always written on screen; this reads them out loud too."))
                        .font(T.callout).foregroundStyle(P.ink2)
                }
            }
            Picker(sfText("Voice engine"), selection: $state.voiceEngine) {
                Text(sfText("On this Mac")).tag(SpeechSettings.Engine.system)
                Text(sfText("OpenAI (cloud)")).tag(SpeechSettings.Engine.openai)
            }
            .disabled(!state.voiceOn)
            .onChange(of: state.voiceEngine) { _, _ in state.voiceName = "" }
            Picker(sfText("Voice"), selection: $state.voiceName) {
                Text(sfText("Default")).tag("")
                if state.voiceEngine == .system {
                    ForEach(SystemSpeech.voices, id: \.id) { v in Text(v.name).tag(v.id) }
                } else {
                    ForEach(SpeechSettings.cloudVoices, id: \.self) { Text($0.capitalized).tag($0) }
                }
            }
            .disabled(!state.voiceOn)
            HStack {
                Text(sfText("Rate")).accessibilityHidden(true)
                Spacer()
                Text(sfText("Slow")).font(T.caption).foregroundStyle(P.ink2)
                Slider(value: $state.voiceRate, in: 0...1).labelsHidden().frame(width: 150)
                    .accessibilityLabel(sfText("Speech rate"))
                Text(sfText("Fast")).font(T.caption).foregroundStyle(P.ink2)
            }
            .disabled(!state.voiceOn)
            LabeledContent(sfText("Test")) {
                Button(sfText("Play a test reply")) { state.playTestReply() }
                    .accessibilityHint(sfText("Speaks one sample line in the chosen voice. No microphone needed."))
            }
            .disabled(!state.voiceOn)
            Text(state.voiceEngine == .system
                 ? sfText("Spoken on this Mac: no key, nothing leaves your computer. The talk keys or Esc stop it at once.")
                 : (KeychainStore.has(account: "OPENAI_API_KEY")
                    ? sfText("Each reply's text goes to OpenAI with your OpenAI key and plays as it streams. The talk keys or Esc stop it at once.")
                    : sfText("Needs an OpenAI key (Settings > Advanced > API keys). Until then replies are spoken on this Mac.")))
                .font(T.callout).foregroundStyle(P.ink2)
        }
        whisperServer
    }

    /// A Whisper server the user runs, for whoever set one up.
    var whisperServer: some View {
        Section {
            DisclosureGroup(sfText("Your own Whisper server")) {
                Toggle(isOn: Binding(get: { state.voiceLocal }, set: { on in state.setVoiceLocal(on) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sfText("Use the server on this Mac"))
                        Text(BrainLaunch.Voice.localURL).font(T.mono).foregroundStyle(P.ink2)
                        Text(sfText("Counts only while Cloud is chosen above. Your voice then goes to that server instead of a cloud service."))
                            .font(T.callout).foregroundStyle(P.ink2)
                    }
                }
            }
        }
    }

    @ViewState var memoryContents = MemoryStore.Contents()

    var memorySection: some View {
        Section(header: FormHeader(sfText("Memory"))) {
            Text(sfText("Kept on this Mac. A short summary goes to the chosen model with each request."))
                .font(T.callout).foregroundStyle(P.ink2)
            if memoryContents.isEmpty {
                Text(sfText("Nothing remembered yet.")).font(T.callout).foregroundStyle(P.ink2)
            } else {
                ForEach(memoryContents.preferences) { e in
                    LabeledContent(sfText("Preference")) { Text(e.text).font(T.callout).lineLimit(2).textSelection(.enabled) }
                }
                ForEach(memoryContents.tasks) { e in
                    LabeledContent(sfText("Task")) { Text(e.text).font(T.callout).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
                }
            }
        }
        .onAppear { memoryContents = state.memory.load() }
    }

    /// Per-app notes (#143): the brain keeps them and sends an app's notes
    /// only while that app is the one Freefall works in or the one in front.
    var appNotesSection: some View {
        Section(header: FormHeader(sfText("Notes for one app"))) {
            Text(sfText("Instructions the model follows in one app only, such as how to sign emails."))
                .font(T.callout).foregroundStyle(P.ink2)
            Text(sfMessage(Disclosure.appNotesLine(recipient: state.notesRecipient))).font(T.callout).foregroundStyle(P.ink2)
            if !appNotes.answer.enabled {
                Text(sfText("Notes are turned off in the brain's settings file, so none are sent."))
                    .font(T.callout).foregroundStyle(P.ink2)
            }
            ForEach(appNotes.answer.appNames, id: \.self) { app in
                LabeledContent(app) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            // Keyed by position, never by the text: two equal notes
                            // would make SwiftUI log a fault that quotes them.
                            ForEach(Array((appNotes.answer.apps[app] ?? []).enumerated()), id: \.offset) { _, line in
                                Text(line).font(T.callout).lineLimit(2).textSelection(.enabled)
                            }
                        }
                        Button(sfText("Remove")) { removeNotesApp = app }
                            .disabled(appNotes.working)
                    }
                }
            }
            Picker(sfText("App"), selection: $noteApp) {
                Text(sfText("Choose a running app")).tag("")
                ForEach(AppNotesModel.noteChoices(running: appNotes.choices,
                                                  saved: appNotes.answer.appNames,
                                                  selected: noteApp), id: \.self) { Text($0).tag($0) }
            }
            TextField(sfText("Note"), text: $noteText, prompt: Text(sfText("One line, up to 200 characters")))
            Button(sfText("Add note")) {
                let app = noteApp, note = noteText
                appNotes.add(app: app, note: note) { ok in
                    if ok, noteApp == app, noteText == note { noteText = "" }
                }
            }
            .disabled(appNotes.working || noteApp.isEmpty || noteText.trimmingCharacters(in: .whitespaces).isEmpty)
            if let why = appNotes.error { Text(why).font(T.callout).foregroundStyle(P.cutawayText) }
        }
        .confirmationDialog(
            sfMessage("Remove all notes for \(removeNotesApp ?? sfText("this app"))?"),
            isPresented: Binding(get: { removeNotesApp != nil }, set: { if !$0 { removeNotesApp = nil } }),
            titleVisibility: .visible
        ) {
            Button(sfText("Remove all notes"), role: .destructive) {
                if let app = removeNotesApp { appNotes.remove(app: app) }
                removeNotesApp = nil
            }
            Button(sfText("Cancel"), role: .cancel) { removeNotesApp = nil }
        } message: {
            Text(sfText("Every note for this app is deleted. This cannot be undone."))
        }
        .onAppear {
            appNotes.refreshChoices()
            appNotes.refresh()
        }
    }
}
