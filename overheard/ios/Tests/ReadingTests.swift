import XCTest
@testable import Overheard

final class ReadingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func reading(live: Bool = true, duration: Double = 200_000, position: Double = 60_000, heardAgo: Double = 0) -> Reading {
        Reading(song: Song(title: "T", artist: "A", duration: duration, position: position, live: live, heardAgo: heardAgo), receivedAt: now)
    }

    func testLiveSongIsLiveWhileTheAnswerIsFresh() {
        XCTAssertTrue(reading().isLive(at: now.addingTimeInterval(30)))
    }

    func testOldAnswerIsNeverLive() {
        XCTAssertFalse(reading().isLive(at: now.addingTimeInterval(61)))
    }

    func testSongIsNotLiveAfterItEnds() {
        XCTAssertFalse(reading(position: 190_000).isLive(at: now.addingTimeInterval(26)))
    }

    func testStoppedSongIsNotLive() {
        XCTAssertFalse(reading(live: false).isLive(at: now))
    }

    func testUnknownLengthHasNoProgress() {
        XCTAssertTrue(reading(duration: 0).isLive(at: now))
        XCTAssertNil(reading(duration: 0).progress(at: now))
    }

    func testProgressMovesAndStopsAtTheEnd() {
        XCTAssertEqual(reading().progress(at: now.addingTimeInterval(40))!, 0.5, accuracy: 0.001)
        XCTAssertEqual(reading().progress(at: now.addingTimeInterval(999)), 1)
    }

    func testHeardAtUsesTheServersAge() {
        XCTAssertEqual(reading(heardAgo: 120_000).heardAt, now.addingTimeInterval(-120))
    }

    func testAgoText() {
        XCTAssertEqual(HeardText.ago(now, now: now.addingTimeInterval(20)), "just now")
        XCTAssertEqual(HeardText.ago(now, now: now.addingTimeInterval(12 * 60)), "12 min ago")
        XCTAssertEqual(HeardText.ago(now, now: now.addingTimeInterval(3 * 3600)), "3 hr ago")
    }

    func testLiveCardIgnoresTinyTimingChanges() {
        let first = ListeningAttributes.ContentState(reading(), service: .spotify, now: now)
        let wobble = ListeningAttributes.ContentState(reading(position: 61_500), service: .spotify, now: now)
        let skipped = ListeningAttributes.ContentState(reading(position: 90_000), service: .spotify, now: now)
        XCTAssertFalse(wobble.looksDifferent(from: first))
        XCTAssertTrue(skipped.looksDifferent(from: first))
    }

    func testDecodesTheServersFeed() throws {
        let json = #"{"code":"ABCD2345","people":[{"id":"1","name":"Sam","me":true,"source":"apple","paused":false,"problem":null,"song":{"title":"T","artist":"A","artwork":null,"url":null,"duration":1,"position":2,"live":true,"heardAgo":3}},{"id":"2","name":"Jo","me":false,"source":null,"paused":true,"problem":null,"song":null}]}"#
        let feed = try JSONDecoder().decode(Feed.self, from: Data(json.utf8))
        XCTAssertEqual(feed.people[0].source, .apple)
        XCTAssertNil(feed.people[1].song)
    }
}
