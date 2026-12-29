import Observation
import SwiftUI
import WebKit

struct CloudWebView: UIViewRepresentable {
    let pages: [CloudPage]
    let pad: Bool  // the touch controls are shown (apps/cloud/CloudPad.swift)

    func makeUIView(context: Context) -> PlayerContainer {
        PlayerContainer()
    }

    func updateUIView(_ container: PlayerContainer, context: Context) {
        container.display(pages)
        container.setNeedsLayout()
    }
}

final class PlayerContainer: UIView {
    private weak var activePage: CloudPage?
    private var shown: [WKWebView] = []

    func display(_ pages: [CloudPage]) {
        let webViews = pages.map(\.webView)
        shown = webViews
        for subview in subviews where subview is WKWebView && !webViews.contains(where: { $0 === subview }) {
            subview.removeFromSuperview()
        }
        guard let nextPage = pages.last, nextPage !== activePage else { return }

        for webView in webViews {
            if webView.superview !== self {
                webView.frame = bounds
                addSubview(webView)
            }
            webView.isHidden = webView !== nextPage.webView
        }

        activePage = nextPage
        nextPage.focus()
        nextPage.loadHomeIfNeeded()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CloudPad.shared.arrange(self, shown, alone: shown.count == 1)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        activePage?.focus()
        activePage?.loadHomeIfNeeded()
    }
}

@Observable
final class CloudPage {
    enum LoadState {
        case loading
        case ready
        case failed(String)
    }

    let webView: WKWebView
    @ObservationIgnored private var pictureWatch: NSObjectProtocol?
    var state: LoadState = .loading
    var requestedURL: URL?
    @ObservationIgnored var pendingHomeURL: URL?

    init(configuration: WKWebViewConfiguration) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.underPageBackgroundColor = .black
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        pictureWatch = CloudPicture.follow(webView)
    }

    deinit {
        if let pictureWatch { NotificationCenter.default.removeObserver(pictureWatch) }
    }

    func focus() {
        // WebKit surfaces controller events through the focused web view.
        if webView.window != nil {
            webView.becomeFirstResponder()
        }
    }

    func loadHomeIfNeeded() {
        guard webView.window != nil, let url = pendingHomeURL else { return }
        pendingHomeURL = nil
        CloudGame.load(url, in: webView)
    }
}

@Observable
final class CloudBrowser: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let homeURL = URL(string: "https://play.geforcenow.com/")!

    private static var mobileSafariUserAgent: String {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad; CPU OS" : "iPhone; CPU iPhone OS"
        let version = ProcessInfo.processInfo.operatingSystemVersion
        // GeForce NOW streams only to Safari: it reads the browser from this.
        return "Mozilla/5.0 (\(device) 18_6_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) "
            + "Version/\(version.majorVersion).\(version.minorVersion) Mobile/15E148 Safari/604.1"
    }

    private(set) var pages: [CloudPage]
    var activePage: CloudPage { pages[pages.count - 1] }

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        CloudPicture.install(in: configuration)  // Fit or Fill (apps/cloud)
        CloudPad.install(in: configuration)      // a gamepad on the screen
        CloudGame.install(in: configuration)     // which game it streams, for Continue
        // GeForce NOW asks iPhone users to add it to the Home Screen and plays as such a web app; this view already
        // runs in its own app, without browser chrome, so it says it is one.
        configuration.userContentController.addUserScript(WKUserScript(
            source: """
            if (location.origin === 'https://play.geforcenow.com') {
                // Its start page empties the address of such a web app, and with it the game a Continue card asks for. So it
                // hears "no" until it has done that, which it shows by setting jsInitStartTs; its program reads this later.
                const game = location.hash.startsWith('#/deeplink');
                Object.defineProperty(navigator, 'standalone', {
                    get: () => !(game && window.jsInitStartTs === undefined && document.readyState === 'loading'),
                    configurable: true
                });
            }
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))

        let home = CloudPage(configuration: configuration)
        home.webView.customUserAgent = Self.mobileSafariUserAgent
        home.pendingHomeURL = CloudGame.start ?? Self.homeURL
        CloudGame.start = nil
        pages = [home]
        super.init()
        configure(home)
    }

    func retry() {
        let page = activePage
        page.focus()
        page.state = .loading
        if let url = page.requestedURL, url != page.webView.url {
            page.webView.load(URLRequest(url: url))
        } else if page.webView.reload() == nil {
            page.webView.load(URLRequest(url: Self.homeURL))
        }
    }

    func closePopup() {
        if pages.count > 1 {
            pages.removeLast().webView.stopLoading()
        }
    }

    private func configure(_ page: CloudPage) {
        page.webView.navigationDelegate = self
        page.webView.uiDelegate = self
    }

    private func page(for webView: WKWebView) -> CloudPage? {
        pages.first { $0.webView === webView }
    }

    private func canDisplay(_ url: URL) -> Bool {
        // window.open() may open a blank window before setting its location.
        if url.absoluteString == "about:blank" { return true }
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }

        // GeForce NOW and NVIDIA's account, and the accounts one can sign in with or link a game library from.
        let domains = ["geforcenow.com", "nvidia.com", "nvidiagrid.net",
                       "google.com", "gstatic.com", "apple.com", "live.com", "microsoft.com", "microsoftonline.com",
                       "xbox.com", "facebook.com", "discord.com", "epicgames.com", "steampowered.com", "steamcommunity.com",
                       "ubisoft.com", "ubi.com", "ea.com", "battle.net", "blizzard.com", "gog.com"]
        return domains.contains { host == $0 || host.hasSuffix(".\($0)") }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.targetFrame?.isMainFrame == false { return .allow }
        guard let url = action.request.url else { return .cancel }

        if canDisplay(url) {
            if action.targetFrame?.isMainFrame == true {
                page(for: webView)?.requestedURL = url
            }
            return .allow
        }

        if action.navigationType == .linkActivated, ["http", "https"].contains(url.scheme ?? "") {
            await UIApplication.shared.open(url)
        } else if action.targetFrame?.isMainFrame == true {
            page(for: webView)?.state = .failed("This page went outside GeForce NOW and the sign-ins it uses.")
        }
        return .cancel
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = action.request.url, !canDisplay(url) { return nil }

        // Preserve the opener so the sign-in window can return its result to GeForce NOW.
        let popup = CloudPage(configuration: configuration)
        configure(popup)
        pages.append(popup)
        return popup.webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        guard let index = pages.firstIndex(where: { $0.webView === webView }), index > 0 else { return }
        pages.remove(at: index)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        page(for: webView)?.state = .ready
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        showFailure(error, in: webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        showFailure(error, in: webView)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        page(for: webView)?.state = .failed("The web player closed. Reload the page to continue.")
    }

    private func showFailure(_ error: any Error, in webView: WKWebView) {
        let error = error as NSError
        guard error.domain != NSURLErrorDomain || error.code != NSURLErrorCancelled else { return }
        page(for: webView)?.state = .failed(error.localizedDescription)
    }
}
