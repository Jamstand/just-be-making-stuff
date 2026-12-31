import ActivityKit
import Foundation

struct ListeningAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var artist: String
        var service: String
        var artwork: URL?
        var playing: Bool
        var startedAt: Date
        var endsAt: Date?
        var heardAt: Date

        init(_ reading: Reading, service: Service?, now: Date) {
            title = reading.song.title
            artist = reading.song.artist
            self.service = service?.name ?? ""
            artwork = reading.song.artwork
            playing = reading.isLive(at: now)
            // Whole seconds, so tiny timing differences don't count as a change.
            startedAt = Self.rounded(reading.startedAt)
            endsAt = reading.endsAt.map(Self.rounded)
            heardAt = reading.heardAt
        }

        private static func rounded(_ date: Date) -> Date {
            Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded())
        }

        /// Whether the card needs redrawing. Spotify's position wobbles by a second or so.
        func looksDifferent(from old: Self) -> Bool {
            title != old.title || artist != old.artist || playing != old.playing
                || (playing && abs(startedAt.timeIntervalSince(old.startedAt)) > 3)
        }
    }

    var personID: String
    var name: String
}
