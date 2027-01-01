import AppKit
import AVFoundation
import Foundation
@testable import FreefallClient
@testable import FreefallCore
import Testing
@testable import FreefallApp

private struct MicFailure: Error {}

private final class FakeMic: MicrophoneStreaming {
    var onChunk: ((Data) -> Void)?
    var onLevel: ((Double) -> Void)?
    var deviceID: UInt32?
    var startError: Error?
    private(set) var starts = 0
    private(set) var stops = 0

    func start() throws {
        starts += 1
        if let startError { throw startError }
    }

    func stop() { stops += 1 }

    func emit(_ data: Data = Data([0, 0])) { onChunk?(data) }
}

@MainActor
private func watchState(_ mic: FakeMic, speechModel: String? = nil) -> AppState {
    KeychainStore.service = "ai.freefall.listening-watch-tests"
    let suite = "ai.freefall.app.listening-watch-tests" + (speechModel == nil ? "" : ".conversation")
    let store = UserDefaults(suiteName: suite)!
    store.removePersistentDomain(forName: suite)
    if let speechModel { store.set(speechModel, forKey: "speechModel"); store.set("background", forKey: "mode") }
    let s = AppState(store: store, mic: mic)
    s.keyIsSaved = { _ in false }
    s.chatgptSignIn = .chatgpt
    s.agentAccounts = [.codex: .signedIn, .claude: .missing, .antigravity: .missing]
    if speechModel == nil { s.speechModel = "" }
    s.provider = "OpenAI"
    s.model = "gpt-6-luna"
    s.captureMode = .screen
    s.voiceOn = true
    s.consent = Disclosure.Consent(accepted: Set(s.recipients(includeLive: true)))
    s.startAudioWatch = { _ in { } }  // no timer in tests: tests call the check directly
    s.readPermissions = { .init(screenRecording: true, accessibility: true, microphone: .allowed) }
    s.recordReadiness = { _ in }
    s.session = ClientSession(config: SessionConfig())
    s.status = .connected
    return s
}

// MARK: - Pure watchdog

@Test func watchWarnsOnceAfterNoAudioAndRecoversWhenAudioReturns() {
    var watch = MicrophoneAudioWatch(timeout: 2)
    watch.start(now: 10)
    let beforeTimeout = watch.check(now: 11.9)
    #expect(!beforeTimeout)
    let first = watch.check(now: 12)
    #expect(first)
    let repeatTick = watch.check(now: 15)
    #expect(!repeatTick, "one warning per stall, not one per tick")
    let recovered = watch.pcm(now: 16)
    #expect(recovered, "audio ends the warned stall")
    let again = watch.pcm(now: 16.1)
    #expect(!again, "normal audio after recovery is not another recovery")
    let early = watch.check(now: 17.9)
    #expect(!early)
    let nextStall = watch.check(now: 18.1)
    #expect(nextStall, "a new stall warns again once")
}

@Test func watchIgnoresAudioAfterStopAndTracksQuietPCMAsAudio() {
    var watch = MicrophoneAudioWatch(timeout: 2)
    watch.start(now: 0)
    let quiet = watch.pcm(now: 1)
    #expect(!quiet, "silent PCM still counts: it is a callback")
    let quietTick = watch.check(now: 2.9)
    #expect(!quietTick)
    let stalled = watch.check(now: 3.0)
    #expect(stalled)
    watch.stop()
    let stopped = watch.check(now: 10)
    #expect(!stopped)
    let late = watch.pcm(now: 10.1)
    #expect(!late, "late PCM after stop is ignored")
    watch.start(now: 20)
    let freshTick = watch.check(now: 21.9)
    #expect(!freshTick)
    let stalledAgain = watch.check(now: 22)
    #expect(stalledAgain)
}

// MARK: - Push to talk

@MainActor @Test func pushToTalkWarnsWhenNoPCMArrivesAndClearsOnRecovery() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 100
    state.audioClock = { now }

    state.startListening()
    #expect(state.listening && mic.starts == 1)
    #expect(state.overlay.model.state == .listening)

    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    // Still stalled: no repeated warning.
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    // Silent PCM still counts and clears the warning back to Listening.
    mic.emit(Data(repeating: 0, count: 1920))
    #expect(state.overlay.model.state == .listening)
    now += 1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .listening)

    state.stopListening()
    #expect(!state.listening && mic.stops == 1)
    #expect(state.overlay.model.state == .thinking)
}

@MainActor @Test func shortPressStopsWithoutWarningAndLateCallbackIsIgnored() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 10
    state.audioClock = { now }

    state.startListening()
    let oldChunk = mic.onChunk
    now += 1
    state.stopListening()
    #expect(state.overlay.model.state == .thinking)

    now += 5
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .thinking, "a stopped short press never warns")

    state.startListening()
    now += 0.5
    oldChunk?(Data([0, 0]))  // late callback from the earlier capture run
    now += 1.6  // 2.1 s since the new run started, with no new-run PCM
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)
    state.stopListening()
}

@MainActor @Test func failedMicStartDoesNotLeaveTheWatchRunning() {
    let mic = FakeMic()
    mic.startError = MicFailure()
    let state = watchState(mic)
    var now: TimeInterval = 0
    state.audioClock = { now }

    state.startListening()
    #expect(!state.listening)
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == "Microphone unavailable")

    now += 5
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == "Microphone unavailable")
}

// MARK: - Live

@MainActor @Test func liveWarnsRecoversAndWarnsAgainOnANewStall() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 50
    state.audioClock = { now }

    state.setLive(true)
    #expect(state.live && mic.starts == 1)

    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    mic.emit(Data(repeating: 0, count: 1920))
    #expect(state.overlay.model.state == .listening)

    // The stream stalls again after recovering: warn once more.
    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)

    state.endLive(notify: false)
    #expect(!state.live && mic.stops == 1)
    #expect(state.overlay.model.state == .idle)
    now += 5
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .idle, "ended Live never warns")
}

@MainActor @Test func modeChangeThatEndsLiveStopsTheWatch() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 100
    state.audioClock = { now }
    state.autoStartBrain = true
    state.brainURL = "ws://127.0.0.1:8785/v1/session"
    state.ensureBrain = { _, done in done(.failed("The brain could not start.")) }

    state.setLive(true)
    #expect(state.live && mic.starts == 1)

    state.mode = .guide  // closes the session and reconnects; the brain fails
    #expect(!state.live && mic.stops == 1)

    now += 5
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText != AppState.noAudioWarning)
}

// MARK: - A stall that goes on

/// The overlay's own 4 s error reset, run through its real code path.
@MainActor
private func runOverlayErrorReset(_ state: AppState) {
    state.overlay.model.advance(pointer: .zero, now: BuddyModel.now + 5)
}

@MainActor @Test func liveStaysWarnedThroughTheOverlayResetAndThenStops() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 100
    state.audioClock = { now }
    state.setLive(true)

    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    runOverlayErrorReset(state)
    #expect(state.overlay.model.state == .idle)  // the reset ran
    now += 0.25
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error, "the warning stays while the stall goes on")
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)
    #expect(state.live && mic.stops == 0)

    now = 100 + AppState.micStopAfter - 0.1
    state.checkMicrophoneAudio()
    #expect(state.live, "not stopped before micStopAfter")

    now = 100 + AppState.micStopAfter
    state.checkMicrophoneAudio()
    #expect(!state.live && mic.stops == 1, "Live ends")
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == AppState.liveMicStopped)

    now += 30
    state.checkMicrophoneAudio()  // stopped: nothing more
    #expect(mic.stops == 1)
}

@MainActor @Test func pushToTalkStaysWarnedThroughTheOverlayResetAndThenStops() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 10
    state.audioClock = { now }
    state.startListening()

    now += 2.1
    state.checkMicrophoneAudio()
    runOverlayErrorReset(state)
    now += 0.25
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    now = 10 + AppState.micStopAfter
    state.checkMicrophoneAudio()
    #expect(!state.listening && mic.stops == 1, "push to talk stops listening")
    #expect(state.overlay.model.labelText == AppState.talkMicStopped)
}

@MainActor @Test func soundAfterTheOverlayResetShowsListeningAgain() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 50
    state.audioClock = { now }
    state.setLive(true)

    now += 2.1
    state.checkMicrophoneAudio()
    runOverlayErrorReset(state)
    #expect(state.overlay.model.state == .idle)

    mic.emit(Data(repeating: 0, count: 1920))
    #expect(state.overlay.model.state == .listening, "the mic is hearing again")
    now = 50 + AppState.micStopAfter + 1
    state.checkMicrophoneAudio()
    #expect(state.live, "sound came back: no stop")
    state.endLive(notify: false)
}

@MainActor @Test func talkDoesNotDismissAConfirmation() {
    let state = watchState(FakeMic())
    #expect(state.countdown == 10)
    state.overlay.model.requestConfirm(id: "close", summary: "Quit Calculator", countdown: 10)
    state.startListening()
    #expect(state.overlay.draws == 1)
    #expect(!state.listening)
    #expect(state.overlay.model.confirm?.id == "close")
    #expect(state.overlay.model.state == .waiting)
}

@MainActor @Test func theFirstWarningNeverAnswersAPendingConfirmation() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 0
    state.audioClock = { now }
    state.setLive(true)
    var answers: [(String, Bool)] = []
    state.overlay.model.onConfirm = { answers.append(($0, $1)) }

    // The question is already up when the stall is first noticed.
    state.overlay.model.requestConfirm(id: "c1", summary: "Send the email", countdown: 30)
    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .waiting && state.overlay.model.confirm != nil)
    #expect(answers.isEmpty, "the warning did not answer it")

    // Once the user answers (here: no) and the pill is free, the warning shows.
    state.overlay.model.answerConfirm(false)
    #expect(state.overlay.model.confirm == nil)
    state.overlay.model.set(state: .idle)
    now += 0.25
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)
    state.endLive(notify: false)
}

@MainActor @Test func aPendingConfirmationIsNeverOverriddenByTheMicState() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 0
    state.audioClock = { now }
    state.setLive(true)

    now += 2.1
    state.checkMicrophoneAudio()
    state.overlay.model.requestConfirm(id: "c1", summary: "Send the email", countdown: 30)
    #expect(state.overlay.model.state == .waiting)

    now += 0.25
    state.checkMicrophoneAudio()  // the warning does not cover the question
    #expect(state.overlay.model.state == .waiting && state.overlay.model.confirm != nil)
    mic.emit(Data(repeating: 0, count: 1920))  // nor does the recovery
    #expect(state.overlay.model.state == .waiting && state.overlay.model.confirm != nil)
    state.endLive(notify: false)
}

// MARK: - A conversation goes on after each Claude request

private func heard(_ role: String, _ text: String) -> LiveTranscript {
    let data = try! JSONSerialization.data(withJSONObject: ["role": role, "text": text, "final": true])
    return try! JSONDecoder().decode(LiveTranscript.self, from: data)
}

@MainActor private func settle(_ done: () -> Bool) async {
    for _ in 0..<200 where !done() { try? await Task.sleep(nanoseconds: 10_000_000) }
}

/// Speech, then a pause: one spoken turn.
@MainActor private func speak(_ mic: FakeMic, _ state: AppState) async {
    for _ in 0..<6 { mic.emit(Data(repeating: 8, count: 1920)) }
    for _ in 0..<50 { mic.emit(Data(count: 1920)) }
    await settle { state.claudeTicket != nil }
}

@MainActor private func claudeConversation(_ mic: FakeMic, model: String = "whisper:turbo") throws -> (AppState, ClientSession) {
    let state = watchState(mic, speechModel: model)
    state.claudeWidget = true
    state.consent = Disclosure.Consent(accepted: Set(state.recipients(includeLive: true)))
    UserDefaults.standard.removeObject(forKey: "starfall.claudeWidget")  // other tests start without it
    let session = try #require(state.session)
    try #require(state.effectiveMode == .background)
    state.wire(session)
    state.beginConversation()
    try #require(state.conversation && state.listening)
    return (state, session)
}

@MainActor @Test func listensAgainAfterEveryAnswer() async throws {
    let mic = FakeMic()
    let (state, session) = try claudeConversation(mic)
    for (turn, role) in ["answer:", "unheard:", "unnamed:", "answer:"].enumerated() {
        await speak(mic, state)
        let id = try #require(state.claudeTicket)
        #expect(!state.listening && state.conversation, "the microphone rests while Claude works")
        session.events.liveTranscript(heard(role + id, "13"))
        await settle { state.listening }
        #expect(state.listening && state.claudeTicket == nil && mic.starts == turn + 2, "\(role) \(state.status)")
    }
    state.stop()
    #expect(!state.listening && !state.conversation)
}

@MainActor @Test func aConversationEndsWhenTheUserSaysOrPressesStop() async throws {
    for spoken in [true, false] {
        let mic = FakeMic()
        let (state, session) = try claudeConversation(mic)
        await speak(mic, state)
        let id = try #require(state.claudeTicket)
        if spoken { session.events.liveTranscript(heard("stopped:" + id, "")) } else { state.stop() }
        session.events.liveTranscript(heard("answer:" + id, "late"))
        try? await Task.sleep(nanoseconds: 600_000_000)
        #expect(!state.listening && !state.conversation && mic.starts == 1)
    }
}

/// The shortcut: a tap opens a conversation and the next one ends it; held,
/// it listens until it is let go.
@MainActor @Test func theTalkShortcutTapsAndHolds() async throws {
    let mic = FakeMic()
    let (state, _) = try claudeConversation(mic)
    state.talkKeyDown()
    #expect(!state.conversation && !state.listening, "a tap during a conversation ends it")
    state.talkKeyUp()
    #expect(!state.conversation && !state.listening)
    var now = 0.0
    state.audioClock = { now }
    state.talkKeyDown()
    #expect(state.listening && !state.conversation)
    now = 0.1
    state.talkKeyUp()
    #expect(state.listening && state.conversation, "a tap opens a conversation")
    state.stop()
    state.talkKeyDown()
    now = 2
    state.talkKeyUp()
    #expect(!state.listening && !state.conversation && state.claudeTicket != nil, "what was said is sent")
    state.stop()
}

/// Esc is taken only while there is something to stop; one goes on to the app
/// in front, two within a second end the conversation.
@MainActor @Test func escTwiceEndsListening() async throws {
    let mic = FakeMic()
    let (state, _) = try claudeConversation(mic)
    var now = 10.0
    state.audioClock = { now }
    var passed = 0
    state.escapeKey { passed += 1 }
    #expect(state.canStop && state.conversation && passed == 0, "it waits for a second one")
    await settle { passed == 1 }
    #expect(passed == 1 && state.conversation, "one Esc belongs to the app in front")
    now = 12
    state.escapeKey { passed += 1 }
    now = 12.2
    state.escapeKey { passed += 1 }
    #expect(!state.listening && !state.conversation && !state.canStop)
    try await Task.sleep(nanoseconds: 700_000_000)
    #expect(passed == 1, "neither of the two reaches the app in front")
}

// MARK: - Speech while a request is worked on

private final class FakeSpeech: LiveSpeech {
    var said: [String]
    init(_ said: [String]) { self.said = said }
    func begin(_ locale: Locale, partial: @escaping (String) -> Void) {}
    func feed(_ pcm: Data) {}
    func finish() async -> String? { said.removeFirst() }
    func cancel() {}
}

@Test func whatIsSaidMeanwhileIsUnderstood() {
    func m(_ t: String, soon: Bool = false, name: Bool = false) -> Aside.Meaning { Aside.meaning(t, soon: soon, needsName: name).0 }
    #expect(m("그만해.") == .stop && m("멈춰 줘", soon: true) == .stop && m("스타글린트, 중지", name: true) == .stop && m("멈춰", name: true) == .stop)
    #expect(m("침착맨 영상 틀어 줘", soon: true) == .addTo)
    #expect(m("아니, 부산 말고 대전", soon: true) == .instead)
    #expect(m("멈춰 주세요.", soon: true) == .stop)
    #expect(m("아니, 계산기 열어 줘") == .instead && m("메모장도 열어 줘") == .next)
    #expect(m("  .") == .ignore && m("오늘의 뉴스입니다", name: true) == .ignore)
    #expect(Aside.meaning("스타글린트 메모장 열어 줘", soon: false, needsName: true) == (.next, "메모장 열어 줘"))
}

/// A sentence goes on after a pause, a second request waits its turn, and
/// "stop" ends it: none of it is lost because the first part is being worked on.
@MainActor @Test func theMicrophoneStaysOpenWhileItWorks() async throws {
    let mic = FakeMic()
    let (state, session) = try claudeConversation(mic)
    let speech = FakeSpeech(["침착맨 영상 틀어 줘", "메모장도 열어 줘", "그만"])
    var now = 0.0
    state.audioClock = { now }
    state.otherAudio = { false }
    state.makeAside = { speech }
    func sayAside() {
        for _ in 0..<6 { mic.emit(Data(repeating: 8, count: 1920)) }
        for _ in 0..<50 { mic.emit(Data(count: 1920)) }
    }
    await speak(mic, state)
    session.events.heard("사파리로 유튜브에서")
    let first = try #require(state.claudeTicket)
    #expect(state.aside != nil && !state.listening && state.conversation)

    now = 1
    sayAside()
    await settle { state.claudeTicket != nil && state.claudeTicket != first }
    let second = try #require(state.claudeTicket)
    #expect(second != first && state.lastRequest == "사파리로 유튜브에서 침착맨 영상 틀어 줘" && state.conversation && state.aside != nil)

    // Words right after the request, once it has begun to act, wait too:
    // the work under way is never thrown away for them.
    state.workActed = true
    now = 2
    sayAside()
    await settle { state.nextRequest != nil }
    #expect(state.nextRequest == "메모장도 열어 줘" && state.claudeTicket == second, "the work under way is not disturbed")
    session.events.liveTranscript(heard("answer:" + second, "틀었습니다"))
    await settle { state.lastRequest == "메모장도 열어 줘" }
    #expect(state.claudeTicket != nil && state.claudeTicket != second && state.nextRequest == nil)

    now = 60
    sayAside()
    await settle { !state.conversation }
    #expect(!state.conversation && state.claudeTicket == nil && state.aside == nil && !state.listening)
}

@MainActor @Test func disconnectEndsHeldMicAndRejectsOldCallbacks() throws {
    let mic = FakeMic()
    let state = watchState(mic)
    let old = try #require(state.session)
    state.wire(old)
    state.scheduleReconnect = { _, _ in }
    state.startListening()
    try #require(state.listening)
    old.events.disconnected("offline")
    #expect(!state.listening && mic.stops == 1 && state.reconnectAttempt == 1)
    let next = ClientSession(config: SessionConfig())
    state.session = next
    state.wire(next)
    next.events.connected(SessionCreated(session: "replacement"))
    state.startListening()
    old.endConversation?()
    #expect(state.listening && state.reconnectAttempt == 0)
    state.stop()
}

@MainActor @Test func correctionReplacesPendingVoiceAndStopEndsIt() async throws {
    let mic = FakeMic()
    let (state, session) = try claudeConversation(mic)
    state.otherAudio = { false }
    state.makeAside = { FakeSpeech([]) }
    await speak(mic, state)
    let first = try #require(state.claudeTicket)
    state.workActed = true
    state.nextRequest = "서울 검색"
    state.takeAside("아니, 부산 말고 대전으로 바꿔 주세요.", began: state.audioClock())
    #expect(state.claudeTicket != nil && state.claudeTicket != first && state.nextRequest == nil)
    #expect(state.lastRequest.contains("대전") && state.conversation)
    state.takeAside("스타글린트, 작업을 중단해 주세요.", began: state.audioClock())
    #expect(!state.conversation && state.claudeTicket == nil && state.aside == nil)
    #expect(Aside.meaning("작업을 중단해주세요.", soon: true, needsName: false).0 == .stop)
    #expect(Aside.meaning("중단 버튼을 찾아줘", soon: true, needsName: false).0 != .stop)
    session.close()
}

// Only a disposable loopback peer. Never capture or use the real microphone.
@MainActor @Test func loopbackDropReconnectAndHandoff() async throws {
    guard let raw = ProcessInfo.processInfo.environment["STARGLINT_LOOPBACK_PORT"], let port = UInt16(raw) else { return }
    let mic = FakeMic()
    let state = watchState(mic)
    state.autoStartBrain = false
    state.quietSessions = true
    state.companion.memoryEnabled = false
    state.brainURL = "ws://127.0.0.1:\(port)/v1/session"
    state.consent = Disclosure.Consent(accepted: Set(state.recipients(includeLive: true)))
    state.connect()
    defer { state.session?.close() }
    await settle { state.brainSession == "local1" }
    try #require(state.status == .connected && state.brainSession == "local1")
    let original = try #require(state.session)
    original.sendText("LOOPBACK_ONLY")
    state.startListening()
    try #require(state.listening)
    await settle { state.brainSession == "local2" }
    try #require(state.status == .connected && state.brainSession == "local2")
    #expect(!state.listening && state.reconnectAttempt == 0 && state.session !== original)
    #expect(mic.stops == 1 && state.pendingText.isEmpty)
    let current = try #require(state.session)
    await settle { state.manualStep != nil }
    try #require(state.manualStep?.kind == .payment)
    current.resumeInput()
    current.sendText("RETRY_MUST_NOT_SEND")
    original.events.disconnected("late")
    state.connect()
    try await Task.sleep(for: .milliseconds(750))
    #expect(state.manualStep?.kind == .payment && state.session == nil && state.reconnectAttempt == 0)
}

// Actual PCM conversion, endpointing, AppleLiveSpeech and AppState. No transport.
@MainActor @Test func syntheticKoreanInterruption() async throws {
    guard ProcessInfo.processInfo.environment["STARGLINT_SYNTHETIC_ONLY"] == "1" else { return }
    try #require(await AppleSpeech.state(AppleSpeech.locale(voiceLanguage: "ko")) == .ready)
    let mic = FakeMic()
    let (state, session) = try claudeConversation(mic, model: LocalSpeechModel.apple.id)
    defer { state.stop(); session.close() }
    state.voiceLanguage = "ko"
    state.otherAudio = { false }
    await speak(mic, state)
    let first = try #require(state.claudeTicket)
    state.workActed = true
    func utter(_ words: String) async throws {
        let utterance = AVSpeechUtterance(string: words)
        utterance.voice = try #require(AVSpeechSynthesisVoice(language: "ko-KR"))
        let synth = AVSpeechSynthesizer()
        let (stream, output) = AsyncStream.makeStream(of: [Int16].self)
        let timeout = Task {
            try await Task.sleep(for: .seconds(12))
            output.finish()
        }
        defer { timeout.cancel(); synth.stopSpeaking(at: .immediate) }
        synth.write(utterance) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0,
                  let converter = PCMConverter(from: pcm.format) else { output.finish(); return }
            output.yield(converter.convert(pcm))
        }
        var samples = [Int16]()
        for await block in stream { samples += block }
        try #require(!samples.isEmpty)
        var chunks = PCMChunker()
        for c in chunks.push(samples + [Int16](repeating: 0, count: 52_800)) {
            mic.emit(c)
            try await Task.sleep(for: .milliseconds(40))
        }
    }
    try await utter("아니, 부산 말고 대전으로 바꿔 주세요")
    await settle { state.claudeTicket != first }
    try #require(state.conversation && state.claudeTicket != nil && state.claudeTicket != first && state.lastRequest.contains("대전"))
    try await utter("작업을 중단해 주세요")
    await settle { !state.conversation }
    #expect(!state.conversation && state.claudeTicket == nil && state.aside == nil && !state.listening)
}

@MainActor @Test func composerVoiceWinsAndNeverReopensDuringFollowup() async throws {
    let mic = FakeMic()
    let (state, session) = try claudeConversation(mic)
    state.otherAudio = { false }
    state.makeAside = { FakeSpeech([]) }
    defer { state.stop(); session.close() }
    try #require(state.initialListening)
    state.draft = "내가 작성한 초안"
    session.events.partial("별도 음성")
    #expect(state.draft == "내가 작성한 초안")
    await speak(mic, state)
    let first = try #require(state.claudeTicket)
    state.submitDraft(marked: false)
    #expect(state.claudeTicket == first && !state.initialListening && state.submittedTurn)
    state.takeAside("아니 대전으로", began: state.audioClock())
    let replacement = try #require(state.claudeTicket)
    #expect(first != replacement && state.draft == "내가 작성한 초안")
    session.events.liveTranscript(heard("answer:" + replacement, "완료"))
    await settle { state.listening }
    #expect(state.listening && state.conversation && !state.initialListening)
    state.stop()
    #expect(state.draft == "내가 작성한 초안" && !state.submittedTurn)
    state.beginConversation()
    #expect(state.initialListening)
}

@MainActor @Test func composerTypedTurnCancelsQueuedVoiceOnce() async throws {
    let mic = FakeMic()
    let (state, session) = try claudeConversation(mic)
    defer { state.stop(); session.close() }
    var sent = [String]()
    session.connection.sentTap = { sent.append($0.type) }
    state.draft = "한글 조합"
    state.submitDraft(marked: true)
    #expect(state.listening && state.draft == "한글 조합" && sent.isEmpty)
    for _ in 0..<6 { mic.emit(Data(repeating: 8, count: 1920)) }
    await settle { state.hearing }
    for _ in 0..<60 { mic.emit(Data(count: 1920)) }
    state.submitDraft(marked: false)
    state.submitDraft(marked: false)
    try await Task.sleep(for: .milliseconds(90))
    #expect(sent.filter { $0 == EventType.widgetText }.count == 1)
    #expect(!sent.contains(EventType.widgetAudio) && !sent.contains(EventType.inputAudioEnd))
    #expect(state.draft.isEmpty && !state.listening && state.submittedTurn && state.conversation)
    #expect(state.lastRequest == "한글 조합")
}

#if DEBUG
@MainActor @Test func isolatedComposerPanel() async throws {
    guard ProcessInfo.processInfo.environment["STARGLINT_COMPOSER_PANEL"] == "1" else { return }
    let mic = FakeMic()
    let state = watchState(mic, speechModel: "whisper:turbo")
    state.quietSessions = true
    state.claudeWidget = true
    state.consent = Disclosure.Consent(accepted: Set(state.recipients(includeLive: true)))
    let session = try #require(state.session)
    state.wire(session)
    let widget = VoiceWidget(state)
    let window = widget.testPanel
    defer { state.stop(); window.orderOut(nil); session.close() }
    widget.reveal()
    try await Task.sleep(for: .milliseconds(330))
    #expect(window.frame.width == 250)
    state.draft = "테스트 초안"
    widget.testPickButton()
    try await Task.sleep(for: .milliseconds(280))
    let picker = widget.testPicker
    try #require(picker.opened && picker.frame.width == 250 && picker.isKeyWindow)
    let esc = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: picker.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53))
    picker.sendEvent(esc)
    try await Task.sleep(for: .milliseconds(320))
    #expect(!picker.isVisible && window.isKeyWindow && state.draft == "테스트 초안")
    state.draft = ""
    try await Task.sleep(for: .milliseconds(120))
    widget.testMicrophoneButton()
    try await Task.sleep(for: .milliseconds(360))
    try #require(state.initialListening && widget.testIcon == "compose")
    widget.testPickButton()
    #expect(!picker.opened && state.listening)
    let editor = try #require(window.firstResponder as? NSTextView)
    editor.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    state.submitDraft(marked: editor.hasMarkedText())
    #expect(editor.hasMarkedText() && state.listening && state.claudeTicket == nil)
    editor.insertText("한", replacementRange: editor.markedRange())
    try await Task.sleep(for: .milliseconds(350))
    #expect(state.draft == "한" && window.frame.width == 250 && state.initialListening)
    editor.insertText("글로 서울에서 부산까지 가는 기차를 찾아주세요", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await Task.sleep(for: .milliseconds(400))
    #expect(window.frame.width > 250 && window.frame.width <= 492)
    let saved = state.draft
    await speak(mic, state)
    let id = try #require(state.claudeTicket)
    session.events.liveTranscript(heard("answer:" + id, "확인"))
    await settle { state.listening }
    try await Task.sleep(for: .milliseconds(380))
    #expect(widget.testIcon == "waveform" && window.frame.width == 128 && state.draft == saved)
    state.stop()
    try await Task.sleep(for: .milliseconds(340))
    try #require(widget.testIcon == "mic.fill" && window.isVisible)
    for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
        // Top-left lobe lies above the capsule's normal 40 pt mouse band.
        let e = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: 13, y: 52), modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        window.sendEvent(e)
    }
    try await Task.sleep(for: .milliseconds(290))
    #expect(!window.isVisible && !state.showWidget && state.draft == saved && !state.listening)
    widget.reveal()
    try await Task.sleep(for: .milliseconds(330))
    #expect(window.isVisible && state.draft == saved && !state.listening)
}
#endif

@MainActor @Test func composerStopKeepsDraftAndManualGuardBlocksSend() throws {
    let mic = FakeMic()
    let state = watchState(mic, speechModel: "whisper:turbo")
    state.claudeWidget = false
    let session = try #require(state.session)
    state.wire(session)
    var sent = [String]()
    session.connection.sentTap = { sent.append($0.type) }
    state.beginConversation()
    try #require(state.initialListening)
    state.draft = "서울에서 부산"
    state.stop()
    #expect(!state.listening && state.draft == "서울에서 부산" && !sent.contains(EventType.inputTextAppend))
    state.beginConversation()
    state.submitDraft(marked: false)
    #expect(sent.filter { $0 == EventType.inputTextAppend }.count == 1)
    state.draft = "미전송 초안"
    session.handoff(ManualHandoff(.payment))
    state.submitDraft(marked: false)
    #expect(state.manualStep != nil && !state.listening && state.draft == "미전송 초안")
    #expect(sent.filter { $0 == EventType.inputTextAppend }.count == 1)
}

#if DEBUG
import ScreenCaptureKit

@MainActor @Test func placeholderPanel() async throws {
    guard #available(macOS 14.4, *),
          let folder = ProcessInfo.processInfo.environment["STARGLINT_SETTINGS_PREVIEW"] else { return }
    let defaults = UserDefaults.standard
    let old = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    var args = old
    args[InterfaceLanguage.key] = "ko"
    defaults.setVolatileDomain(args, forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(old, forName: UserDefaults.argumentDomain) }
    let mic = FakeMic()
    let state = watchState(mic, speechModel: "whisper:turbo")
    state.quietSessions = true
    state.provider = "Local"
    state.chatgptSignIn = .missing
    state.model = String(repeating: "온디바이스 긴 모델 이름 ", count: 8)
    state.consent = Disclosure.Consent(accepted: Set(state.recipients(includeLive: true)))
    let widget = VoiceWidget(state)
    let w = widget.testPanel
    defer { state.stop(); w.orderOut(nil); state.session?.close() }
    // Only this isolated fake-mic fixture can be captured. Production panels remain private.
    w.sharingType = .readOnly
    w.isOpaque = true
    w.backgroundColor = NSColor(srgbRed: 0.25, green: 0.43, blue: 0.73, alpha: 1)
    w.appearance = NSAppearance(named: .darkAqua)
    w.ignoresMouseEvents = true
    func capture(_ name: String) async throws {
        let target = try #require(try await SCShareableContent.currentProcess.windows.first {
            $0.windowID == CGWindowID(w.windowNumber) && $0.owningApplication?.processID == getpid()
        })
        let cfg = SCStreamConfiguration()
        cfg.width = Int(w.frame.width * w.backingScaleFactor)
        cfg.height = Int(w.frame.height * w.backingScaleFactor)
        cfg.showsCursor = false
        cfg.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: cfg)
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("Starglint-input-" + name + ".png"))
    }
    try await Task.sleep(for: .milliseconds(420))
    try await capture("empty")
    let hit = ComposerLayout.pickerArea(in: NSRect(origin: .zero, size: w.frame.size))
    #expect(hit.width >= 34 && hit.maxX < 201)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: hit.midX, y: hit.midY),
            modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
        w.sendEvent(event)
        if type == .leftMouseDown {
            try await Task.sleep(for: .milliseconds(120))
            try await capture("press")
        }
    }
    let picker = widget.testPicker
    try #require(picker.opened && !state.listening)
    func key(_ window: NSWindow, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "",
            charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
        window.sendEvent(event)
    }
    // No provider calls. The mocked menu places Opus immediately before Local.
    let mockRows = AssistantMenu.rows(state, settings: {})
    let currentIndex = mockRows.firstIndex { $0.chosen }
    let index = try #require(currentIndex)
    try #require(index > 0 && mockRows[index - 1].mark == .claude)
    try key(picker, 126)
    try key(picker, 36)
    try await Task.sleep(for: .milliseconds(230))
    #expect(!picker.opened && state.claudeWidget && state.claudeModel == "opus")
    try await capture("selected")
    state.claudeWidget = false
    try await Task.sleep(for: .milliseconds(210))
    widget.reveal()
    try await Task.sleep(for: .milliseconds(340))
    let editor = try #require(w.firstResponder as? NSTextView)
    #expect(w.frame.width == 250)
    let editorFrame = editor.convert(editor.visibleRect, to: nil)
    #expect(editorFrame.minX >= 29 && editorFrame.maxX <= hit.minX)
    #expect(ComposerLayout.prompt(listening: false, available: 133) == "무엇을 도와드릴까요?")
    #expect(ComposerLayout.prompt(listening: false, available: 90) == "입력하세요")
    #expect(ComposerLayout.prompt(listening: true, available: 139) == "말하거나 입력")
    try await capture("focus")
    try key(w, 125, .option)
    try #require(picker.opened)
    try key(picker, 53)
    try await Task.sleep(for: .milliseconds(300))
    let activeEditor = try #require(w.firstResponder as? NSTextView)
    activeEditor.setMarkedText("ㅎ", selectedRange: .init(location: 1, length: 0), replacementRange: .init(location: NSNotFound, length: 0))
    try await Task.sleep(for: .milliseconds(200))
    #expect(w.frame.width == 250 && activeEditor.hasMarkedText())
    try await capture("ime")
    activeEditor.insertText("한", replacementRange: activeEditor.markedRange())
    try await Task.sleep(for: .milliseconds(250))
    #expect(w.frame.width == 250 && state.draft == "한")
    try await capture("first")
    activeEditor.insertText("글로 서울에서 부산까지 가는 열차를 찾아줘", replacementRange: .init(location: NSNotFound, length: 0))
    try await Task.sleep(for: .milliseconds(55))
    #expect(activeEditor.convert(activeEditor.visibleRect, to: nil).maxX <= w.frame.width - 110)
    try await capture("expanding")
    try await Task.sleep(for: .milliseconds(300))
    #expect(w.frame.width > 250)
    try await capture("long")
    activeEditor.selectAll(nil)
    activeEditor.deleteBackward(nil)
    try await Task.sleep(for: .milliseconds(65))
    try await capture("shrinking")
    try await Task.sleep(for: .milliseconds(320))
    #expect(w.frame.width == 250 && state.draft.isEmpty)
    widget.testMicrophoneButton()
    try await Task.sleep(for: .milliseconds(360))
    #expect(widget.testIcon == "compose" && w.frame.width == 250)
    state.overlay.model.setMicLevel(0.7)
    try await capture("voice")
}
#endif

#if DEBUG
@MainActor @Test func earlyVoiceFeedbackDoesNotSubmit() async throws {
    guard ProcessInfo.processInfo.environment["STARGLINT_COMPOSER_PANEL"] == "1" else { return }
    let mic = FakeMic()
    let (state, s) = try claudeConversation(mic)
    state.quietSessions = true
    let widget = VoiceWidget(state)
    defer { state.stop(); s.close(); widget.testPanel.orderOut(nil) }
    try await Task.sleep(for: .milliseconds(270))
    try #require(widget.testIcon == "compose")
    for _ in 0..<5 { mic.emit(Data(repeating: 8, count: 1920)) }
    try await Task.sleep(for: .milliseconds(80))
    s.events.partial("열차를 찾아 주세요.")
    for _ in 0..<9 { mic.emit(Data(count: 1920)) }
    try await Task.sleep(for: .milliseconds(230))
    #expect(widget.testIcon == "waveform" && widget.testPanel.frame.width == 128)
    #expect(state.listening && !state.submittedTurn && state.claudeTicket == nil)
    for _ in 0..<14 { mic.emit(Data(count: 1920)) }
    await settle { state.submittedTurn }
    #expect(state.submittedTurn && state.claudeTicket != nil)
}
#endif
@MainActor @Test func overlayReturnsToIdleAfterPushToTalkAndLive() throws {
    for live in [false, true] {
        let mic = FakeMic()
        let state = watchState(mic)
        if live { state.setLive(true) } else { state.startListening() }
        try #require(mic.starts == 1)
        let model = state.overlay.model
        model.setMicLevel(0.7)
        let start = BuddyModel.now
        model.advance(pointer: .zero, now: start)
        #expect(model.micLevel > 0 && model.wantsFastSteps)

        if live {
            state.endLive(notify: false)
        } else {
            state.stopListening()
            model.set(state: .idle)  // the reply has finished
        }
        for tick in 1...120 {
            model.advance(pointer: .zero, now: start + Double(tick) / 60)
        }
        #expect(model.micLevel == 0, "Live = \(live)")
        #expect(!model.wantsFastSteps, "Live = \(live)")
    }
}

// MARK: - Push-to-talk across connections

@MainActor @Test func talkingWhileConnectingKeepsTheConnectionAttemptAndTheMicClosed() {
    let mic = FakeMic()
    let state = watchState(mic)
    state.session = nil
    state.status = .off
    state.autoStartBrain = true
    state.brainURL = "ws://127.0.0.1:8785/v1/session"
    var connects = 0
    state.ensureBrain = { _, _ in connects += 1 }

    state.startListening()
    state.stopListening()
    state.startListening()
    #expect(connects == 1)
    #expect(mic.starts == 0)
    #expect(!state.listening)
    #expect(state.status == .connecting)
    #expect(state.overlay.model.state != .listening)
    #expect(state.overlay.model.state == .error)  // "Connecting. Talk again when ready."
}

@MainActor @Test func aNewConnectionDiscardsTheUnfinishedTalk() {
    let state = watchState(FakeMic())
    state.autoStartBrain = true
    state.brainURL = "ws://127.0.0.1:8785/v1/session"
    state.ensureBrain = { _, done in done(.failed("Test connection unavailable")) }
    state.startListening()
    #expect(state.listening)

    state.connect()
    state.stopListening()
    #expect(!state.listening)
    #expect(state.status == .unreachable("Test connection unavailable"))
    #expect(state.overlay.model.state != .thinking)
}

@MainActor @Test func aDroppedSessionCannotFinishAudioOnTheReplacement() throws {
    let mic = FakeMic()
    let state = watchState(mic)
    state.scheduleReconnect = { _, _ in }
    let first = try #require(state.session)
    let next = ClientSession(config: SessionConfig())
    state.wire(first)
    state.startListening()
    let oldCallback = try #require(mic.onChunk)
    mic.emit()
    #expect(first.connection.sentFrames == 1)

    first.events.disconnected("Test disconnect")
    #expect(!state.listening)
    state.session = next
    state.status = .connected
    state.wire(next)
    state.stopListening()
    #expect(next.connection.sentEvents == 0 && next.connection.sentFrames == 0)

    state.startListening()
    first.events.disconnected("Late notification")
    #expect(state.listening)
    oldCallback(Data([1, 0]))
    #expect(first.connection.sentFrames == 1 && next.connection.sentFrames == 0)
    mic.emit()
    state.stopListening()
    #expect(!state.listening && state.overlay.model.state == .thinking)
    #expect(next.connection.sentEvents == 1 && next.connection.sentFrames == 1)
}

@MainActor @Test func finishingFirstLookDiscardsTalkBeforeKeyUp() throws {
    let mic = FakeMic()
    let state = watchState(mic)
    let demo = try #require(state.session)
    state.firstLook = true
    state.firstLookState = .running
    state.startListening()
    #expect(state.listening && mic.starts == 1)
    let lateChunk = try #require(mic.onChunk)
    mic.emit()
    #expect(demo.connection.sentFrames == 1)

    state.demoProgress(TaskUpdated(taskID: "1", state: "done", title: "scroll down"))
    #expect(!state.firstLook && state.session == nil)
    #expect(!state.listening && mic.stops == 1)
    let frames = demo.connection.sentFrames
    lateChunk(Data([1, 0]))
    #expect(demo.connection.sentFrames == frames)

    state.stopListening()  // release Talk after the demo has closed
    #expect(mic.stops == 1)
    #expect(state.overlay.model.state != .thinking)
}

@MainActor @Test func changingModeDiscardsTalkBeforeClosingItsSession() {
    let state = watchState(FakeMic())
    #expect(state.mode != .guide)
    state.startListening()
    #expect(state.listening)
    state.mode = .guide
    #expect(!state.listening && state.session == nil)
    state.stopListening()
    #expect(state.overlay.model.state != .thinking)
}
