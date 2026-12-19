import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct Composer: View {
    @Environment(ChatStore.self) private var store
    let onModels: () -> Void
    @State private var text = ""
    @State private var images: [ImageAttachment] = []
    @State private var picks: [PhotosPickerItem] = []
    @State private var files: [FileAttachment] = []
    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var fileError: String?
    @FocusState private var focused: Bool

    private var canSend: Bool {
        (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty || !files.isEmpty) && !store.uploading
    }

    private var chipLabel: String {
        let name = store.selectedModel?.name ?? "Model"
        var extra: [String] = []
        if store.chatMode { extra.append("Chat") }
        if store.selectedModel?.hasEffort == true { extra.append(Effort.named(store.effort).name) }
        return extra.isEmpty ? name : name + " · " + extra.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let fileError {
                Text(fileError).font(.footnote).foregroundStyle(Theme.danger)
            }
            if store.uploading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Uploading files…").font(.footnote).foregroundStyle(Theme.weak)
                }
            }
            if !images.isEmpty || !files.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(files) { f in
                            HStack(spacing: 6) {
                                FileChip(name: f.name)
                                Button { files.removeAll { $0.id == f.id } } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.weak)
                                }
                                .accessibilityLabel("Remove \(f.name)")
                            }
                        }
                        ForEach(images) { img in
                            ZStack(alignment: .topTrailing) {
                                if let ui = UIImage(data: img.data) {
                                    Image(uiImage: ui)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 60, height: 60)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                Button { images.removeAll { $0.id == img.id } } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, .black.opacity(0.6))
                                }
                                .offset(x: 6, y: -6)
                                .accessibilityLabel("Remove photo")
                            }
                        }
                    }
                    .padding(.top, 6)
                    .padding(.horizontal, 2)
                }
            }

            TextField(store.chatMode ? "Message Local Chat" : "Message Local Code", text: $text, axis: .vertical)
                .lineLimit(1...8)
                .font(.body)
                .foregroundStyle(Theme.text)
                .focused($focused)
                .padding(.horizontal, 4)
                .padding(.top, 4)

            HStack(spacing: 8) {
                Menu {
                    Button { showsPhotos = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
                    Button { showsFiles = true } label: { Label("Files", systemImage: "folder") }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 34, height: 34)
                        .overlay(Circle().stroke(Theme.line, lineWidth: 1))
                }
                .accessibilityLabel("Add photos or files")

                Button(action: onModels) {
                    HStack(spacing: 4) {
                        Text(chipLabel).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                }
                .accessibilityLabel("Model: \(chipLabel)")

                Spacer(minLength: 0)

                if store.isBusy && !canSend {
                    Button { Task { await store.stopReply() } } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 34, height: 34)
                            .background(Theme.accent, in: Circle())
                    }
                    .accessibilityLabel("Stop")
                } else {
                    Button(action: send) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 34, height: 34)
                            .background(Theme.accent.opacity(canSend ? 1 : 0.3), in: Circle())
                    }
                    .disabled(!canSend)
                    .accessibilityLabel("Send")
                }
            }
        }
        .padding(12)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Theme.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.06), radius: 12, y: 2)
        .frame(maxWidth: 760)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
        .background(Theme.bg.opacity(0.001))
        .photosPicker(isPresented: $showsPhotos, selection: $picks, maxSelectionCount: 4, matching: .images)
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            fileError = nil
            switch result {
            case let .success(urls):
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    guard let data = try? Data(contentsOf: url) else { fileError = "Could not read \(url.lastPathComponent)"; continue }
                    guard data.count <= 25 * 1024 * 1024 else { fileError = "\(url.lastPathComponent) is larger than 25 MB"; continue }
                    files.append(FileAttachment(name: url.lastPathComponent, data: data))
                }
            case let .failure(err):
                fileError = err.localizedDescription
            }
        }
        .onChange(of: picks) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), let jpeg = Self.shrink(data) {
                        images.append(ImageAttachment(data: jpeg, mime: "image/jpeg"))
                    }
                }
                picks = []
            }
        }
    }

    private func send() {
        guard canSend else { return }
        let t = text
        let imgs = images
        let docs = files
        text = ""
        images = []
        files = []
        fileError = nil
        Task { await store.send(text: t, images: imgs, files: docs) }
    }

    /// Photos go out as JPEG at most 1600 px wide, which keeps the request small.
    static func shrink(_ data: Data) -> Data? {
        guard let img = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 1600
        let side = max(img.size.width, img.size.height)
        let scale = side > maxSide ? maxSide / side : 1
        let size = CGSize(width: (img.size.width * scale).rounded(), height: (img.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let out = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
        return out.jpegData(compressionQuality: 0.8)
    }
}
