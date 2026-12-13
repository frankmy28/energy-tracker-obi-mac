import SwiftUI
import WebKit

/// Sheet with OBI's login page. The redirect to Home Assistant's URL is intercepted and never
/// loaded; its code is exchanged for tokens.
struct OAuthLoginView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel = OAuthLoginViewModel()
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "lock.fill").foregroundStyle(.secondary)
                Text(verbatim: viewModel.currentHost ?? OAuthConfig.authorizeURL.host() ?? "")
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                if viewModel.phase == .loading || viewModel.phase == .exchanging {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(10)
            Divider()

            ZStack {
                OAuthWebView(
                    url: viewModel.authorizationURL,
                    onPageLoaded: { viewModel.pageLoaded(host: $0) },
                    onFailure: { viewModel.pageFailed($0) },
                    onRedirect: { url in
                        Task {
                            await viewModel.handleRedirect(
                                url,
                                exchange: { code, verifier in try await model.oauth.exchange(code: code, verifier: verifier) },
                                signIn: { try model.didSignIn(with: $0) }
                            )
                            if viewModel.phase == .done { dismiss() }
                        }
                    }
                )
                .id(attempt)

                if viewModel.phase == .exchanging {
                    Color(nsColor: .windowBackgroundColor).opacity(0.85)
                    ProgressView("Signing in…")
                }
            }

            Divider()
            HStack {
                if case .failed(let message) = viewModel.phase {
                    Label(message, systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                        .lineLimit(2)
                    Spacer()
                    Button("Try again") {
                        viewModel = OAuthLoginViewModel()
                        attempt += 1
                    }
                } else {
                    Text("Sign in with your OBI account. Your password is not stored by this app.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(10)
        }
        .frame(width: 520, height: 680)
    }
}

/// `WKWebView` with a private, non-persistent data store (no OBI cookies kept after the sheet).
private struct OAuthWebView: NSViewRepresentable {
    let url: URL
    let onPageLoaded: (String?) -> Void
    let onFailure: (String) -> Void
    let onRedirect: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: OAuthWebView
        init(parent: OAuthWebView) { self.parent = parent }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            if let url = navigationAction.request.url, OAuthConfig.isRedirect(url) {
                parent.onRedirect(url)
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.onPageLoaded(webView.url?.host())
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        /// Links that open a new window load in the same view instead.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            return nil
        }

        private func report(_ error: Error) {
            let nsError = error as NSError
            // Cancelled loads (our own redirect interception) are not failures.
            if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled { return }
            if nsError.domain == "WebKitErrorDomain", nsError.code == 102 { return } // frame load interrupted
            parent.onFailure(error.localizedDescription)
        }
    }
}
