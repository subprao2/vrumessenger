import SwiftUI

struct CustomerNote: Codable {
    var text = ""
    var tags: [String] = []
}

struct CustomerNoteEditor: View {
    @Environment(\.dismiss) private var dismiss
    let customer: String
    let save: (CustomerNote) throws -> Void

    @State private var note: CustomerNote
    @State private var tagInput: String
    @State private var saveFailed = false

    init(customer: String, note: CustomerNote, save: @escaping (CustomerNote) throws -> Void) {
        self.customer = customer
        self.save = save
        _note = State(initialValue: note)
        _tagInput = State(initialValue: note.tags.joined(separator: ", "))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Ghi chú về " + customer) {
                    TextField("Nhu cầu, ngân sách, lịch hẹn…", text: $note.text, axis: .vertical)
                        .lineLimit(4...10)
                }
                Section {
                    TextField("Ví dụ: Khách Nga, Hẹn xem phòng", text: $tagInput, axis: .vertical)
                } header: {
                    Text("Thẻ khách hàng")
                } footer: {
                    Text("Phân cách bằng dấu phẩy. Có thể tìm thẻ hoặc nội dung ghi chú ngay trong Hộp thư.")
                }
            }
            .navigationTitle("Ghi chú khách")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Hủy") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Lưu", action: saveNote) }
            }
            .alert("Chưa lưu được ghi chú", isPresented: $saveFailed) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private func saveNote() {
        var seen = Set<String>()
        let tags = tagInput.split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        do {
            try save(CustomerNote(text: note.text.trimmingCharacters(in: .whitespacesAndNewlines), tags: tags))
            dismiss()
        } catch {
            saveFailed = true
        }
    }
}
