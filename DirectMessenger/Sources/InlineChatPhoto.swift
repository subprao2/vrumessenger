import ImageIO
import SwiftUI

struct InlineChatPhoto: View {
    let item: Attachment
    let messageID: String
    let height: CGFloat
    let core: MessengerCore
    let sessionGeneration: Int64
    private var isSticker: Bool { item.kind == "sticker" }
    private var retryLabel: String { isSticker ? "Tải lại sticker" : "Tải lại ảnh" }
    let open: (URL) -> Void

    @State private var image: UIImage?
    @State private var file: URL?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Button {
            if let file, image != nil { open(file) }
            else if failed { attempt += 1 }
        } label: {
            ZStack {
                Color.primary.opacity(isSticker && image != nil ? 0 : 0.08)
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: isSticker ? .fit : .fill)
                } else if failed {
                    Label(retryLabel, systemImage: "arrow.clockwise")
                        .font(.caption)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(height: height)
            .clipped()
            .clipShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(image == nil && !failed)
        .accessibilityLabel(failed ? retryLabel : (isSticker ? "Sticker" : "Ảnh đính kèm"))
        .task(id: LoadKey(messageID: messageID, path: item.localPath, attempt: attempt)) {
            await load()
        }
    }

    private func load() async {
        failed = false
        do {
            if let path = item.localPath, let thumbnail = Self.thumbnail(path: path) {
                try Task.checkCancellation()
                image = thumbnail
                file = URL(fileURLWithPath: path)
                return
            }
            guard !messageID.hasPrefix("pending:") else { return }
            let download: DownloadedFile = try await core.request("media.download", params: [
                "messageID": messageID,
                "attachmentID": item.id
            ], expectedGeneration: sessionGeneration)
            try Task.checkCancellation()
            image = Self.thumbnail(path: download.path)
            file = URL(fileURLWithPath: download.path)
            failed = image == nil
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private static func thumbnail(path: String) -> UIImage? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let source = CGImageSourceCreateWithURL(url, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 720
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    private struct LoadKey: Equatable {
        let messageID: String
        let path: String?
        let attempt: Int
    }
}
