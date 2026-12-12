import SwiftUI

@main
struct VRUMessengerApp: App {
    @StateObject private var core = MessengerCore.shared
    @State private var showSignIn = false

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                Group {
                    if core.state == "loggedOut" {
                        VStack(spacing: 18) {
                            Text("Đăng nhập bằng tài khoản Facebook để mở hộp thư Messenger.")
                                .multilineTextAlignment(.center)
                            Button("Đăng nhập Facebook") { showSignIn = true }
                                .buttonStyle(.borderedProminent)
                        }
                        .padding()
                    } else if core.state == "starting" || (core.state == "connecting" && core.inbox.isEmpty) {
                        ProgressView("Đang kết nối Messenger")
                    } else {
                        List(core.inbox.sorted { $0.lastActivity > $1.lastActivity }) { thread in
                            NavigationLink {
                                ConversationView(thread: thread, core: core)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(thread.name).fontWeight(thread.unreadCount > 0 ? .semibold : .regular)
                                    Text(thread.snippet).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                        .overlay {
                            if core.inbox.isEmpty {
                                ContentUnavailableView("Chưa có hội thoại", systemImage: "message")
                            }
                        }
                    }
                }
                .navigationTitle("VRUMessenger")
                .toolbar {
                    if core.state == "connected" {
                        Button("Đăng xuất") {
                            Task {
                                do { let _: EmptyReply = try await core.request("logout") }
                                catch { core.issue = "Không thể đăng xuất. Hãy thử lại." }
                            }
                        }
                    }
                }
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
            .task { core.start() }
        }
    }
}

private struct ConversationView: View {
    let thread: Conversation
    @ObservedObject var core: MessengerCore

    @State private var messages: [Message] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var translation: TranslationInput?

    var body: some View {
        List(messages) { message in
            Text(message.text.isEmpty ? "Tin nhắn đa phương tiện" : message.text)
                .frame(maxWidth: .infinity, alignment: message.isFromMe ? .trailing : .leading)
                .contextMenu {
                    if !message.text.isEmpty {
                        Button("Dịch tin nhắn", systemImage: "translate") {
                            translation = TranslationInput(text: message.text, draft: false)
                        }
                    }
                }
        }
        .navigationTitle(thread.name)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            HStack {
                TextField("Tin nhắn", text: $draft, axis: .vertical)
                Button("Dịch") { translation = TranslationInput(text: draft, draft: true) }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Gửi", action: send)
                    .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
            .background(.regularMaterial)
        }
        .task(id: core.revision) {
            let method = messages.isEmpty ? "messages.list" : "messages.stored"
            guard let page: MessagePage = try? await core.request(method, params: ["threadID": thread.id, "limit": 100]),
                  !Task.isCancelled else { return }
            messages = page.messages ?? []
        }
        .sheet(item: $translation) { item in
            TranslationView(text: item.text, replaceDraft: item.draft ? { result in
                guard draft == item.text else { return false }
                draft = result
                return true
            } : nil)
        }
    }

    private func send() {
        let text = draft
        sending = true
        Task {
            defer { sending = false }
            do {
                let _: EmptyReply = try await core.request("messages.send", params: ["threadID": thread.id, "text": text])
                if draft == text { draft = "" }
            } catch {
                core.issue = "Không gửi được tin nhắn. Bản nháp vẫn còn."
            }
        }
    }

    private struct TranslationInput: Identifiable {
        let id = UUID()
        let text: String
        let draft: Bool
    }
}
