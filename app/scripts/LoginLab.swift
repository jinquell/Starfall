import AppKit
import WebKit

// Disposable window for the opt-in browser handoff test. No shared website
// storage, accounts, form submission, scripting or navigation to providers.
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let config = WKWebViewConfiguration()
config.websiteDataStore = .nonPersistent()
let web = WKWebView(frame: .zero, configuration: config)
let screen = NSScreen.main!.visibleFrame
let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: min(1250, screen.width - 100), height: min(1080, screen.height - 90)),
    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
window.contentView = web
window.title = "Starglint · LoginLab"
window.center()
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
final class Navigation: NSObject, WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        print("Loaded", webView.url?.host ?? "local", webView.title ?? "")
        fflush(stdout)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        print(error.localizedDescription)
        exit(1)
    }
}
let observer = Navigation()
web.navigationDelegate = observer
switch CommandLine.arguments.last {
case "ticket": web.load(URLRequest(url: URL(string: "https://www.korail.com/ticket")!))
case "theme": web.load(URLRequest(url: URL(string: "https://korail.com/tour/train/search")!))
case "korail": web.load(URLRequest(url: URL(string: "https://www.korail.com/ticket/login")!))
case "github": web.load(URLRequest(url: URL(string: "https://github.com/login")!))
case "local":
    web.loadHTMLString("""
        <html lang="ko"><body style="margin:150px">
        <input placeholder="로그인 아이디"><input type="password" placeholder="비밀번호"><button>로그인</button>
        </body></html>
        """, baseURL: nil)
default: exit(2)
}
app.run()
