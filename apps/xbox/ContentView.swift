import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var browser = CloudBrowser()

    var body: some View {
        GeometryReader { geometry in
            // The Duo's inner display can be wide with a regular vertical size class.
            let insets = geometry.safeAreaInsets
            let width = geometry.size.width + insets.leading + insets.trailing
            let height = geometry.size.height + insets.top + insets.bottom
            let showsPopup = browser.pages.count > 1
            let usesFullscreenLayout = width > height && !showsPopup

            let pad = CloudPad.shared.shown && !showsPopup  // touch controls, down to the screen's edge

            CloudWebView(pages: browser.pages, pad: pad)
                .ignoresSafeArea(.container, edges: usesFullscreenLayout || pad ? [.horizontal, .bottom] : [])
                .overlay { playerStatus }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if showsPopup {
                        Button("Close Window", systemImage: "xmark", action: browser.closePopup)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Color(white: 0.09))
                    }
                }
                .statusBarHidden(usesFullscreenLayout)
        }
        .background {
            Color.black.ignoresSafeArea()
        }
        .preferredColorScheme(.dark)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                browser.activePage.focus()
            }
        }
    }

    @ViewBuilder
    private var playerStatus: some View {
        switch browser.activePage.state {
        case .loading:
            ProgressView("Connecting to Xbox Cloud Gaming…")
                .padding()
                .background(.black, in: .rect(cornerRadius: 12))
                .allowsHitTesting(false)
        case .ready:
            EmptyView()
        case .failed(let message):
            ContentUnavailableView {
                Label("Can’t open this page", systemImage: "exclamationmark.circle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again", action: browser.retry)
                    .buttonStyle(.borderedProminent)
                Link("Open in Browser", destination: CloudBrowser.homeURL)
            }
            .background(.black)
        }
    }
}
