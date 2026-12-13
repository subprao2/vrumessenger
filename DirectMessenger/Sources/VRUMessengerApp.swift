import SwiftUI

@main
struct VRUMessengerApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var core = MessengerCore.shared
    @State private var showSignIn = false
    @State private var showAccounts = false
    @State private var pendingAccountSignIn = false
    @State private var addingAccount = false
    @State private var signInProxy: MessengerProxy?

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                Group {
                    if core.allAccounts {
                        InboxView(core: core, showAccounts: { showAccounts = true }).id(core.profileID)
                    } else if core.state == "loggedOut" {
                        VStack(spacing: 18) {
                            Image("VRULogo")
                                .resizable()
                                .frame(width: 78, height: 78)
                                .clipShape(.rect(cornerRadius: 20))
                                .accessibilityHidden(true)
                            Text("Đăng nhập bằng tài khoản Facebook để mở hộp thư Messenger.")
                                .multilineTextAlignment(.center)
                            Button("Đăng nhập Facebook") {
                                let proxy = core.currentProxy()
                                if proxy == nil, core.profiles.first(where: { $0.id == core.profileID })?.proxyEnabled == true {
                                    core.issue = "Không đọc được proxy của tài khoản từ Keychain."
                                    return
                                }
                                addingAccount = false
                                signInProxy = proxy
                                showSignIn = true
                            }
                                .buttonStyle(.borderedProminent)
                            Button("Tài khoản và proxy") { showAccounts = true }
                        }
                        .padding()
                    } else if core.state == "starting" || (core.state == "connecting" && core.inbox.isEmpty) {
                        VStack(spacing: 16) {
                            ProgressView("Đang kết nối Messenger")
                            Button("Tài khoản và proxy") { showAccounts = true }
                        }
                    } else {
                        InboxView(core: core, showAccounts: { showAccounts = true }).id(core.profileID)
                    }
                }
                .navigationTitle(core.state == "loggedOut" ? "VRUMessenger" : "Hộp thư")
                .navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $showAccounts, onDismiss: {
                    if pendingAccountSignIn {
                        pendingAccountSignIn = false
                        showSignIn = true
                    }
                }) {
                    MessengerAccountsView(core: core) { proxy in
                        addingAccount = true
                        signInProxy = proxy
                        pendingAccountSignIn = true
                        showAccounts = false
                    }
                }
                .sheet(isPresented: $showSignIn) {
                    NavigationStack {
                        FacebookSignIn(proxy: signInProxy) { cookies in
                            showSignIn = false
                            let proxy = signInProxy
                            let adding = addingAccount
                            Task { await core.login(cookies, proxy: proxy, adding: adding) }
                        }
                        .navigationTitle("Đăng nhập Facebook")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("Đóng") { showSignIn = false } }
                    }
                }
                .alert("VRUMessenger", isPresented: Binding(get: { core.issue != nil }, set: { if !$0 { core.issue = nil } })) {
                    Button("OK") { core.issue = nil }
                } message: {
                    Text(core.issue ?? "")
                }
            }
            .tint(Color.vruBlue)
            .task { core.start() }
            .onChange(of: scenePhase) { _, phase in
                guard core.state != "starting" else { return }
                Task { await core.setAppActive(phase == .active) }
            }
        }
    }
}

extension Color {
    static let vruBlue = Color(red: 0.035, green: 0.36, blue: 0.86)
}
