import XCTest
@testable import YTMusicMac

/// The scrobble queue. A listen that happened is a fact, so the queue is the
/// source of truth and the network is a drain on it — losing a listen because
/// the app quit or the network blinked would defeat the feature.
final class ScrobbleQueueTests: XCTestCase {
    private var store: PlayHistoryStore!
    private var path: String!

    override func setUpWithError() throws {
        path = FileManager.default.temporaryDirectory
            .appendingPathComponent("scrobbles-\(UUID().uuidString).sqlite").path
        store = try PlayHistoryStore(path: path)
    }

    override func tearDown() {
        store = nil
        try? FileManager.default.removeItem(atPath: path)
    }

    private func pending(_ artist: String, _ track: String, at: Double = 1_700_000_000,
                         duration: Int64 = 180) -> PendingScrobble {
        PendingScrobble(id: 0, artist: artist, track: track, album: "Album",
                        durationSeconds: duration,
                        startedAt: Date(timeIntervalSince1970: at), attempts: 0)
    }

    // MARK: - Queueing

    func testQueuesAScrobble() {
        store.queueScrobble(pending("Zakkum", "Ahtapotlar"))
        XCTAssertEqual(store.pendingScrobbles().map(\.track), ["Ahtapotlar"])
    }

    func testCountsWhatIsWaiting() {
        store.queueScrobble(pending("A", "one"))
        store.queueScrobble(pending("A", "two", at: 1_700_000_100))
        XCTAssertEqual(store.pendingScrobbleCount(), 2)
    }

    /// Last.fm dedupes on artist+track+timestamp; enforcing the same key locally
    /// means a double-fire from the bridge can't queue one listen twice.
    func testTheSameListenCannotBeQueuedTwice() {
        store.queueScrobble(pending("Zakkum", "Ahtapotlar"))
        store.queueScrobble(pending("Zakkum", "Ahtapotlar"))
        XCTAssertEqual(store.pendingScrobbleCount(), 1)
    }

    /// The same song at a different time is a different listen and must both go.
    func testTheSameTrackAtADifferentTimeIsADifferentListen() {
        store.queueScrobble(pending("Zakkum", "Ahtapotlar", at: 1_700_000_000))
        store.queueScrobble(pending("Zakkum", "Ahtapotlar", at: 1_700_000_500))
        XCTAssertEqual(store.pendingScrobbleCount(), 2)
    }

    func testRefusesAScrobbleWithNoArtistOrTrack() {
        store.queueScrobble(pending("", "Ahtapotlar"))
        store.queueScrobble(pending("Zakkum", ""))
        XCTAssertEqual(store.pendingScrobbleCount(), 0, "Last.fm would reject these anyway")
    }

    // MARK: - Draining

    func testDrainsOldestFirst() {
        store.queueScrobble(pending("A", "new", at: 1_700_000_900))
        store.queueScrobble(pending("A", "old", at: 1_700_000_100))
        XCTAssertEqual(store.pendingScrobbles().map(\.track), ["old", "new"])
    }

    /// The API takes at most 50 per call.
    func testBatchesAreCapped() {
        for i in 0..<60 {
            store.queueScrobble(pending("A", "t\(i)", at: 1_700_000_000 + Double(i)))
        }
        XCTAssertEqual(store.pendingScrobbles(limit: 50).count, 50)
    }

    func testDeletingSentRowsLeavesTheRest() {
        for i in 0..<5 { store.queueScrobble(pending("A", "t\(i)", at: 1_700_000_000 + Double(i))) }
        let batch = store.pendingScrobbles()
        store.deleteScrobbles(ids: batch.prefix(3).map(\.id))
        XCTAssertEqual(store.pendingScrobbles().map(\.track), ["t3", "t4"])
    }

    func testDeletingNothingIsHarmless() {
        store.queueScrobble(pending("A", "one"))
        store.deleteScrobbles(ids: [])
        XCTAssertEqual(store.pendingScrobbleCount(), 1)
    }

    // MARK: - Retries

    func testAFailedBatchIncrementsAttemptsAndStaysQueued() {
        store.queueScrobble(pending("A", "one"))
        let ids = store.pendingScrobbles().map(\.id)
        store.recordScrobbleFailure(ids: ids)
        XCTAssertEqual(store.pendingScrobbleCount(), 1)
        XCTAssertEqual(store.pendingScrobbles().first?.attempts, 1)
    }

    /// A scrobble Last.fm keeps rejecting must not block the queue forever.
    func testARowIsDroppedAfterTooManyAttempts() {
        store.queueScrobble(pending("A", "cursed"))
        for _ in 0..<PlayHistoryStore.maxScrobbleAttempts {
            store.recordScrobbleFailure(ids: store.pendingScrobbles().map(\.id))
        }
        XCTAssertEqual(store.pendingScrobbleCount(), 0, "a permanently failing row must be given up on")
    }

    func testAFailureDoesNotAffectOtherRows() {
        store.queueScrobble(pending("A", "bad"))
        store.queueScrobble(pending("A", "good", at: 1_700_000_100))
        let bad = store.pendingScrobbles().first { $0.track == "bad" }!
        store.recordScrobbleFailure(ids: [bad.id])
        let good = store.pendingScrobbles().first { $0.track == "good" }!
        XCTAssertEqual(good.attempts, 0)
    }

    // MARK: - Round trip

    func testEveryFieldSurvivesTheRoundTrip() {
        let at = Date(timeIntervalSince1970: 1_700_000_042)
        store.queueScrobble(PendingScrobble(id: 0, artist: "Müslüm Gürses",
                                            track: "Böyle Kahpedir Dünya", album: "Bir Ömürlük",
                                            durationSeconds: 245, startedAt: at, attempts: 0))
        let row = store.pendingScrobbles().first
        XCTAssertEqual(row?.artist, "Müslüm Gürses")
        XCTAssertEqual(row?.track, "Böyle Kahpedir Dünya")
        XCTAssertEqual(row?.album, "Bir Ömürlük")
        XCTAssertEqual(row?.durationSeconds, 245)
        // Whole seconds: Last.fm's dedupe key is the timestamp, so it must not drift.
        XCTAssertEqual(row?.startedAt.timeIntervalSince1970, 1_700_000_042)
    }

    func testAMissingAlbumIsAllowed() {
        store.queueScrobble(PendingScrobble(id: 0, artist: "A", track: "t", album: nil,
                                            durationSeconds: 0,
                                            startedAt: Date(timeIntervalSince1970: 1), attempts: 0))
        XCTAssertNil(store.pendingScrobbles().first?.album)
    }

    func testQueueSurvivesReopeningTheDatabase() throws {
        store.queueScrobble(pending("A", "one"))
        store = nil
        let reopened = try PlayHistoryStore(path: path)
        XCTAssertEqual(reopened.pendingScrobbleCount(), 1)
        store = reopened
    }

    // MARK: - Migration

    func testMigrationKeepsEverythingElse() throws {
        store.record(PlayRecord(videoId: "v1", title: "Song", artist: "A", album: nil,
                                durationMs: 200_000, playedMs: 200_000, startedAt: Date(),
                                artworkURL: nil))
        store.saveTags(artist: "A", digest: TagTaxonomy.Digest(genres: ["Rock"], decades: []))
        store.recordRadio(RadioPlay(listId: "RDAMVMx", seedVideoId: "x", title: "R",
                                    subtitle: "A", artworkURL: nil, lastAt: Date(),
                                    plays: 1, pinned: false))
        store.waitForPendingWrites()
        store = nil

        let reopened = try PlayHistoryStore(path: path)
        XCTAssertEqual(reopened.topTracks(since: Date(timeIntervalSince1970: 0)).count, 1)
        XCTAssertEqual(reopened.tags(for: ["A"])["A"]?.genres, ["Rock"])
        XCTAssertEqual(reopened.recentRadios(limit: 5).count, 1)
        reopened.queueScrobble(pending("A", "one"))
        XCTAssertEqual(reopened.pendingScrobbleCount(), 1)
        store = reopened
    }
}
