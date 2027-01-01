import AVFoundation
import AppKit
import FreefallClient
import SwiftUI

@MainActor final class VoiceCheck: ObservableObject {
  let phrases = ["부산행 열차를 찾아 주세요", "아니, 부산 말고 대전으로 바꿔 주세요", "작업을 중단해 주세요"]
  @Published var step = 0
  var seconds = 0
  @Published var running = false
  @Published var level = 0.0
  @Published var message = "시작을 누르면 최대 7초 동안 이 Mac에서만 듣습니다."
  @Published var destination = "대기 중"
  @Published var progress = 0.0
  var cycle = 0
  let mic = MicStreamer()
  var speech: LiveSpeech?
  var detector = TurnDetector()
  var endpoint = false
  let synth = AVSpeechSynthesizer()
  func end() {
    cycle += 1
    mic.stop()
    mic.onChunk = nil
    mic.onLevel = nil
    speech?.cancel()
    speech = nil
    running = false
    level = 0
    synth.stopSpeaking(at: .immediate)
  }
  func fail(_ s: String) {
    end()
    message = s
  }
  func start(_ speaker: Bool) {
    guard !running else { return }
    if step >= 3 {
      step = 0
      destination = "대기 중"
      progress = 0
    }
    running = true
    message = "마이크와 한국어 인식기 확인 중…"
    cycle += 1
    let token = cycle
    Task { @MainActor [self] in
      if MicStreamer.permission == .notDetermined {
        _ = await AVCaptureDevice.requestAccess(for: .audio)
      }
      guard token == cycle else { return }
      guard MicStreamer.permission == .authorized else { return fail("마이크 접근이 허용되지 않았습니다.") }
      let ko = AppleSpeech.locale(voiceLanguage: "ko")
      guard await AppleSpeech.state(ko) == .ready, let recognizer = AppleSpeech.make() else {
        return fail("Mac에 한국어 음성 모델이 필요합니다.")
      }
      guard token == cycle else { return }
      guard !OtherInput.busy else { return fail("다른 앱이 마이크 사용 중입니다. 잠시 후 다시 시도하세요.") }
      speech = recognizer
      detector = TurnDetector()
      endpoint = false
      recognizer.begin(ko) { [weak self] text in
        DispatchQueue.main.async { [weak self] in
          guard let self, self.cycle == token else { return }
          self.detector.updateCaption(text, live: true)
        }
      }
      mic.onLevel = { [weak self] l in
        DispatchQueue.main.async { [weak self] in if self?.cycle == token { self?.level = l } }
      }
      mic.onChunk = { [weak self] c in
        DispatchQueue.main.async { [weak self] in
          guard let self, self.cycle == token else { return }
          recognizer.feed(c)
          if case .submit = self.detector.feed(c) { self.endpoint = true }
        }
      }
      do { try mic.start() } catch { return fail("마이크를 열 수 없습니다. 입력 장치를 확인하세요.") }
      for i in 0..<70 {
        guard token == cycle else { return }
        if OtherInput.busy { return fail("다른 앱의 마이크 사용을 감지해 멈췄습니다.") }
        seconds = 7 - i / 10
        message = speaker ? "스피커 검사 중 · 말하지 마세요" : "지금 말하세요  ·  최대 " + String(seconds) + "초"
        if speaker && i == 5 {
          let u = AVSpeechUtterance(string: phrases[step])
          u.voice = AVSpeechSynthesisVoice(language: "ko-KR")
          synth.speak(u)
        }
        if endpoint { break }
        try? await Task.sleep(for: .milliseconds(100))
      }
      guard token == cycle else { return }
      mic.stop()
      message = "마이크 꺼짐 · 인식 결과 확인 중"
      let words = await recognizer.finish() ?? ""
      guard token == cycle else { return }
      let meaning = Aside.meaning(words, soon: false, needsName: false).0
      let ok = [
        words.contains("부산") && words.contains("열차"), meaning == .instead && words.contains("대전"),
        meaning == .stop,
      ][step]
      let heard = !words.isEmpty
      let input = detector.speaking
      end()
      if ok {
        destination = ["부산행 조회 중", "대전행으로 변경 · 조회 중", "조회 중단 완료"][step]
        step += 1
        message = step == 3 ? "3단계 모두 성공 · 마이크 꺼짐" : "성공 · 다음 단계 시작을 눌러 주세요."
      } else {
        message =
          heard
          ? "문구가 일치하지 않습니다. 다시 시도하세요." : input ? "음성은 감지됐으나 인식하지 못했습니다." : "입력 신호가 약합니다. 장치를 확인하세요."
      }
      print(speaker ? "speaker" : "manual", step, ok, input, heard)
      fflush(stdout)
    }
  }
}
struct Content: View {
  @ObservedObject var t: VoiceCheck
  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      HStack {
        Label("Starglint   한국어 음성 검사", systemImage: "waveform").font(.title2.bold())
        Spacer()
        Text("기기 내 처리").foregroundStyle(.secondary)
      }
      Text("테스트용 열차 조회  ·  실제 예매 없음").foregroundStyle(.secondary)
      ForEach(0..<3, id: \.self) { i in
        HStack(spacing: 12) {
          Image(systemName: i < t.step ? "checkmark.circle.fill" : String(i + 1) + ".circle")
            .foregroundStyle(i <= t.step ? Color.accentColor : .secondary)
          Text(t.phrases[i]).font(.system(size: 17, weight: i == t.step ? .semibold : .regular))
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(
          t.step == i ? Color.accentColor.opacity(0.1) : Color.clear,
          in: RoundedRectangle(cornerRadius: 12))
      }
      Text(t.destination).bold()
      ProgressView(value: t.running ? min(t.level * 3, 1) : t.progress)
      Text(t.message).foregroundStyle(t.running ? Color.accentColor : .primary).font(.headline)
      HStack {
        Button(t.step == 3 ? "다시 시작" : String(t.step + 1) + "단계 시작") { t.start(false) }.buttonStyle(
          .borderedProminent
        ).disabled(t.running)
        Button("스피커로 이 단계 검사") { t.start(true) }.disabled(t.running)
        Spacer()
        Button("즉시 중지") {
          t.fail("마이크 꺼짐 · 검사 중지")
          t.destination = "대기 중"
          t.step = 0
          t.progress = 0
        }.keyboardShortcut(.cancelAction)
      }.controlSize(.large)
      Text("음성과 전사문은 저장하거나 전송하지 않습니다. 각 단계가 끝나면 마이크가 꺼집니다.").font(.callout).foregroundStyle(
        .secondary)
    }.padding(26).frame(width: 540).onReceive(
      Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()
    ) { _ in
      if t.step == 1 || t.step == 2 {
        t.progress = (t.progress + 0.013).truncatingRemainder(dividingBy: 1)
      } else {
        t.progress = 0
      }
    }
  }
}
@MainActor final class Delegate: NSObject, NSWindowDelegate {
  let test = VoiceCheck()
  func windowWillClose(_ notification: Notification) {
    test.end()
    NSApp.terminate(nil)
  }
}

MainActor.assumeIsolated {
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  let delegate = Delegate()
  let window = NSWindow(
    contentViewController: NSHostingController(rootView: Content(t: delegate.test)))
  window.delegate = delegate
  window.title = "Starglint · 로컬 검사"
  window.styleMask = [.titled, .closable, .miniaturizable]
  window.isReleasedWhenClosed = false
  window.center()
  window.makeKeyAndOrderFront(nil)
  app.activate(ignoringOtherApps: true)
  withExtendedLifetime((window, delegate)) { app.run() }
}
