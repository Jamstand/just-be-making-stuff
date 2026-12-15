import SwiftUI
import AVKit

struct DetailView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let item: Item
    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var shareURL: URL?
    @State private var loadError: String?
    @State private var confirmDelete = false
    @State private var scale: CGFloat = 1

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .scaleEffect(scale)
                    .gesture(MagnificationGesture().onChanged { scale = max(1, $0) }.onEnded { _ in withAnimation { scale = 1 } })
            } else if let player {
                VideoPlayer(player: player).onAppear { player.play() }
            } else if let loadError {
                Text(loadError).foregroundStyle(.white).padding()
            } else {
                VStack { ProgressView().tint(.white); Text("Decrypting…").foregroundStyle(.white).font(.footnote) }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(item.created.formatted(date: .abbreviated, time: .shortened))
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if let shareURL {
                    ShareLink(item: shareURL) { Image(systemName: "square.and.arrow.up") }
                }
                Menu {
                    if store.visibleAlbums.isEmpty {
                        Text("Create an album first")
                    }
                    ForEach(store.visibleAlbums) { album in
                        let current = store.index.items.first { $0.id == item.id }
                        Button {
                            Task { await store.toggle(item, in: album) }
                        } label: {
                            if current?.albums.contains(album.id) == true {
                                Label(album.name, systemImage: "checkmark")
                            } else {
                                Text(album.name)
                            }
                        }
                    }
                } label: { Image(systemName: "rectangle.stack.badge.plus") }
                Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
            }
        }
        .confirmationDialog("Delete from Keepsake and your cloud? This can't be undone.", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await store.delete(item); dismiss() } }
        }
        .task { await load() }
        .onDisappear {
            player?.pause()
            if let shareURL { try? FileManager.default.removeItem(at: shareURL) }
        }
    }

    private func load() async {
        do {
            let url = try await store.tempFile(for: item)
            shareURL = url
            if item.kind == .video {
                player = AVPlayer(url: url)
            } else {
                image = UIImage(contentsOfFile: url.path)
                if image == nil { loadError = "Can't display this image" }
            }
        } catch {
            loadError = error.localizedDescription
        }
    }
}
