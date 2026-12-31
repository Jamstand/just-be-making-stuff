import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct OverheardWidgets: WidgetBundle {
    var body: some Widget {
        PersonWidget()
        GroupWidget()
        ListeningLiveActivity()
    }
}

// MARK: Data

struct ListeningEntry: TimelineEntry {
    enum State {
        case people([WidgetPerson])
        case message(String)
    }
    var date: Date
    var state: State

    static let sample: ListeningEntry = {
        let song = Song(title: "Paper Lanterns", artist: "The Low Tides", duration: 200_000, position: 60_000, live: true, heardAgo: 0)
        let person = Person(id: "sample", name: "Sam", me: false, source: .spotify, paused: false, song: song)
        return ListeningEntry(date: .now, state: .people([WidgetPerson(person, receivedAt: .now, cover: nil)!]))
    }()

    static func load(personID: String?, limit: Int, covers: Bool) async -> ListeningEntry {
        guard let session = SharedStore.load() else {
            return ListeningEntry(date: .now, state: .message(
                SharedStore.widgetsCanRead ? "Open Overheard to get started." : "Widgets don't work with the way this app was installed."))
        }
        do {
            let feed = try await API(session).feed(watching: false)
            let now = Date.now
            var people = feed.people.filter { $0.song != nil && (personID == nil ? !$0.me : $0.id == personID) }
            people.sort { $0.song!.heardAgo < $1.song!.heardAgo }
            var shown: [WidgetPerson] = []
            for person in people.prefix(limit) {
                let cover = covers ? await API.image(person.song?.artwork) : nil
                if let item = WidgetPerson(person, receivedAt: now, cover: cover) { shown.append(item) }
            }
            return ListeningEntry(date: now, state: shown.isEmpty ? .message("Nothing played today.") : .people(shown))
        } catch let error as APIError {
            return ListeningEntry(date: .now, state: .message(error.message))
        } catch {
            return ListeningEntry(date: .now, state: .message(APIError.offline.message))
        }
    }

    var timeline: Timeline<ListeningEntry> {
        // Asks for 15 minutes; iOS decides the real timing.
        Timeline(entries: [self], policy: .after(date.addingTimeInterval(15 * 60)))
    }
}

struct MessageView: View {
    var text: String
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: One person (small, and under the Lock Screen clock)

struct PersonEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Person"
    static let defaultQuery = PersonQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct PersonQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [PersonEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [PersonEntity] {
        guard let session = SharedStore.load() else { return [] }
        return try await API(session).feed(watching: false).people.map { PersonEntity(id: $0.id, name: $0.name) }
    }
}

struct ChoosePerson: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a person"
    static let description = IntentDescription("Pick whose music to show, or leave it empty for whoever played something last.")
    @Parameter(title: "Person") var person: PersonEntity?
}

struct PersonProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ListeningEntry { .sample }

    func snapshot(for intent: ChoosePerson, in context: Context) async -> ListeningEntry {
        context.isPreview ? .sample : await load(intent, context)
    }

    func timeline(for intent: ChoosePerson, in context: Context) async -> Timeline<ListeningEntry> {
        await load(intent, context).timeline
    }

    private func load(_ intent: ChoosePerson, _ context: Context) async -> ListeningEntry {
        await .load(personID: intent.person?.id, limit: 1, covers: context.family == .systemSmall)
    }
}

struct PersonWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "person", intent: ChoosePerson.self, provider: PersonProvider()) { entry in
            PersonWidgetView(entry: entry).containerBackground(Color.paper, for: .widget)
        }
        .configurationDisplayName("One person")
        .description("The last song someone in your group played.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

struct PersonWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: ListeningEntry

    var body: some View {
        switch entry.state {
        case .message(let text): MessageView(text: text)
        case .people(let people):
            let person = people[0]
            switch family {
            case .accessoryInline: Text("\(person.name): \(person.title)")
            case .accessoryRectangular: LockWidgetView(person: person, now: entry.date)
            default: SmallWidgetView(person: person, now: entry.date)
            }
        }
    }
}

// MARK: The group

struct GroupProvider: TimelineProvider {
    func placeholder(in context: Context) -> ListeningEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (ListeningEntry) -> Void) {
        if context.isPreview { return completion(.sample) }
        Task { completion(await .load(personID: nil, limit: 3, covers: true)) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ListeningEntry>) -> Void) {
        Task { completion(await ListeningEntry.load(personID: nil, limit: 3, covers: true).timeline) }
    }
}

struct GroupWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "group", provider: GroupProvider()) { entry in
            Group {
                switch entry.state {
                case .message(let text): MessageView(text: text)
                case .people(let people): MediumWidgetView(people: people, now: entry.date)
                }
            }
            .containerBackground(Color.paper, for: .widget)
        }
        .configurationDisplayName("Your group")
        .description("The latest songs from up to three people.")
        .supportedFamilies([.systemMedium])
    }
}

// MARK: Live card

struct ListeningLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ListeningAttributes.self) { context in
            LiveCardView(name: context.attributes.name, song: context.state, stale: context.isStale,
                         cover: SharedStore.cover(for: context.state.artwork))
                .activityBackgroundTint(Color(red: 0.08, green: 0.1, blue: 0.09).opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    LiveCardView(name: context.attributes.name, song: context.state, stale: context.isStale,
                                 cover: SharedStore.cover(for: context.state.artwork))
                }
            } compactLeading: {
                Image(systemName: "music.note")
            } compactTrailing: {
                Text(context.attributes.name).lineLimit(1).frame(maxWidth: 64)
            } minimal: {
                Image(systemName: "music.note")
            }
        }
    }
}
