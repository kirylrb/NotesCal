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
                // Like Notes: up to the note's width (never upscaled), rounded
                // corners and a hairline translucent border that works on light
                // and dark images alike.
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: min(image.size.width, 560), maxHeight: 420, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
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

// MARK: - Checklist circle

/// Round checkbox in the style of Notes' checklists: a thin translucent ring
/// when open; filled with the color and a white checkmark when done.
struct ChecklistCircle: View {
    let isOn: Bool
    let color: Color
    var size: CGFloat = 17

    var body: some View {
        ZStack {
            if isOn {
                Circle().fill(color)
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(.white)
            } else {
                Circle().fill(color.opacity(0.08))
            }
            Circle().strokeBorder(isOn ? Color.primary.opacity(0.12) : color.opacity(0.55), lineWidth: isOn ? 0.5 : 1.25)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
    }
}
