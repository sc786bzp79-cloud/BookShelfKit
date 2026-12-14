import SwiftUI
import WebKit

/// Shows Amazon's own sign-in page and catches the one-time code when you finish.
struct AudibleLoginSheet: View {
    let session: AudibleAuth.LoginSession
    let onCode: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            AudibleWebView(url: session.url, onCode: onCode)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Sign in to Audible")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: onCancel)
                    }
                }
        }
    }
}

struct AudibleWebView: UIViewRepresentable {
    let url: URL
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent() // nothing kept after sign-in
        let view = WKWebView(frame: .zero, configuration: config)
        view.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 15_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
        view.navigationDelegate = context.coordinator
        context.coordinator.watch(view)
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let onCode: (String) -> Void
        private var finished = false
        private var urlObservation: NSKeyValueObservation?

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        /// Backup: also watch the page address, in case the redirect skips the delegate.
        func watch(_ view: WKWebView) {
            urlObservation = view.observe(\.url, options: [.new]) { [weak self] webView, _ in
                guard let url = webView.url else { return }
                Task { @MainActor in self?.check(url) }
            }
        }

        private func check(_ url: URL) {
            guard !finished, let code = AudibleAuth.authorizationCode(from: url) else { return }
            finished = true
            onCode(code)
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url, AudibleAuth.authorizationCode(from: url) != nil {
                decisionHandler(.cancel)
                check(url)
                return
            }
            decisionHandler(.allow)
        }
    }
}
