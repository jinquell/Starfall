Starfall is now called Starglint, and leaves beta. It has its own settings, folders and port, works more quietly behind the app you are using, and is built on Freefall 0.6.0.

[한국어](#한국어)

## Changes since 0.3.3

**Stays out of your way**

- In Background, Starglint opens windows, presses shortcuts, chooses menu items and types while the app you are using stays in front. If an app pushes itself forward, Starglint puts yours back.
- Mail: subject and message body are filled in while Mail stays behind. If Mail drops the keys, it comes forward for a moment and then goes back.
- A password field, a sign-in or a payment is handed to you. Starglint stops until you release it.

**Takes fewer steps**

- A question that only needs an answer is answered once, without a last look at the screen.
- The model gets a shorter list of controls when the task names another app.

**Its own app**

- Starglint has its own settings screens, in Korean and English, and one card for answers.
- Records, logs, port and saved API keys are separate from Freefall's. Existing ones are carried over, from Starfall's folders too. Delete the old Starfall.app yourself after the first start: app cleaners can take the settings with it, because both names share one app ID.
- A message sent with a shortcut, a menu or the Korean Send button counts as sent, so it is not sent twice.

**From Freefall 0.6.0**

- It can wait for a control to appear or disappear, choose menu items by name, and read text on the Mac with Apple Vision when an app does not describe its controls.
- You have 10 seconds to answer a confirmation when using an API key or a local model.

## Good to know

- Requests on a ChatGPT or Claude plan run without asking, sending and deleting included. Payments, signatures and passwords are left to you.
- Apple silicon and macOS 14 or later. The app is not notarized by Apple: the first time, open **System Settings → Privacy & Security** and click **Open Anyway**.
- Going back to a version before 1.0.0 shows the records from before the move. Back up with `app/scripts/backup-starglint.sh` first.

---

# 한국어

Starfall의 이름이 Starglint로 바뀌었고, 베타를 마칩니다. 설정, 저장 폴더, 포트가 Freefall과 분리됐고, 쓰던 앱 뒤에서 더 조용히 일하며, Freefall 0.6.0을 바탕으로 합니다.

## 0.3.3에서 바뀐 점

**하던 일을 방해하지 않습니다**

- 백그라운드에서는 쓰던 앱을 앞에 둔 채 창을 열고, 단축키와 메뉴를 쓰고, 글을 입력합니다. 작업하는 앱이 앞으로 튀어나오면 쓰던 앱을 다시 앞으로 돌려놓습니다.
- 메일은 뒤에 둔 채 제목과 본문을 채웁니다. 메일이 입력을 받지 않으면 잠깐 앞으로 나왔다가 돌아갑니다.
- 비밀번호 입력란, 로그인, 결제는 사용자에게 넘기고, 직접 풀어 줄 때까지 멈춥니다.

**거치는 단계가 줄었습니다**

- 답만 필요한 질문에는 화면을 다시 확인하지 않고 한 번만 답합니다.
- 다른 앱에서 할 일이면 모델에 보내는 버튼 목록을 줄입니다.

**독립된 앱입니다**

- 한국어와 영어로 된 Starglint 전용 설정 화면과 답변 카드가 생겼습니다.
- 기록, 로그, 포트, 저장된 API 키를 Freefall과 따로 둡니다. Starfall 폴더에 있던 것도 포함해 쓰던 것은 옮겨 옵니다. 예전 Starfall.app은 처음 실행한 뒤 직접 지우세요. 두 이름이 앱 ID를 같이 쓰므로, 앱 정리 프로그램으로 지우면 설정까지 지워질 수 있습니다.
- 단축키, 메뉴, 한국어 보내기 버튼으로 보낸 메시지도 보낸 것으로 기록해 두 번 보내지 않습니다.

**Freefall 0.6.0에서 가져온 것**

- 버튼이 나타나거나 사라질 때까지 기다리고, 메뉴를 이름으로 고르며, 앱이 버튼 정보를 주지 않으면 Apple Vision으로 Mac 안에서 글자를 읽습니다.
- API 키나 로컬 모델을 쓸 때 확인 창에 답할 시간이 10초로 늘었습니다.

## 알아 두실 점

- ChatGPT·Claude 구독으로 한 요청은 보내기와 삭제까지 묻지 않고 실행합니다. 결제, 서명, 비밀번호는 직접 하셔야 합니다.
- Apple 칩과 macOS 14 이상이 필요합니다. Apple 공증을 받지 않았으니 처음 한 번은 **시스템 설정 → 개인정보 보호 및 보안**에서 **그래도 열기**를 눌러 주세요.
- 1.0.0보다 이전 버전으로 되돌리면 옮기기 전의 기록이 보입니다. 먼저 `app/scripts/backup-starglint.sh`로 백업하세요.
