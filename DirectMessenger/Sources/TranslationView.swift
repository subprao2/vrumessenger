import Security
import SwiftUI

struct TranslationView: View {
    let text: String
    let replaceDraft: ((String) -> Bool)?
    var showInChat: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @AppStorage("translation.language") private var language = "vi"
    @AppStorage("translation.autoIncoming") private var autoIncoming = false
    @AppStorage("translation.autoOutgoing") private var autoOutgoing = false
    @AppStorage("translation.outgoingLanguage") private var outgoingLanguage = "ru"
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
                    HStack {
                        languageShortcut("Tiếng Nga", code: "ru")
                        languageShortcut("Tiếng Việt", code: "vi")
                        languageShortcut("Tiếng Anh", code: "en")
                    }
                    Picker("Ngôn ngữ đích", selection: $language) {
                        Text("Tiếng Nga · Русский").tag("ru")
                        Text("Tiếng Việt").tag("vi")
                        Text("Tiếng Anh").tag("en")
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
                Section {
                    Toggle("Tự động dịch tin khách", isOn: $autoIncoming)
                } footer: {
                    Text("Khi bật, tin khách trong đoạn chat đang mở được gửi đến dịch vụ VRUGram để dịch sang tiếng Việt. Dịch tự động dùng mã truy cập đã lưu sau lần dịch thành công.")
                }
                Section {
                    Toggle("Tự động dịch khi gửi", isOn: $autoOutgoing)
                    if autoOutgoing {
                        Picker("Ngôn ngữ gửi cho khách", selection: $outgoingLanguage) {
                            Text("Tiếng Nga").tag("ru")
                            Text("Tiếng Anh").tag("en")
                            Text("Tiếng Việt").tag("vi")
                        }
                    }
                } footer: {
                    Text("Nội dung được dịch qua VRUGram trước khi gửi. Nếu dịch lỗi, bản nháp được giữ lại.")
                }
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

    private func languageShortcut(_ label: String, code: String) -> some View {
        Button {
            language = code
        } label: {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 38)
                .foregroundStyle(language == code ? Color.white : Color.vruBlue)
                .background(language == code ? Color.vruBlue : Color.vruBlue.opacity(0.10), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(language == code ? .isSelected : [])
    }

    private func translate() async {
        isLoading = true
        result = nil
        issue = nil
        defer { isLoading = false }

        let accessCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            result = try await VRUTranslation.translate(text.isEmpty ? input : text, language: language, code: accessCode)
            if !TranslationAccessCode.save(accessCode) {
                issue = "Không lưu được mã truy cập vào Keychain."
            }
        } catch {
            issue = error.localizedDescription
        }
    }
}

enum VRUTranslation {
    static func translate(_ text: String, language: String, code: String) async throws -> String {
        let endpoint = URL(string: "https://tool.vruspeed.com/api/vrugram/translate")!
        var request = URLRequest(url: endpoint, timeoutInterval: 28)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(code)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(["draft": text, "language": language])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure.request
        }
        let translation = try JSONDecoder().decode(Reply.self, from: data).translation
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !translation.isEmpty else { throw Failure.empty }
        return translation
    }

    private struct Reply: Decodable {
        let translation: String
    }

    private enum Failure: LocalizedError {
        case request, empty

        var errorDescription: String? {
            switch self {
            case .request: return "Yêu cầu dịch thất bại. Hãy kiểm tra mã truy cập."
            case .empty: return "Dịch vụ chưa trả về bản dịch."
            }
        }
    }
}

enum TranslationAccessCode {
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
