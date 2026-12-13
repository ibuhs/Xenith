import SwiftUI
import WebKit

struct SonySignIn: View {
    @Environment(\.dismiss) private var dismiss
    @State private var attempt = UUID()
    @State private var errorMessage: String?
    let onSignIn: (String) -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                SonySignInPage(onResult: receiveResult)
                    .id(attempt)

                if let errorMessage {
                    ContentUnavailableView {
                        Label("Sign-in incomplete", systemImage: "person.crop.circle.badge.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Try Again") {
                            self.errorMessage = nil
                            attempt = UUID()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .background(.background)
                }
            }
            .navigationTitle("Sign in to PlayStation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func receiveResult(_ result: Result<String, SignInError>) {
        switch result {
        case .success(let token):
            onSignIn(token)
            dismiss()
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }
}

private enum SignInError: LocalizedError {
    case network
    case unexpectedRedirect
    case missingSession

    var errorDescription: String? {
        switch self {
        case .network: "Sony’s sign-in page couldn’t load. Check your connection and try again."
        case .unexpectedRedirect: "Sony’s sign-in page redirected outside the PlayStation sign-in service."
        case .missingSession: "Sony didn’t return a PlayStation session. Sign in again to continue."
        }
    }
}

private struct SonySignInPage: UIViewRepresentable {
    let onResult: (Result<String, SignInError>) -> Void

    private static let accountHost = "ca.account.sony.com"
    private static let callback = URL(string: "https://remoteplay.dl.playstation.net/remoteplay/redirect")!
    private static let sessionURL = URL(string: "https://ca.account.sony.com/api/v1/ssocookie")!

    private static var loginURL: URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = accountHost
        components.path = "/api/authz/v3/oauth/authorize"
        components.queryItems = [
            URLQueryItem(name: "client_id", value: "ba495a24-818c-472b-b12d-ff231c1b5745"),
            URLQueryItem(name: "redirect_uri", value: callback.absoluteString),
            URLQueryItem(name: "scope", value: "psn:clientapp"),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "service_entity", value: "urn:service-entity:psn"),
            URLQueryItem(name: "smcid", value: "remoteplay"),
            URLQueryItem(name: "cid", value: UUID().uuidString.lowercased())
        ]
        return components.url!
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: Self.loginURL))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onResult: onResult)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let onResult: (Result<String, SignInError>) -> Void
        private var completed = false

        init(onResult: @escaping (Result<String, SignInError>) -> Void) {
            self.onResult = onResult
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.targetFrame?.isMainFrame == true else { return .allow }
            guard let url = action.request.url, url.scheme == "https", let host = url.host?.lowercased() else {
                return .cancel
            }
            let sonyDomains = ["sony.com", "playstation.com", "playstation.net", "sonyentertainmentnetwork.com"]
            if sonyDomains.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) {
                return .allow
            }
            finish(.failure(.unexpectedRedirect))
            return .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !completed, let url = webView.url else { return }

            if url.host == SonySignInPage.callback.host, url.path == SonySignInPage.callback.path {
                webView.load(URLRequest(url: SonySignInPage.sessionURL))
            } else if url.host == SonySignInPage.accountHost, url.path == SonySignInPage.sessionURL.path {
                Task { @MainActor in
                    let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
                    if let session = cookies.first(where: {
                        $0.name == "npsso" && !$0.value.isEmpty &&
                        [SonySignInPage.accountHost, "account.sony.com", "sony.com"].contains($0.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")))
                    }) {
                        finish(.success(session.value))
                    } else {
                        finish(.failure(.missingSession))
                    }
                }
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            let error = error as NSError
            guard error.domain != NSURLErrorDomain || error.code != NSURLErrorCancelled else { return }
            finish(.failure(.network))
        }

        private func finish(_ result: Result<String, SignInError>) {
            guard !completed else { return }
            completed = true
            onResult(result)
        }
    }
}
