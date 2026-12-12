import SwiftUI

struct TranslationView: View {
    let text: String
    let replaceDraft: ((String) -> Bool)?

    @Environment(\.dismiss) private var dismiss
    @AppStorage("translation.language") private var language = "vi"
    @State private var code = ""
    @State private var result: String?
    @State private var issue: String?
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(text)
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
                    .disabled(isLoading || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if isLoading { ProgressView() }
                if let result {
                    Text(result).textSelection(.enabled)
                    Button("Sao chép") { UIPasteboard.general.string = result }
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
            .onChange(of: language) { result = nil }
        }
    }

    private func translate() async {
        isLoading = true
        result = nil
        issue = nil
        defer { isLoading = false }

        let endpoint = URL(string: "https://tool.vruspeed.com/api/vrugram/translate")!
        var request = URLRequest(url: endpoint, timeoutInterval: 28)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(code.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")

        do {
            request.httpBody = try JSONEncoder().encode(["draft": text, "language": language])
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
        } catch {
            issue = "Không thể kết nối dịch vụ dịch."
        }
    }

    private struct Reply: Decodable {
        let translation: String
    }
}
