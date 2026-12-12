import SwiftUI

@main
struct VRUMessengerApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var core = MessengerCore.shared
    @State private var showSignIn = false

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                Group {
                    if core.state == "loggedOut" {
                        VStack(spacing: 18) {
                            Image("VRULogo")
                                .resizable()
                                .frame(width: 78, height: 78)
                                .clipShape(.rect(cornerRadius: 20))
                                .accessibilityHidden(true)
                            Text("Đăng nhập bằng tài khoản Facebook để mở hộp thư Messenger.")
                                .multilineTextAlignment(.center)
                            Button("Đăng nhập Facebook") { showSignIn = true }
                                .buttonStyle(.borderedProminent)
                        }
                        .padding()
                    } else if core.state == "starting" || (core.state == "connecting" && core.inbox.isEmpty) {
                        ProgressView("Đang kết nối Messenger")
                    } else {
                        InboxView(core: core)
                    }
                }
                .navigationTitle(core.state == "loggedOut" ? "VRUMessenger" : "Hộp thư")
                .navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $showSignIn) {
                    NavigationStack {
                        FacebookSignIn { cookies in
                            showSignIn = false
                            Task {
                                do { let _: EmptyReply = try await core.request("login", params: ["cookies": cookies]) }
                                catch { core.issue = "Phiên đăng nhập Facebook chưa được Messenger chấp nhận." }
                            }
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
                Task { try? await core.action("app.setActive", params: ["enabled": phase == .active]) }
            }
        }
    }
}

extension Color {
    static let vruBlue = Color(red: 0.035, green: 0.36, blue: 0.86)
}
