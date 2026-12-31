import ActivityKit
import Foundation
import Observation
import WidgetKit

@MainActor @Observable
final class AppModel {
    private(set) var session: Session?
    private(set) var feed: Feed?
    private(set) var receivedAt = Date.distantPast
    /// Shown while the last refresh failed; the old songs stay visible with their times.
    private(set) var connectionProblem: String?
    var alert: String?
    private(set) var pinnedID: String?

    private let apple = AppleMusicReader()
    private var refreshing = false

    var me: Person? { feed?.people.first { $0.me } }
    var others: [Person] { feed?.people.filter { !$0.me } ?? [] }
    var api: API? { session.map(API.init) }

    init() {
        session = SharedStore.load()
        pinnedID = Self.activity?.attributes.personID
    }

    func reading(_ person: Person) -> Reading? {
        person.song.map { Reading(song: $0, receivedAt: receivedAt) }
    }

    // MARK: Refreshing

    /// Runs while the app is on screen.
    func watch() async {
        while !Task.isCancelled {
            await reportAppleMusic()
            await refresh()
            try? await Task.sleep(for: .seconds(8))
        }
    }

    func refresh() async {
        guard let api, let token = session?.token, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            let new = try await api.feed(watching: true)
            guard session?.token == token else { return } // left the group meanwhile
            let songsChanged = Self.songs(new) != feed.map(Self.songs)
            feed = new
            receivedAt = .now
            connectionProblem = nil
            await updateLiveCard()
            if songsChanged { WidgetCenter.shared.reloadAllTimelines() }
        } catch is CancellationError {
        } catch let error as APIError where error.error == "signed_out" {
            guard session?.token == token else { return }
            await signOut()
            alert = error.message
        } catch {
            connectionProblem = error.localizedDescription
        }
    }

    private static func songs(_ feed: Feed) -> [String?] {
        feed.people.map { "\($0.id) \($0.song?.title ?? "") \($0.song?.artist ?? "")" }
    }

    // MARK: Group

    func join(name: String, code: String?) async {
        await attempt {
            let server = API.defaultServer
            let joined = try await API(server: server).join(name: name, code: code)
            let session = Session(server: server, token: joined.token)
            try SharedStore.save(session)
            self.session = session
        }
    }

    func leave() async {
        await attempt {
            try await self.api?.leave()
            await self.signOut()
        }
    }

    private func signOut() async {
        await unpin()
        SharedStore.clear()
        session = nil
        feed = nil
        connectionProblem = nil
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Music service

    func connectSpotify(authenticate: (URL) async throws -> URL) async {
        await attempt {
            guard let api = self.api else { return }
            let callback = try await authenticate(try await api.startSpotify())
            let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let value = { (name: String) in items.first { $0.name == name }?.value }
            if value("error") != nil { return } // they tapped Cancel on Spotify's page
            guard let code = value("code"), let state = value("state") else {
                throw APIError(error: "login", message: "Spotify didn't finish the sign-in. Try again.")
            }
            try await api.finishSpotify(code: code, state: state)
        }
    }

    func connectApple() async {
        guard await AppleMusicReader.requestAccess() else {
            alert = "Overheard needs access to Apple Music. Turn it on in Settings → Apps → Overheard."
            return
        }
        await attempt { try await self.api?.useApple() }
        await reportAppleMusic()
        await refresh()
    }

    func disconnect() async { await attempt { try await self.api?.disconnect() } }
    func setPaused(_ paused: Bool) async { await attempt { try await self.api?.pause(paused) } }

    private func reportAppleMusic() async {
        guard me?.source == .apple, me?.paused == false, let api else { return }
        try? await api.report(await apple.current())
    }

    private func attempt(_ work: () async throws -> Void) async {
        do {
            try await work()
            await refresh()
        } catch is CancellationError {
        } catch {
            alert = error.localizedDescription
        }
    }

    // MARK: Live card on the Lock Screen

    private static var activity: Activity<ListeningAttributes>? {
        Activity<ListeningAttributes>.activities.first { $0.activityState == .active || $0.activityState == .stale }
    }

    func pin(_ person: Person) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            alert = "Turn on Live Activities for Overheard in the Settings app first."
            return
        }
        guard let reading = reading(person) else { return }
        await unpin()
        await saveCover(reading.song.artwork)
        do {
            _ = try Activity.request(
                attributes: ListeningAttributes(personID: person.id, name: person.name),
                content: content(person, reading))
            pinnedID = person.id
        } catch {
            alert = "iOS couldn't start the Lock Screen card. Try again."
        }
    }

    func unpin() async {
        for activity in Activity<ListeningAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        pinnedID = nil
    }

    private func updateLiveCard() async {
        guard let activity = Self.activity else { pinnedID = nil; return }
        pinnedID = activity.attributes.personID
        guard let person = others.first(where: { $0.id == pinnedID }), let reading = reading(person) else {
            return await unpin() // they left, paused sharing, or have nothing to show
        }
        let new = content(person, reading)
        let old = activity.content.state
        guard new.state.looksDifferent(from: old) || activity.activityState == .stale else { return }
        if new.state.artwork != old.artwork { await saveCover(new.state.artwork) }
        await activity.update(new)
    }

    private func content(_ person: Person, _ reading: Reading) -> ActivityContent<ListeningAttributes.ContentState> {
        let state = ListeningAttributes.ContentState(reading, service: person.source, now: .now)
        // Once the song should be over, iOS marks the card stale and it stops saying "Now".
        return ActivityContent(state: state, staleDate: state.playing ? state.endsAt ?? .now.addingTimeInterval(600) : nil)
    }

    private func saveCover(_ url: URL?) async {
        if let url, SharedStore.cover(for: url) == nil, let data = await API.image(url) {
            SharedStore.saveCover(data, for: url)
        }
    }
}
