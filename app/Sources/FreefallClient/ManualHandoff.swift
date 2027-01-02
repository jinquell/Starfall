import AppKit
import ApplicationServices
import FreefallCore

/// Local only. Never serialize the element, its label or a field value.
public struct ManualHandoff {
    public enum Kind: String { case credentials, payment, signature }
    public let id = UUID()
    public let kind: Kind
    private let node: AXNode?
    private let original: CGRect?
    private let window: AXNode?
    private let pid: pid_t?

    public init(_ kind: Kind, target: AXNode? = nil) {
        self.kind = kind
        node = target
        original = target?.frame
        window = target?.node(kAXWindowAttribute)
        pid = target?.pid
    }

    static func category(_ reason: String) -> Kind? {
        let text = reason.lowercased()
        return [Kind.payment, .credentials, .signature].first {
            text == "manual:" + $0.rawValue || text.contains("always asks: " + $0.rawValue)
        }
    }

    // Only explicit provider actions. A logo, an account name or an email is
    // never a recommendation. Return constant display names, never AX labels.
    static func quickName(role: String, label: String) -> String? {
        guard role == "AXButton" || role == "AXLink" else { return nil }
        let text = label.lowercased().filter { !$0.isWhitespace }
        if ["패스키로로그인", "signinwithpasskey", "signinwithapasskey", "loginwithapasskey"].contains(text) { return "패스키" }
        if ["간편로그인", "간편인증"].contains(text) {
            return "간편 로그인"
        }
        for (key, name) in [("네이버", "네이버"), ("naver", "네이버"), ("카카오", "카카오"), ("카카오톡", "카카오톡"),
                            ("kakao", "카카오"), ("google", "Google"), ("구글", "Google"), ("apple", "Apple"),
                            ("애플", "Apple"), ("microsoft", "Microsoft"), ("pass", "PASS"), ("토스", "토스")] {
            if ["로그인", "로로그인", "으로로그인", "로계속하기", "으로계속하기", "간편로그인", "로시작하기", "으로시작하기"].contains(where: { text == key + $0 })
                || ["signinwith", "loginwith", "continuewith"].contains(where: { text == $0 + key }) { return name }
        }
        return nil
    }

    public var quickProvider: String? {
        guard let n = node, !n.isText, n.enabled else { return nil }
        return Self.quickName(role: n.role, label: n.title) ?? Self.quickName(role: n.role, label: n.label)
    }

    public func visibleLoginChoices() -> [ManualHandoff] {
        guard kind == .credentials, verifiedFrame() != nil, let window else { return [] }
        var pending = [window], choices = [ManualHandoff]()
        let end = ProcessInfo.processInfo.systemUptime + 0.35
        for _ in 0..<600 {
            guard let item = pending.popLast() else { return choices }
            if ProcessInfo.processInfo.systemUptime > end { return [] }
            AXUIElementSetMessagingTimeout(item.element, 0.06)
            let role = item.role
            if AXNode.textRoles.contains(role) || role == "AXSecureTextField" { continue }
            if role == "AXButton" || role == "AXLink" {
                let option = ManualHandoff(.credentials, target: item)
                if option.quickProvider != nil, let w = option.window, CFEqual(w.element, window.element),
                   option.verifiedFrame() != nil { choices.append(option) }
            } else {
                pending.append(contentsOf: item.children.reversed())
            }
        }
        return [] // incomplete scan: do not suggest a partial list
    }

    static func classify(role: String, secure: Bool, name: String) -> Kind? {
        if secure { return .credentials }
        let label = name.lowercased().filter { !$0.isWhitespace }
        if AXNode.textRoles.contains(role) {
            let compact = label.filter { $0.isLetter || $0.isNumber }
            if ["로그인", "아이디", "사용자id", "회원번호", "회원id", "계정이름", "username", "userid", "login", "signin", "accountid", "appleid", "emailorphone", "emailoruser"].contains(where: compact.contains)
                || ["id", "사용자명", "계정"].contains(compact) { return .credentials }
        }
        if AXNode.textRoles.contains(role), ["비밀번호", "암호", "인증번호", "password", "passcode", "보안코드", "카드번호", "cardnumber", "cvc", "cvv", "일회용코드"].contains(where: label.contains) { return .credentials }
        guard ["AXButton", "AXLink", "AXMenuItem", "AXRadioButton", "AXCheckBox"].contains(role) else { return nil }
        if quickName(role: role, label: name) != nil || ["로그인", "계정선택", "다른계정사용", "signin", "login", "chooseanaccount"].contains(label) {
            return .credentials
        }
        // Exact, non-transactional information links only. A booking button,
        // an ambiguous label, or a second name still requires manual action.
        if ["AXLink", "AXMenuItem"].contains(role),
           ["예매안내", "승차권예매안내", "예매방법", "승차권예매방법"].contains(label) { return nil }
        if ["결제", "예매", "예약하기", "예약확정", "발권", "구매", "주문하기", "송금", "paynow", "placeorder", "checkout", "buynow", "confirmbooking", "purchase"].contains(where: label.contains)
            || ["예약", "pay", "buy", "booknow"].contains(label) { return .payment }
        return nil
    }

    static func privateField(_ n: AXNode, role: String) -> Bool {
        guard AXNode.textRoles.contains(role) else { return false }
        let names = [n.identifier, n.title, n.label, n.string(kAXPlaceholderValueAttribute) ?? "", n.string(kAXHelpAttribute) ?? ""]
        return names.contains { !$0.isEmpty && classify(role: role, secure: false, name: $0) == .credentials }
    }

    // A title and an AX description may repeat or qualify the same action.
    // Check each separately before considering split labels.
    static func actionKind(role: String, names: [String]) -> Kind? {
        for name in names where !name.isEmpty {
            if let kind = classify(role: role, secure: false, name: name) { return kind }
        }
        let distinct = names.reduce(into: [String]()) { result, name in
            if !name.isEmpty && !result.contains(name) { result.append(name) }
        }
        return classify(role: role, secure: false, name: distinct.joined(separator: " "))
    }

    static func inspect(_ hit: AXNode?) -> ManualHandoff? {
        var candidate = hit
        for _ in 0..<5 {
            guard let n = candidate else { break }
            if n.isSecure || quickName(role: n.role, label: n.title) != nil || quickName(role: n.role, label: n.label) != nil {
                return ManualHandoff(.credentials, target: n)
            }
            if let kind = actionKind(role: n.role, names: [n.title, n.label, n.string(kAXPlaceholderValueAttribute) ?? ""]) {
                return ManualHandoff(kind, target: n)
            }
            candidate = n.parent
        }
        return nil
    }

    /// A stale point alone never justifies drawing a frame.
    public func verifiedFrame() -> CGRect? {
        guard let node, let pid, let window, let r = original,
              pid == NSWorkspace.shared.frontmostApplication?.processIdentifier,
              node.enabled, r.width >= 4, r.height >= 4, r.width <= 1400, r.height <= 240,
              r.origin.x.isFinite, r.origin.y.isFinite, node.frame == r,
              let front = AXNode.application(pid: pid).node(kAXFocusedWindowAttribute),
              CFEqual(window.element, front.element),
              let current = Self.inspect(AXNode.systemWide.element(at: CGPoint(x: r.midX, y: r.midY))),
              current.kind == kind, let found = current.node, CFEqual(found.element, node.element)
        else { return nil }
        return r
    }

    public static func safeToLeave() -> Bool {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              case .none = SecureFieldMask.probeFocused(.screen(front: pid)) else { return false }
        return inspect(AXNode.application(pid: pid).focused) == nil
    }
}
