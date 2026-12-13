// Remote Play of the PlayStation app as a page of Xenith. Its cloud library is left out.
import SwiftUI

private struct RemotePlayPage: View {
    let close: () -> Void
    @State private var accountSession = SecureStore.shared.npsso
    @State private var showsSignIn = false

    var body: some View {
        NavigationStack {
            RemotePlayView(accountSession: accountSession) { showsSignIn = true }
                .navigationTitle("Remote Play")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Library", systemImage: "chevron.left", action: close)
                    }
                    ToolbarItem(placement: .topBarTrailing) { account }
                }
        }
        .preferredColorScheme(.dark)
        .tint(Color(red: 0.55, green: 0.75, blue: 1))
        .sheet(isPresented: $showsSignIn) {
            SonySignIn { session in
                SecureStore.shared.npsso = session
                accountSession = session
            }
        }
    }

    @ViewBuilder
    private var account: some View {
        if accountSession.isEmpty {
            Button("Sign In", systemImage: "person.crop.circle") { showsSignIn = true }
        } else {
            Menu("PlayStation Account", systemImage: "person.crop.circle") {
                Button("Sign In Again", systemImage: "arrow.clockwise") { showsSignIn = true }
                Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    SecureStore.shared.npsso = ""
                    accountSession = ""
                }
            }
        }
    }
}

@_cdecl("XenithAppPage")
public func xenithAppPage(_ close: @escaping @convention(block) () -> Void) -> UnsafeMutableRawPointer {
    Unmanaged.passRetained(UIHostingController(rootView: RemotePlayPage(close: close))).toOpaque()
}

// The player turns the phone to landscape through its app delegate; Xenith's asks here.
@_cdecl("XenithAppOrientations")
public func xenithAppOrientations() -> UInt { AppOrientationLock.maskForAppDelegate.rawValue }
