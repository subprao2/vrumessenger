import Network
import Security
import SwiftUI

struct MessengerProfile: Codable, Identifiable {
    let id: UUID
    var facebookID: String?
    var name: String
    var legacy = false
    var proxyEnabled: Bool? = nil
}

struct MessengerProxy {
    let url: URL

    init?(_ input: String) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed), let scheme = components.scheme?.lowercased(),
              (components.user == nil) == (components.password == nil), let url = components.url,
              ["http", "https", "socks5"].contains(scheme), let host = url.host, !host.isEmpty,
              let port = url.port, (1...65535).contains(port), url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/" else { return nil }
        components.scheme = scheme
        guard let normalized = components.url else { return nil }
        self.url = normalized
    }

    var configuration: ProxyConfiguration? {
        guard let host = url.host, let value = url.port, let port = NWEndpoint.Port(rawValue: UInt16(value)) else { return nil }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: port)
        var config: ProxyConfiguration
        if url.scheme?.lowercased() == "socks5" {
            config = ProxyConfiguration(socksv5Proxy: endpoint)
        } else {
            config = ProxyConfiguration(httpCONNECTProxy: endpoint,
                                        tlsOptions: url.scheme?.lowercased() == "https" ? NWProtocolTLS.Options() : nil)
        }
        config.allowFailover = false
        if let username = URLComponents(url: url, resolvingAgainstBaseURL: false)?.user, let password = URLComponents(url: url, resolvingAgainstBaseURL: false)?.password {
            config.applyCredential(username: username, password: password)
        }
        return config
    }

    static func read(_ profile: UUID) -> MessengerProxy? {
        var query = key(profile)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let address = String(data: data, encoding: .utf8) else { return nil }
        return MessengerProxy(address)
    }

    static func save(_ proxy: MessengerProxy?, for profile: UUID) -> Bool {
        let query = key(profile)
        guard let proxy else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(proxy.url.absoluteString.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var addition = query
        addition[kSecValueData as String] = data
        addition[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(addition as CFDictionary, nil) == errSecSuccess
    }

    private static func key(_ profile: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.subprao2.vrumessenger.direct.proxy",
         kSecAttrAccount as String: profile.uuidString]
    }
}

struct MessengerAccountsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var core: MessengerCore
    let add: (MessengerProxy?) -> Void

    @State private var proxyEditor: MessengerProfile?
    @State private var adding = false
    @State private var continueSignIn = false
    @State private var newProxy: MessengerProxy?

    var body: some View {
        NavigationStack {
            List {
                Section("Tài khoản Facebook") {
                    ForEach(core.profiles) { profile in
                        HStack {
                            Button {
                                core.activate(profile.id)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(profile.name)
                                    if let uid = profile.facebookID { Text(uid).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                            .buttonStyle(.plain)
                            Spacer()
                            if core.profileID == profile.id { Image(systemName: "checkmark").foregroundStyle(Color.vruBlue) }
                            Button {
                                proxyEditor = profile
                            } label: {
                                Label("Proxy của \(profile.name)", systemImage: "network")
                                    .labelStyle(.iconOnly)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    Button("Thêm tài khoản", systemImage: "person.badge.plus") { adding = true }
                }
            }
            .navigationTitle("Tài khoản")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Đóng") { dismiss() } }
            .sheet(isPresented: $adding, onDismiss: {
                guard continueSignIn else { return }
                continueSignIn = false
                add(newProxy)
            }) {
                MessengerProxyEditor(title: "Thêm tài khoản", proxy: nil, actionTitle: "Tiếp tục đăng nhập") {
                    proxy in
                    newProxy = proxy
                    continueSignIn = true
                    return true
                }
            }
            .sheet(item: $proxyEditor) { profile in
                MessengerProxyEditor(title: "Proxy", proxy: MessengerProxy.read(profile.id), actionTitle: "Lưu") {
                    core.updateProxy($0, for: profile.id)
                }
            }
        }
    }
}

struct MessengerProxyEditor: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let actionTitle: String
    let submit: (MessengerProxy?) -> Bool
    @State private var address: String
    @State private var showError = false

    init(title: String, proxy: MessengerProxy?, actionTitle: String, submit: @escaping (MessengerProxy?) -> Bool) {
        self.title = title
        self.actionTitle = actionTitle
        self.submit = submit
        _address = State(initialValue: proxy?.url.absoluteString ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Địa chỉ proxy", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    if !address.isEmpty { Button("Xóa địa chỉ") { address = "" } }
                } footer: {
                    Text("Hỗ trợ HTTP, HTTPS và SOCKS5. Ví dụ socks5://máy-chủ:1080. Để trống để kết nối trực tiếp.")
                }
                if showError { Text("Địa chỉ proxy không hợp lệ hoặc chưa lưu được.").foregroundStyle(.red) }
                Button(actionTitle) {
                    let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
                    let proxy = MessengerProxy(value)
                    guard value.isEmpty || proxy != nil, submit(proxy) else { showError = true; return }
                    dismiss()
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Đóng") { dismiss() } }
        }
    }
}
