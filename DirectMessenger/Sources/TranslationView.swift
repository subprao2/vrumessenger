import Security
import SwiftUI

struct TranslationView: View {
    let text: String
    let replaceDraft: ((String) -> Bool)?
    var showInChat: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @AppStorage("translation.language") private var language = "vi"
    @State private var code = ""
    @State private var input = ""
    @State private var result: String?
    @State private var issue: String?
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if text.isEmpty {
                        TextField("Nội dung cần dịch", text: $input, axis: .vertical)
                    } else {
                        Text(text)
                    }
                    Picker("Ngôn ngữ đích", selection: $language) {
                        Text("Tiếng Việt").tag("vi")
                        Text("English").tag("en")
                        Text("Русский").tag("ru")
                        Text("中文").tag("zh")
                        Text("한국어").tag("ko")
                        Text("日本語").tag("ja")
                    }
                    SecureField("Mã truy cập dịch VRUGram", text: $code)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("Văn bản trên được gửi tới dịch vụ VRUGram khi bạn bấm Dịch.")
                }
                .disabled(isLoading)
                Button("Dịch") { Task { await translate() } }
                    .disabled(isLoading || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              (text.isEmpty && input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                if isLoading { ProgressView() }
                if let result {
                    Text(result).textSelection(.enabled)
                    Button("Sao chép") { UIPasteboard.general.string = result }
                    if let showInChat {
                        Button("Hiện dưới tin nhắn") {
                            showInChat(result)
                            dismiss()
                        }
                    }
                    if let replaceDraft {
                        Button("Thay bản nháp") {
                            if replaceDraft(result) { dismiss() }
                            else { issue = "Bản nháp đã thay đổi. Bạn có thể sao chép bản dịch." }
                        }
                    }
                }
                if let issue { Text(issue).foregroundStyle(.red) }
            }
            .navigationTitle("Dịch")
            .toolbar { Button("Đóng") { dismiss() } }
            .task { code = TranslationAccessCode.read() ?? "" }
            .onChange(of: language) { result = nil }
            .onChange(of: input) { result = nil }
        }
    }

    private func translate() async {
        isLoading = true
        result = nil
        issue = nil
        defer { isLoading = false }

        let accessCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = URL(string: "https://tool.vruspeed.com/api/vrugram/translate")!
        var request = URLRequest(url: endpoint, timeoutInterval: 28)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(accessCode)", forHTTPHeaderField: "Authorization")

        do {
            request.httpBody = try JSONEncoder().encode(["draft": text.isEmpty ? input : text, "language": language])
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                issue = "Yêu cầu dịch thất bại. Hãy kiểm tra mã truy cập."
                return
            }
            let translation = try JSONDecoder().decode(Reply.self, from: data).translation
            guard !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                issue = "Dịch vụ chưa trả về bản dịch."
                return
            }
            result = translation
            if !TranslationAccessCode.save(accessCode) {
                issue = "Không lưu được mã truy cập vào Keychain."
            }
        } catch {
            issue = "Không thể kết nối dịch vụ dịch."
        }
    }

    private struct Reply: Decodable {
        let translation: String
    }
}

private enum TranslationAccessCode {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.subprao2.vrumessenger.direct.translation",
         kSecAttrAccount as String: "access-code"]
    }

    static func read() -> String? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ code: String) -> Bool {
        let data = Data(code.utf8)
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
