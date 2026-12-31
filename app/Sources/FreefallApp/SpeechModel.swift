import Foundation
import FreefallClient
import FreefallCore
import SwiftUI

/// The on-device speech models: asks the brain's `speech-model` command to
/// check, download or remove them, one at a time, and follows its output.
/// The states live in `SpeechInstall` (FreefallCore), which is tested.
/// Used by Settings > Advanced > Voice and by the Voice step of onboarding.
final class SpeechModels: ObservableObject {
    @Published private(set) var flow = SpeechInstall()
    @Published var available = true
    @Published var needsRuntime = false  // this brain has no local-stt extra: nothing to download into
    @Published private(set) var removing: String?  // the model being removed
    @Published private(set) var removalErrors: [String: String] = [:]  // why the last remove failed, by model
    /// macOS's own model for the language in use, which the app runs itself.
    @Published private(set) var apple = AppleSpeech.State.unsupported
    @Published private(set) var fetchingApple = false
    @Published private(set) var statusError: String?
    private var process: Process?
    /// The brain's command line for `speech-model ...`; a fake tool in tests.
    var tool: ([String]) throws -> (executable: String, arguments: [String]) = {
        let c = try BrainProcess.tool($0)
        return (c.executable, c.arguments)
    }

    init(preview: SpeechInstall? = nil) {
        if let preview { (flow, apple) = (preview, .ready) }
    }

    @MainActor func lookForApple(_ locale: Locale) async { apple = await AppleSpeech.state(locale) }

    /// Has macOS fetch the language's model; true once it can be used.
    @MainActor func installApple(_ locale: Locale) async -> Bool {
        guard !fetchingApple else { return false }
        fetchingApple = true
        defer { fetchingApple = false }
        _ = await AppleSpeech.install(locale)
        await lookForApple(locale)
        return apple == .ready
    }

    func state(_ id: String) -> SpeechModelState { flow.state(id) }
    /// The model being downloaded or removed.
    var working: String? { flow.working ?? removing }

    func refresh() {
        guard process == nil else { return }
        statusError = nil
        needsRuntime = false
        run(["status"]) { [weak self] line in
            if line == "unavailable" { self?.available = false }
            if line == "needs-runtime" { self?.needsRuntime = true }
            if LocalSpeechModel.status(line: line) != nil { self?.available = true; self?.flow.status(line: line) }
        } end: { [weak self] ok in
            // The command's explicit unavailable response has its own instructions.
            guard !ok, self?.available == true else { return }
            self?.statusError = "The brain could not check models on this Mac."
        }
    }

    /// Downloads one model (only when the user picked it); `done` gets it once ready.
    func install(_ id: String, then done: @escaping () -> Void) {
        guard process == nil, flow.begin(id) else { return }
        removalErrors[id] = nil
        run(["install", id]) { [weak self] line in
            self?.flow.install(line: line)
        } end: { [weak self] _ in
            if self?.flow.ended() == id { done() }
        }
    }

    /// Removes one model; `done` gets whether it is gone, so the caller can
    /// keep it selected when the removal failed (public #594).
    func remove(_ id: String, then done: @escaping (Bool) -> Void) {
        guard process == nil, working == nil else { return done(false) }
        removing = id
        removalErrors[id] = nil
        var output: [String] = []
        run(["remove", id]) { output.append($0) } end: { [weak self] ok in
            self?.removing = nil
            if let why = SpeechModelState.removalError(succeeded: ok, output: output) {
                // Files may remain: show why, and re-read what is really on disk.
                self?.removalErrors[id] = why
                self?.refresh()
                done(false)
            } else {
                self?.flow.removed(id)
                done(true)
            }
        }
    }

    func cancel() {
        process?.terminate()
        process = nil
        removing = nil
        flow.cancel()
    }

    /// Runs the tool off the main thread; `line` and `end` come on it, and
    /// not at all once cancelled.
    private func run(_ action: [String], line: @escaping (String) -> Void, end: @escaping (Bool) -> Void) {
        guard process == nil else { return }
        guard let cmd = try? tool(["speech-model"] + action) else {
            available = false
            return end(false)
        }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: cmd.executable)
        p.arguments = cmd.arguments
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        process = p
        func onMain(_ f: @escaping () -> Void) {
            DispatchQueue.main.async { [weak self] in if self?.process === p { f() } }
        }
        DispatchQueue.global().async { [weak self] in
            var ok = false
            if (try? p.run()) != nil {
                var buffer = Data()
                while let d = PipeRead.wait(out.fileHandleForReading) {  // not availableData: it raises on EAGAIN (#591)
                    buffer.append(d)
                    while let nl = buffer.firstIndex(of: 10) {
                        let text = String(decoding: buffer[..<nl], as: UTF8.self)
                        buffer.removeSubrange(...nl)
                        onMain { line(text) }
                    }
                }
                p.waitUntilExit()
                ok = p.terminationStatus == 0
            }
            onMain {
                self?.process = nil
                end(ok)
            }
        }
    }
}

/// Settings > Advanced > Voice: who turns speech into text. One list, like Settings >
/// Models: the row in use, what is ready, and what can be downloaded.
struct SpeechRecognitionSection: View {
    @ObservedObject var state: AppState
    @StateObject private var models = SpeechModels()

    private var language: String {
        AppleSpeech.locale(voiceLanguage: state.voiceLanguage).language.languageCode?.identifier ?? "en"
    }

    var body: some View {
        Section(header: FormHeader(sfText("Speech recognition"))) {
            Picker(sfText("Language"), selection: Binding(get: { state.voiceLanguage }, set: { code in
                state.voiceLanguage = code
                state.brainSettingsChanged()
            })) {
                ForEach(BrainLaunch.Voice.languages, id: \.code) { Text(sfText($0.name)).tag($0.code) }
            }
            if models.apple != .unsupported { appleRow }
            if models.available, !models.needsRuntime { ForEach(LocalSpeechModel.all) { row($0) } }
            line("", sfText("Cloud"), sfText("Your voice is sent to a cloud service. Needs an API key."), "") { EmptyView() }
            Text(sfText("With a model on this Mac your voice stays here; only the text of your request goes to the AI you picked. Live mode needs the cloud."))
                .font(T.callout).foregroundStyle(P.ink2)
        }
        .onAppear { models.refresh() }
        .task(id: state.voiceLanguage) { await models.lookForApple(AppleSpeech.locale(voiceLanguage: state.voiceLanguage)) }
    }

    private var appleRow: some View {
        line(LocalSpeechModel.apple.id, sfText("Built into macOS (recommended)"), sfText(LocalSpeechModel.apple.note), nil, ready: models.apple == .ready) {
            if models.apple == .missing {
                if models.fetchingApple { ProgressView().controlSize(.small) } else {
                    Button(sfText("Download")) {
                        Task {
                            if await models.installApple(AppleSpeech.locale(voiceLanguage: state.voiceLanguage)) { state.speechModel = LocalSpeechModel.apple.id }
                        }
                    }
                }
                if let error = models.statusError {
                    Text(sfMessage(error)).font(T.callout).foregroundStyle(P.cutawayText)
                    Button(sfText("Retry model check")) { models.refresh() }
                }
            }
        }
    }

    /// One choice; picking it is possible once it is ready.
    private func line<Action: View>(_ id: String, _ name: String, _ note: String, _ size: String?, ready: Bool = true,
                                    @ViewBuilder _ action: () -> Action) -> some View {
        let used = state.speechModel == id
        return HStack(spacing: 10) {
            Button { state.speechModel = id } label: {
                HStack(spacing: 10) {
                    Image(systemName: used ? "checkmark.circle.fill" : "circle").foregroundStyle(used ? P.canopy : P.ink2)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(name).foregroundStyle(P.ink)
                            if let size { Text(size).font(T.caption).foregroundStyle(P.ink2) }
                        }
                        Text(note).font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!ready)
            .accessibilityAddTraits(used ? .isSelected : [])
            if used { Text(sfText(ready ? "In use" : "In use, not ready")).font(T.caption).foregroundStyle(ready ? P.landedText : P.cutawayText) }
            action()
        }
    }

    private func row(_ m: LocalSpeechModel) -> some View {
        let known = m.understands(language), now = models.state(m.id)
        return VStack(alignment: .leading, spacing: 4) {
            line(m.id, m.name, sfText(known ? m.note : "Does not understand your language."), m.size, ready: now == .ready && known) {
                switch now {
                case .checking, .unavailable:
                    if models.statusError == nil { ProgressView().controlSize(.small) }
                case .missing, .failed:
                    if known {
                        Button(sfText("Download")) { models.install(m.id) { state.speechModel = m.id } }.disabled(models.working != nil)
                    }
                case .downloading(let p):
                    ProgressView(value: p).frame(width: 80)
                    Text("\(Int(p * 100)) %").font(T.mono.monospacedDigit()).foregroundStyle(P.ink2)
                    Button(sfText("Cancel")) { models.cancel() }
                case .ready:
                    Button(sfText("Remove")) {
                        models.remove(m.id) { removed in
                            if removed, state.speechModel == m.id { state.speechModel = models.apple == .ready ? LocalSpeechModel.apple.id : "" }
                        }
                    }
                    .disabled(models.working != nil)
                }
            }
            if case .failed(let why) = now { Text(why).font(T.callout).foregroundStyle(P.cutawayText) }
            if let why = models.removalErrors[m.id] { Text(why).font(T.callout).foregroundStyle(P.cutawayText) }
        }
    }
}
