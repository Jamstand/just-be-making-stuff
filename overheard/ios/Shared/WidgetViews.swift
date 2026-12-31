import SwiftUI
import WidgetKit

/// One person as a widget shows them. Widgets refresh when iOS allows, so they
/// always give a time and never claim "now".
struct WidgetPerson: Identifiable, Hashable {
    var id: String
    var name: String
    var service: String
    var title: String
    var artist: String
    var url: URL?
    var heardAt: Date
    var wasLive: Bool
    var cover: Data?

    init?(_ person: Person, receivedAt: Date, cover: Data?) {
        guard let song = person.song else { return nil }
        let reading = Reading(song: song, receivedAt: receivedAt)
        id = person.id
        name = person.name
        service = person.source?.name ?? ""
        title = song.title
        artist = song.artist
        url = song.url
        heardAt = reading.heardAt
        wasLive = song.live
        self.cover = cover
    }

    func when(_ now: Date) -> String { HeardText.at(heardAt, now: now) }
}

struct SmallWidgetView: View {
    var person: WidgetPerson
    var now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Cover(data: person.cover, size: 62)
            Spacer(minLength: 4)
            Text(person.title).font(.subheadline.weight(.semibold))
            Text(person.artist).font(.caption).foregroundStyle(.secondary)
            Text("\(Text(person.name).bold()) \(person.when(now))")
                .font(.caption2).foregroundStyle(person.wasLive ? Color.live : .secondary).padding(.top, 2)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(Color.ink)
    }
}

struct MediumWidgetView: View {
    var people: [WidgetPerson]
    var now: Date

    var body: some View {
        VStack(spacing: 6) {
            ForEach(people.prefix(3)) { person in
                HStack(spacing: 10) {
                    Cover(data: person.cover, size: 38)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(person.title).font(.subheadline.weight(.semibold))
                        Text(person.artist).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(person.name).font(.caption.weight(.semibold))
                        Text(person.when(now)).font(.caption2)
                            .foregroundStyle(person.wasLive ? Color.live : .secondary)
                    }
                    .layoutPriority(1)
                }
                .lineLimit(1)
            }
        }
        .frame(maxHeight: .infinity, alignment: people.count >= 3 ? .center : .top)
        .foregroundStyle(Color.ink)
    }
}

struct LockWidgetView: View {
    var person: WidgetPerson
    var now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(Text(person.name).bold()) \(person.when(now))").widgetAccentable()
            Text(person.title)
            Text(person.artist).foregroundStyle(.secondary)
        }
        .font(.caption)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LiveCardView: View {
    var name: String
    var song: ListeningAttributes.ContentState
    var stale: Bool
    var cover: Data?

    private var playing: Bool { song.playing && !stale }

    var body: some View {
        HStack(spacing: 14) {
            Cover(data: cover, size: 88)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(name).fontWeight(.semibold)
                    Spacer()
                    Text(playing ? "● Now" : HeardText.at(song.heardAt))
                        .foregroundStyle(playing ? Color(red: 0.56, green: 0.89, blue: 0.65) : .white.opacity(0.7))
                }
                .font(.footnote)
                Text(song.title).font(.headline).padding(.top, 4)
                Text("\(song.artist) · \(song.service)").font(.subheadline).foregroundStyle(.white.opacity(0.75))
                if playing, let endsAt = song.endsAt, endsAt > song.startedAt {
                    ProgressView(timerInterval: song.startedAt...endsAt, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                        .tint(.white).padding(.top, 6)
                }
            }
            .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(16)
    }
}
