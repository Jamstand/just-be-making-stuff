import Foundation

enum Service: String, Codable {
    case spotify, apple

    var name: String {
        switch self {
        case .spotify: "Spotify"
        case .apple: "Apple Music"
        }
    }
}

struct Song: Codable, Hashable {
    var title: String
    var artist: String
    var artwork: URL?
    var url: URL?
    /// Milliseconds, as the server sends them.
    var duration: Double
    var position: Double
    var live: Bool
    var heardAgo: Double
}

struct Person: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var me: Bool
    var source: Service?
    var paused: Bool
    var problem: String?
    var song: Song?
}

struct Feed: Codable, Hashable {
    var code: String
    var people: [Person]
}

/// A song plus the moment this phone learned about it. Every "is it playing now?"
/// decision goes through here, so an old answer can never be shown as current.
struct Reading: Hashable {
    static let maxAge: TimeInterval = 60
    var song: Song
    var receivedAt: Date

    var startedAt: Date { receivedAt.addingTimeInterval(-song.position / 1000) }
    var endsAt: Date? { song.duration > 0 ? startedAt.addingTimeInterval(song.duration / 1000) : nil }
    var heardAt: Date { receivedAt.addingTimeInterval(-song.heardAgo / 1000) }

    func isLive(at now: Date) -> Bool {
        guard song.live, now.timeIntervalSince(receivedAt) < Self.maxAge else { return false }
        guard let endsAt else { return true }
        return now < endsAt.addingTimeInterval(15)
    }

    func progress(at now: Date) -> Double? {
        guard song.duration > 0 else { return nil }
        return min(max(now.timeIntervalSince(startedAt) * 1000 / song.duration, 0), 1)
    }
}

enum HeardText {
    /// "at 9:38 PM", or "yesterday at 9:38 PM".
    static func at(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return calendar.isDate(date, inSameDayAs: now) ? "at \(time)" : "yesterday at \(time)"
    }

    /// "just now", "12 min ago", "3 hr ago".
    static func ago(_ date: Date, now: Date = .now) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "just now" }
        return minutes < 60 ? "\(minutes) min ago" : "\(minutes / 60) hr ago"
    }
}
