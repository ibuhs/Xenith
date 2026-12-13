import SwiftUI

struct RemotePlayView: View {
    let accountSession: String
    let onSignIn: () -> Void

    @StateObject private var remote = RemotePlayStore()
    @State private var showsPairing = false
    @State private var consoleToForget: PairedConsole?
    @State private var selectedDevice: (OnlineConsole, OnlineSelection)?

    var body: some View {
        Group {
            if remote.consoles.isEmpty {
                ContentUnavailableView {
                    Label("Pair your console", systemImage: "gamecontroller")
                } description: {
                    Text("Connect your iPhone and your PS4 or PS5 to the same network for first-time pairing.")
                } actions: {
                    Button("Pair a Console") { showsPairing = true }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                List(remote.consoles) { console in
                    HStack {
                        Button {
                            remote.playLocally(console)
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(console.name).font(.headline)
                                    Text("\(console.kind.rawValue) · \(console.address)")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: "play.circle")
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Streams from this console over your local network")

                        Menu("Console Options", systemImage: "ellipsis.circle") {
                            Button("Play on Local Network", systemImage: "wifi") { remote.playLocally(console) }
                            Button("Play over Internet", systemImage: "network") {
                                if accountSession.isEmpty { onSignIn() }
                                else { remote.playOnline(console, accountSession: accountSession) }
                            }
                            Button("Wake Console", systemImage: "power") { remote.wake(console) }
                            Button("Forget Console", systemImage: "trash", role: .destructive) { consoleToForget = console }
                        }
                        .labelStyle(.iconOnly)
                    }
                }
            }
        }
        .toolbar {
            if !remote.consoles.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Pair a Console", systemImage: "plus") { showsPairing = true }
                }
            }
        }
        .sheet(isPresented: $showsPairing) {
            PairConsoleView(remote: remote, accountSession: accountSession)
        }
        .sheet(item: $remote.onlineSelection, onDismiss: connectToSelectedDevice) { selection in
            NavigationStack {
                List(selection.devices) { device in
                    Button(device.name) {
                        selectedDevice = (device, selection)
                        remote.onlineSelection = nil
                    }
                }
                .navigationTitle("Select Your PS5")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { remote.onlineSelection = nil }
                    }
                }
            }
        }
        .overlay {
            if remote.isLookingUpConsole {
                ZStack {
                    Color.black.opacity(0.5).ignoresSafeArea()
                    VStack(spacing: 16) {
                        ProgressView("Connecting to PlayStation Network…")
                        Button("Cancel", action: remote.cancelLookup)
                    }
                    .padding(24)
                    .background(.regularMaterial, in: .rect(cornerRadius: 20))
                }
            }
        }
        .alert("Remote Play", isPresented: Binding(
            get: { remote.message != nil },
            set: { if !$0 { remote.message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(remote.message ?? "")
        }
        .confirmationDialog("Forget this console?", isPresented: Binding(
            get: { consoleToForget != nil },
            set: { if !$0 { consoleToForget = nil } }
        ), titleVisibility: .visible, presenting: consoleToForget) { console in
            Button("Forget Console", role: .destructive) { remote.forget(console) }
        } message: { console in
            Text("Pair \(console.name) again to reconnect.")
        }
        .fullScreenCover(item: $remote.connection) { info in
            StreamView(connectInfo: info)
        }
        .onChange(of: accountSession) { _, _ in remote.accountChanged() }
    }

    private func connectToSelectedDevice() {
        guard let (device, selection) = selectedDevice else { return }
        selectedDevice = nil
        remote.select(device, for: selection)
    }
}
