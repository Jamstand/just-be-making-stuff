import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var updater: Updater
    @State private var showSettings = false
    @State private var newAlbumName = ""
    @State private var showNewAlbum = false
    @State private var showReveal = false
    @State private var pin = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    albumsRow
                    Text("All").font(.title3.bold()).padding(.horizontal)
                    if store.visibleItems.isEmpty {
                        ContentUnavailable(text: "No photos yet. Tap + to add from your library or camera.")
                    } else {
                        MediaGrid(items: store.visibleItems)
                    }
                }
                .padding(.vertical)
            }
            .refreshable { await store.refresh() }
            .navigationTitle("Keepsake")
            .navigationDestination(for: Album.self) { AlbumView(albumID: $0.id) }
            .navigationDestination(for: Item.self) { DetailView(item: $0) }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
                ToolbarItem(placement: .navigationBarTrailing) { AddMenu(albumID: nil) }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .alert("New album", isPresented: $showNewAlbum) {
                TextField("Name", text: $newAlbumName)
                Button("Create") { let n = newAlbumName; newAlbumName = ""; Task { await store.createAlbum(n) } }
                Button("Cancel", role: .cancel) { newAlbumName = "" }
            }
            .alert("Enter PIN", isPresented: $showReveal) {
                SecureField("PIN", text: $pin).keyboardType(.numberPad)
                Button("OK") { _ = store.revealHidden(pin: pin); pin = "" }
                Button("Cancel", role: .cancel) { pin = "" }
            }
            .safeAreaInset(edge: .bottom) { StatusBanner() }
            .safeAreaInset(edge: .top) { UpdateBanner() }
            .task { await updater.check(server: store.savedServer) }
        }
    }

    private var albumsRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Albums").font(.title3.bold())
                    // Secret gesture: long-press to reveal hidden albums.
                    .onLongPressGesture(minimumDuration: 1) {
                        if store.showHidden { store.showHidden = false } else { showReveal = true }
                    }
                if store.showHidden {
                    Image(systemName: "eye").foregroundStyle(.secondary).font(.footnote)
                }
                Spacer()
                Button { showNewAlbum = true } label: { Label("New", systemImage: "plus") }
            }
            .padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    if store.visibleAlbums.isEmpty {
                        Text("No albums yet").foregroundStyle(.secondary).padding(.vertical, 30)
                    }
                    ForEach(store.visibleAlbums) { album in
                        NavigationLink(value: album) { AlbumCard(album: album) }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }
}

struct AlbumCard: View {
    @EnvironmentObject var store: Store
    let album: Album

    var body: some View {
        let items = store.index.items.filter { $0.albums.contains(album.id) }
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if let first = items.first {
                    Thumb(item: first)
                } else {
                    Rectangle().fill(Color(.secondarySystemBackground))
                        .overlay(Image(systemName: "rectangle.stack").foregroundStyle(.secondary))
                }
            }
            .frame(width: 120, height: 120).clipShape(RoundedRectangle(cornerRadius: 12))
            Text(album.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text("\(items.count)").font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: 120)
    }
}

struct AlbumView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let albumID: String
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false

    var body: some View {
        let album = store.index.albums.first { $0.id == albumID }
        let items = store.index.items.filter { $0.albums.contains(albumID) }
        ScrollView {
            if items.isEmpty {
                ContentUnavailable(text: "This album is empty. Tap + to add, or open a photo and use the album menu.")
            } else {
                MediaGrid(items: items).padding(.vertical)
            }
        }
        .navigationTitle(album?.name ?? "Album")
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Menu {
                    Button("Rename") { newName = album?.name ?? ""; renaming = true }
                    if store.mode == .real, store.hasHiddenPin, let album {
                        Button(album.isHidden ? "Unhide album" : "Hide album") {
                            Task { await store.setHidden(album, !album.isHidden) }
                        }
                    }
                    Button("Delete album", role: .destructive) { confirmDelete = true }
                } label: { Image(systemName: "ellipsis.circle") }
                AddMenu(albumID: albumID)
            }
        }
        .alert("Rename album", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { if let album { Task { await store.renameAlbum(album, to: newName) } } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this album? Its photos stay in All.", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete album", role: .destructive) {
                if let album { Task { await store.deleteAlbum(album); dismiss() } }
            }
        }
        .safeAreaInset(edge: .bottom) { StatusBanner() }
    }
}

struct MediaGrid: View {
    let items: [Item]
    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 2)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 2) {
            ForEach(items) { item in
                NavigationLink(value: item) {
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                        .overlay(Thumb(item: item))
                        .clipped()
                        .overlay(alignment: .bottomTrailing) {
                            if item.kind == .video {
                                Image(systemName: "video.fill").font(.caption).foregroundStyle(.white)
                                    .padding(4).shadow(radius: 2)
                            }
                        }
                }
            }
        }
    }
}

struct Thumb: View {
    @EnvironmentObject var store: Store
    let item: Item
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(.secondarySystemBackground)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ProgressView()
            }
        }
        .task(id: item.id) { image = await store.thumbnail(for: item) }
    }
}

struct ContentUnavailable: View {
    let text: String
    var body: some View {
        Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding(40)
    }
}

struct StatusBanner: View {
    @EnvironmentObject var store: Store
    var body: some View {
        VStack(spacing: 6) {
            if let n = store.notice, store.status == nil {
                Text(n).font(.footnote).padding(10).background(.thinMaterial, in: Capsule())
                    .onTapGesture { store.notice = nil }
            }
            if let s = store.status {
                HStack { ProgressView(); Text(s).font(.footnote) }
                    .padding(10).background(.thinMaterial, in: Capsule())
            }
            if let e = store.errorMessage {
                HStack {
                    Text(e).font(.footnote)
                    Button { store.errorMessage = nil } label: { Image(systemName: "xmark.circle.fill") }
                }
                .foregroundStyle(.red).padding(10).background(.thinMaterial, in: Capsule())
            }
        }
        .padding(.bottom, 4)
    }
}

// MARK: - Adding

struct AddMenu: View {
    @EnvironmentObject var store: Store
    let albumID: String?
    @State private var showPicker = false
    @State private var showCamera = false
    @State private var picks: [PhotosPickerItem] = []

    var body: some View {
        Menu {
            Button { showPicker = true } label: { Label("Photo Library", systemImage: "photo.on.rectangle") }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }
            }
        } label: { Image(systemName: "plus") }
        .photosPicker(isPresented: $showPicker, selection: $picks, maxSelectionCount: 50,
                      matching: .any(of: [.images, .videos]))
        .onChange(of: picks) { newPicks in
            guard !newPicks.isEmpty else { return }
            picks = []
            Task { await importPicks(newPicks) }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraView { result in
                showCamera = false
                Task {
                    switch result {
                    case .photo(let data):
                        if await store.addPhoto(data, ext: "jpg", album: albumID) == .duplicate { store.showNotice("Already in your vault") }
                    case .video(let url):
                        if await store.addVideo(at: url, album: albumID) == .duplicate { store.showNotice("Already in your vault") }
                    case .cancelled: break
                    }
                }
            }
            .ignoresSafeArea()
        }
    }

    private func importPicks(_ items: [PhotosPickerItem]) async {
        var added = 0, skipped = 0, toAlbum = 0, failed = 0
        for (n, pick) in items.enumerated() {
            store.status = "Importing \(n + 1) of \(items.count)…"
            var outcome = AddOutcome.failed
            do {
                if pick.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                    if let movie = try await pick.loadTransferable(type: Movie.self) {
                        outcome = await store.addVideo(at: movie.url, album: albumID)
                    }
                } else if let data = try await pick.loadTransferable(type: Data.self) {
                    let ext = pick.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                    outcome = await store.addPhoto(data, ext: ext, album: albumID)
                }
            } catch {
                store.errorMessage = error.localizedDescription
            }
            switch outcome {
            case .added: added += 1
            case .duplicate: skipped += 1
            case .addedToAlbum: toAlbum += 1
            case .failed: failed += 1
            }
        }
        store.status = nil
        var parts = ["Added \(added)"]
        if skipped > 0 { parts.append("skipped \(skipped) duplicate\(skipped == 1 ? "" : "s")") }
        if toAlbum > 0 { parts.append("\(toAlbum) already saved, added to this album") }
        if failed > 0 { parts.append("\(failed) failed") }
        store.showNotice(parts.joined(separator: " · "))
    }
}

struct Movie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dst = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
            try FileManager.default.copyItem(at: received.file, to: dst)
            return Movie(url: dst)
        }
    }
}
