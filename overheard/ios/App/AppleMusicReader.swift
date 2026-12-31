import Foundation
import MediaPlayer

/// Reads what the Apple Music app is playing. iOS only allows this while Overheard is open.
@MainActor
final class AppleMusicReader {
    private struct Lookup: Decodable {
        struct Item: Decodable { var artworkUrl100: String?; var trackViewUrl: URL? }
        var results: [Item]
    }
    private var links: [String: (artwork: URL?, url: URL?)] = [:]

    static func requestAccess() async -> Bool {
        await withCheckedContinuation { done in
            MPMediaLibrary.requestAuthorization { done.resume(returning: $0 == .authorized) }
        }
    }

    func current() async -> API.AppleSong {
        guard MPMediaLibrary.authorizationStatus() == .authorized else { return .init() }
        let player = MPMusicPlayerController.systemMusicPlayer
        guard let item = player.nowPlayingItem, let title = item.title else { return .init() }
        let position = player.currentPlaybackTime
        let playing = player.playbackState == .playing
        let link = await links(for: item.playbackStoreID)
        return .init(title: title, artist: item.artist ?? "", artwork: link.artwork, url: link.url,
                     duration: item.playbackDuration * 1000,
                     position: position.isFinite ? max(position, 0) * 1000 : 0,
                     playing: playing)
    }

    /// Finds a shareable cover and link for songs from the Apple Music catalog.
    private func links(for id: String) async -> (artwork: URL?, url: URL?) {
        if let known = links[id] { return known }
        guard !id.isEmpty, id != "0", id.allSatisfy(\.isNumber),
              let url = URL(string: "https://itunes.apple.com/lookup?id=\(id)&country=\(Locale.current.region?.identifier ?? "US")"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let lookup = try? JSONDecoder().decode(Lookup.self, from: data)
        else { return (nil, nil) }
        let item = lookup.results.first
        let artwork = item?.artworkUrl100.flatMap { URL(string: $0.replacingOccurrences(of: "100x100", with: "300x300")) }
        links[id] = (artwork, item?.trackViewUrl)
        return (artwork, item?.trackViewUrl)
    }
}
