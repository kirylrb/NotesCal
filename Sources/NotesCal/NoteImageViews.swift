import SwiftUI
import AppKit

// MARK: - Note attachment image

struct NoteImageThumb: View {
    let url: URL
    // Avoids @State macro issues on some toolchains.
    @StateObject private var model = NoteImageModel()

    var body: some View {
        Group {
            if let image = model.image {
                // Like Notes: up to the note's width (never upscaled), centered
                // when narrower, rounded corners, no border.
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: min(image.size.width, 560), maxHeight: 420)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onTapGesture {
                        NSWorkspace.shared.open(url)
                    }
                    .help("Open image")
            } else if model.failed {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 200, minHeight: 80)
            } else {
                ProgressView()
                    .frame(maxWidth: 200, minHeight: 80)
            }
        }
        .task(id: url) {
            await model.load(url)
        }
    }
}

@MainActor
final class NoteImageModel: ObservableObject {
    @Published var image: NSImage?
    @Published var failed = false

    func load(_ url: URL) async {
        image = nil
        failed = false
        let path = url.path
        let img = await Task.detached(priority: .userInitiated) {
            NSImage(contentsOfFile: path)
        }.value
        if let img {
            image = img
        } else {
            failed = true
        }
    }
}
