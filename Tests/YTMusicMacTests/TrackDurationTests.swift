import XCTest
@testable import YTMusicMac

/// Parsing YT's "m:ss" / "h:mm:ss" durations.
///
/// Needed by the Spotify import's duration guard, which is what stops a
/// 3-minute song importing as somebody's 10-minute live upload. The view had a
/// private copy of this; there is now one shared implementation with tests.
final class TrackDurationTests: XCTestCase {

    func testParsesMinutesAndSeconds() {
        XCTAssertEqual(TrackDuration.milliseconds(from: "3:21"), 201_000)
        XCTAssertEqual(TrackDuration.milliseconds(from: "0:45"), 45_000)
        XCTAssertEqual(TrackDuration.milliseconds(from: "12:05"), 725_000)
    }

    func testParsesHours() {
        XCTAssertEqual(TrackDuration.milliseconds(from: "1:02:03"), 3_723_000)
    }

    func testTrimsSurroundingSpace() {
        XCTAssertEqual(TrackDuration.milliseconds(from: " 3:21 "), 201_000)
    }

    func testRejectsAnythingThatIsNotADuration() {
        XCTAssertNil(TrackDuration.milliseconds(from: nil))
        XCTAssertNil(TrackDuration.milliseconds(from: ""))
        XCTAssertNil(TrackDuration.milliseconds(from: "Zakkum"))
        XCTAssertNil(TrackDuration.milliseconds(from: "3"))
        XCTAssertNil(TrackDuration.milliseconds(from: "3:"))
        XCTAssertNil(TrackDuration.milliseconds(from: "a:bb"))
        XCTAssertNil(TrackDuration.milliseconds(from: "1:2:3:4"))
    }

    /// A song row's subtitle is "Şarkı • Artist • Album • 3:21" — the duration is
    /// the last segment, and only sometimes present.
    func testFindsTheDurationAtTheEndOfASubtitle() {
        XCTAssertEqual(TrackDuration.trailingDuration(in: "Şarkı • Zakkum • Sen • 3:51"), 231_000)
        XCTAssertEqual(TrackDuration.trailingDuration(in: "Song • Çelik • Ateş • 4:14"), 254_000)
    }

    func testASubtitleWithNoDurationGivesNil() {
        XCTAssertNil(TrackDuration.trailingDuration(in: "Sanatçı • 4,2 M dinleyici"))
        XCTAssertNil(TrackDuration.trailingDuration(in: "Albüm • Zakkum"))
        XCTAssertNil(TrackDuration.trailingDuration(in: ""))
    }

    /// A view count can look numeric; it must not be mistaken for a duration.
    func testDoesNotReadAViewCountAsADuration() {
        XCTAssertNil(TrackDuration.trailingDuration(in: "Video • Artist • 168 B görüntüleme"))
    }
}
