//
// SPDX-License-Identifier: AGPL-3.0-only.
// Please see LICENSE in the repository root.
//

import KeychainAccess
import SwiftUI

struct VRUTranslationInput: Identifiable {
    let id = UUID()
    let text: String
    let composerMode: ComposerMode?

    var canReplaceDraft: Bool {
        composerMode != nil && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct VRUTranslationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("VRUTranslation.targetLanguage") private var language = "vi"
    @State private var source = ""
    @State private var code = ""
    @State private var result: String?
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    let input: VRUTranslationInput
    var replaceDraft: ((String) -> Bool)?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $source)
                        .frame(minHeight: 90)
                        .accessibilityLabel(UntranslatedL10n.screenVruTranslationSourceIos)
                    PasteButton(payloadType: String.self) { values in
                        guard let value = values.first else { return }
                        source = value
                    }
                    Picker(UntranslatedL10n.screenVruTranslationLanguageIos, selection: $language) {
                        Text("Tiếng Việt").tag("vi")
                        Text("English").tag("en")
                        Text("Русский").tag("ru")
                        Text("中文").tag("zh")
                        Text("한국어").tag("ko")
                        Text("日本語").tag("ja")
                    }
                    SecureField(UntranslatedL10n.screenVruTranslationCodeIos, text: $code)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text(UntranslatedL10n.screenVruTranslationDisclosureIos)
                }
                .disabled(task != nil)

                Button(UntranslatedL10n.actionVruTranslateIos, action: translate)
                    .disabled(task != nil || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if task != nil {
                    ProgressView()
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
                if let result {
                    Section {
                        Text(result).textSelection(.enabled)
                        Button(L10n.actionCopy) { UIPasteboard.general.string = result }
                        if let replaceDraft, input.canReplaceDraft, source == input.text {
                            Button(UntranslatedL10n.screenVruTranslationUseDraftIos) {
                                if replaceDraft(result) {
                                    dismiss()
                                } else {
                                    error = UntranslatedL10n.screenVruTranslationDraftChangedIos
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(UntranslatedL10n.actionVruTranslateIos)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.actionClose) { dismiss() }
                }
            }
            .task {
                source = input.text
                code = (try? VRUTranslationService.keychain.get("access-code")) ?? ""
            }
            .onDisappear { task?.cancel() }
            .onChange(of: source) { result = nil }
            .onChange(of: language) { result = nil }
        }
    }

    private func translate() {
        let accessCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        error = nil
        result = nil
        task = Task { @MainActor in
            defer { task = nil }
            do {
                let translation = try await VRUTranslationService.translate(source, language: language, code: accessCode)
                try Task.checkCancellation()
                result = translation
                do {
                    try VRUTranslationService.keychain.set(accessCode, key: "access-code")
                } catch {
                    self.error = UntranslatedL10n.screenVruTranslationCodeSaveErrorIos
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
        }
    }
}

private enum VRUTranslationService {
    static var keychain: Keychain {
        Keychain(service: "com.subprao2.vrumessenger.translation").accessibility(.whenUnlockedThisDeviceOnly)
    }

    static func translate(_ text: String, language: String, code: String) async throws -> String {
        let endpoint = URL(string: "https://tool.vruspeed.com/api/vrugram/translate")!
        var request = URLRequest(url: endpoint, timeoutInterval: 28)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(code)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(["draft": text, "language": language])

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        guard status != 401, status != 403 else { throw TranslationError.accessDenied }
        guard status == 200,
              let reply = try? JSONDecoder().decode(Reply.self, from: data),
              !reply.translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranslationError.unavailable
        }
        return reply.translation
    }

    private struct Reply: Decodable {
        let translation: String
    }

    private enum TranslationError: LocalizedError {
        case accessDenied
        case unavailable

        var errorDescription: String? {
            switch self {
            case .accessDenied: UntranslatedL10n.screenVruTranslationAccessDeniedIos
            case .unavailable: UntranslatedL10n.screenVruTranslationUnavailableIos
            }
        }
    }
}
