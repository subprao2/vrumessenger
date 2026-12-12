import SwiftUI
import WebKit

struct FacebookSignIn: UIViewRepresentable {
    var proxy: MessengerProxy? = nil
    let connect: ([String: String]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(connect: connect) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        if let proxy = proxy?.configuration {
            configuration.websiteDataStore.proxyConfigurations = [proxy]
        }
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: URL(string: "https://www.facebook.com/login/")!))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let connect: ([String: String]) -> Void
        private var submitted = false

        init(connect: @escaping ([String: String]) -> Void) {
            self.connect = connect
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if action.targetFrame?.isMainFrame != false {
                return url.scheme == "https" && isFacebook(url.host) ? .allow : .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !submitted, let url = webView.url, isFacebook(url.host),
                  !["/login", "/checkpoint", "/two_step_verification", "/recover", "/challenge"].contains(where: { url.path.hasPrefix($0) }) else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] records in
                guard let self, !self.submitted else { return }
                var cookies: [String: String] = [:]
                for cookie in records where self.isFacebook(cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))) {
                    cookies[cookie.name] = cookie.value
                }
                guard let account = cookies["c_user"], !account.isEmpty, account.utf8.allSatisfy({ (48...57).contains($0) }),
                      let session = cookies["xs"], !session.isEmpty else { return }
                self.submitted = true
                self.connect(cookies)
            }
        }

        private func isFacebook(_ host: String?) -> Bool {
            guard let host = host?.lowercased() else { return false }
            return host == "facebook.com" || host.hasSuffix(".facebook.com")
        }
    }
}
