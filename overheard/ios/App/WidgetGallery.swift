#if DEBUG
import SwiftUI

/// Shows the widget layouts at their real sizes so the automated test can photograph them.
struct WidgetGallery: View {
    @State private var cover: Data?

    var body: some View {
        let now = Date.now
        let people = [
            person("Sam", "Paper Lanterns", "The Low Tides", live: true, ago: 3),
            person("Alex", "Corner Booth", "Mina Vale", live: false, ago: 25),
            person("Jo", "A Very Long Song Title That Keeps Going (Extended Mix)", "Harbour Club", live: false, ago: 130),
        ]
        ZStack {
            LinearGradient(colors: [.init(red: 0.14, green: 0.29, blue: 0.34), .init(red: 0.79, green: 0.53, blue: 0.38)],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 20) {
                HStack(spacing: 12) {
                    ForEach(people.prefix(2)) { LockWidgetView(person: $0, now: now).frame(width: 160, height: 72) }
                }
                .foregroundStyle(.white)
                SmallWidgetView(person: people[0], now: now).padding(16).frame(width: 158, height: 158)
                    .background(Color.paper, in: .rect(cornerRadius: 24))
                MediumWidgetView(people: people, now: now).padding(16).frame(width: 338, height: 158)
                    .background(Color.paper, in: .rect(cornerRadius: 24))
                LiveCardView(name: "Sam", song: state(now), stale: false, cover: cover)
                    .background(.black.opacity(0.85), in: .rect(cornerRadius: 26))
                LiveCardView(name: "Sam", song: state(now), stale: true, cover: cover)
                    .background(.black.opacity(0.85), in: .rect(cornerRadius: 26))
            }
            .padding(12)
        }
        .task {
            cover = await API.image(ProcessInfo.processInfo.environment["COVER"].flatMap(URL.init))
        }
    }

    private func song(_ title: String, _ artist: String, live: Bool, ago: Double) -> Song {
        Song(title: title, artist: artist, duration: 200_000, position: 80_000, live: live, heardAgo: ago * 60_000)
    }

    private func person(_ name: String, _ title: String, _ artist: String, live: Bool, ago: Double) -> WidgetPerson {
        WidgetPerson(Person(id: name, name: name, me: false, source: .spotify, paused: false,
                            song: song(title, artist, live: live, ago: ago)), receivedAt: .now, cover: cover)!
    }

    private func state(_ now: Date) -> ListeningAttributes.ContentState {
        .init(Reading(song: song("Paper Lanterns", "The Low Tides", live: true, ago: 0), receivedAt: now), service: .spotify, now: now)
    }
}
#endif
