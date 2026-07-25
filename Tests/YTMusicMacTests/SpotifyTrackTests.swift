import XCTest
@testable import YTMusicMac

/// Turning an exported Spotify track into a query YT's search can match, and the
/// guard that stops a wildly wrong-length hit.
final class SpotifyTrackTests: XCTestCase {

    private func track(_ title: String, _ artist: String = "A") -> SpotifyTrack {
        SpotifyTrack(title: title, artist: artist, album: nil, durationMs: 0)
    }

    // MARK: - The search query

    /// "(feat. X)" in the title fights the search rather than helping it — the
    /// export gives us the artist separately.
    func testQueryDropsFeaturedCredits() {
        XCTAssertEqual(track("Song (feat. Someone)").searchQuery, "A Song")
        XCTAssertEqual(track("Song (Feat. Someone)").searchQuery, "A Song")
        XCTAssertEqual(track("Song [feat. X]").searchQuery, "A Song")
        XCTAssertEqual(track("Song - feat. X").searchQuery, "A Song")
        XCTAssertEqual(track("Song (ft. X)").searchQuery, "A Song")
    }

    /// A remix or a version is part of the identity — dropping it would match the
    /// wrong recording.
    func testQueryKeepsVersionInformation() {
        XCTAssertEqual(track("Song (Akustik Version)").searchQuery, "A Song (Akustik Version)")
        XCTAssertEqual(track("Song - Remix").searchQuery, "A Song - Remix")
    }

    func testQueryIsArtistThenTitle() {
        XCTAssertEqual(track("Ahtapotlar", "Zakkum").searchQuery, "Zakkum Ahtapotlar")
    }

    /// A title that is *only* a credit must not become an empty query.
    func testATitleThatIsAllCreditFallsBackToTheOriginal() {
        XCTAssertFalse(track("(feat. X)").searchQuery.trimmingCharacters(in: .whitespaces)
            .isEmpty)
    }

    // MARK: - Duration guard

    /// Stops a 3-minute song importing as somebody's 10-minute live upload.
    func testRejectsAMatchWhoseDurationIsFarOff() {
        XCTAssertFalse(SpotifyTrack.durationsAgree(spotifyMs: 180_000, ytMs: 600_000))
    }

    func testAcceptsASmallDifference() {
        XCTAssertTrue(SpotifyTrack.durationsAgree(spotifyMs: 180_000, ytMs: 183_000))
        XCTAssertTrue(SpotifyTrack.durationsAgree(spotifyMs: 180_000, ytMs: 177_000))
    }

    func testTheToleranceEdge() {
        XCTAssertTrue(SpotifyTrack.durationsAgree(spotifyMs: 180_000, ytMs: 195_000))
        XCTAssertFalse(SpotifyTrack.durationsAgree(spotifyMs: 180_000, ytMs: 195_001))
    }

    /// Export data carries no durations, so this is the normal case: the match
    /// stands, because refusing on absent data would reject every import.
    func testAMissingDurationDoesNotRejectTheMatch() {
        XCTAssertTrue(SpotifyTrack.durationsAgree(spotifyMs: 0, ytMs: 180_000))
        XCTAssertTrue(SpotifyTrack.durationsAgree(spotifyMs: 180_000, ytMs: nil))
        XCTAssertTrue(SpotifyTrack.durationsAgree(spotifyMs: 0, ytMs: nil))
    }
}
