import XCTest
@testable import YTMusicMac

/// Radios the user actually listened to, recorded locally because neither YT
/// nor the app's own `plays` table has any notion of a radio.
final class RadioPlayStoreTests: XCTestCase {
    private var store: PlayHistoryStore!
    private var path: String!

    override func setUpWithError() throws {
        path = FileManager.default.temporaryDirectory
            .appendingPathComponent("radioplays-\(UUID().uuidString).sqlite").path
        store = try PlayHistoryStore(path: path)
    }

    override func tearDown() {
        store = nil
        try? FileManager.default.removeItem(atPath: path)
    }

    private func station(_ listId: String, seed: String = "seed1", title: String = "Radio",
                         at: Date = Date()) -> RadioPlay {
        RadioPlay(listId: listId, seedVideoId: seed, title: title, subtitle: "Artist",
                  artworkURL: "https://img/\(listId)", lastAt: at, plays: 1, pinned: false)
    }

    // MARK: - Recording

    func testRecordsARadio() {
        store.recordRadio(station("RDAMVMabc"))
        XCTAssertEqual(store.recentRadios(limit: 10).map(\.listId), ["RDAMVMabc"])
    }

    /// One row per radio, not per play — a session log would grow without bound
    /// and the page only ever shows the latest anyway.
    func testPlayingTheSameRadioTwiceKeepsOneRow() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        store.recordRadio(station("RDAMVMabc", at: t0))
        store.recordRadio(station("RDAMVMabc", at: t0.addingTimeInterval(3600)))
        let rows = store.recentRadios(limit: 10)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.plays, 2)
    }

    func testReplayingAdvancesLastAtButNotFirstAt() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let t1 = t0.addingTimeInterval(86_400)
        store.recordRadio(station("RDAMVMabc", at: t0))
        store.recordRadio(station("RDAMVMabc", at: t1))
        XCTAssertEqual(store.recentRadios(limit: 10).first?.lastAt.timeIntervalSince1970,
                       t1.timeIntervalSince1970)
        XCTAssertEqual(store.radioFirstPlayed(listId: "RDAMVMabc")?.timeIntervalSince1970,
                       t0.timeIntervalSince1970)
    }

    /// YT's own mixes have no seed track of ours; replaying one means loading its
    /// playlist id, so the empty seed has to survive the round trip.
    func testRecordsAYouTubeMixWithNoSeed() {
        store.recordRadio(RadioPlay(listId: "RDCLAK5uy_xyz", seedVideoId: "", title: "Chill Mix",
                                    subtitle: "", artworkURL: nil, lastAt: Date(), plays: 1,
                                    pinned: false))
        let row = store.recentRadios(limit: 10).first
        XCTAssertEqual(row?.listId, "RDCLAK5uy_xyz")
        XCTAssertEqual(row?.seedVideoId, "")
    }

    func testARadioWithoutAListIdIsNotRecorded() {
        store.recordRadio(station(""))
        XCTAssertTrue(store.recentRadios(limit: 10).isEmpty, "a row that can't be replayed is worse than none")
    }

    /// A replay shouldn't blank fields when the newer record has less metadata
    /// than the first one did.
    func testReplayDoesNotLoseArtworkItAlreadyHad() {
        store.recordRadio(station("RDAMVMabc"))
        store.recordRadio(RadioPlay(listId: "RDAMVMabc", seedVideoId: "seed1", title: "Radio",
                                    subtitle: "Artist", artworkURL: nil, lastAt: Date(), plays: 1,
                                    pinned: false))
        XCTAssertNotNil(store.recentRadios(limit: 10).first?.artworkURL)
    }

    // MARK: - Ordering and limits

    func testRecentsAreOrderedByWhenTheyWereLastPlayed() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        store.recordRadio(station("old", at: t0))
        store.recordRadio(station("newest", at: t0.addingTimeInterval(200)))
        store.recordRadio(station("middle", at: t0.addingTimeInterval(100)))
        XCTAssertEqual(store.recentRadios(limit: 10).map(\.listId), ["newest", "middle", "old"])
    }

    /// Ordered by recency, not by how often — "take me back to what I just
    /// listened to" is the whole request.
    func testAFrequentlyPlayedRadioDoesNotOutrankARecentOne() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        for _ in 1...5 { store.recordRadio(station("frequent", at: t0)) }
        store.recordRadio(station("recent", at: t0.addingTimeInterval(60)))
        XCTAssertEqual(store.recentRadios(limit: 10).first?.listId, "recent")
    }

    func testRecentsRespectTheLimit() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        for i in 1...20 { store.recordRadio(station("r\(i)", at: t0.addingTimeInterval(Double(i)))) }
        XCTAssertEqual(store.recentRadios(limit: 5).count, 5)
    }

    // MARK: - Pinning

    func testPinsAndUnpinsARadio() {
        store.recordRadio(station("RDAMVMabc"))
        store.setRadioPinned(listId: "RDAMVMabc", pinned: true)
        XCTAssertEqual(store.pinnedRadios().map(\.listId), ["RDAMVMabc"])
        store.setRadioPinned(listId: "RDAMVMabc", pinned: false)
        XCTAssertTrue(store.pinnedRadios().isEmpty)
    }

    /// A radio in both rows at once reads as a duplicate, so recents exclude
    /// whatever is pinned.
    func testPinnedRadiosAreExcludedFromRecents() {
        store.recordRadio(station("pinned"))
        store.recordRadio(station("plain"))
        store.setRadioPinned(listId: "pinned", pinned: true)
        XCTAssertEqual(store.recentRadios(limit: 10).map(\.listId), ["plain"])
    }

    func testPinnedSurvivesAReplay() {
        store.recordRadio(station("RDAMVMabc"))
        store.setRadioPinned(listId: "RDAMVMabc", pinned: true)
        store.recordRadio(station("RDAMVMabc", at: Date().addingTimeInterval(60)))
        XCTAssertEqual(store.pinnedRadios().count, 1, "an upsert must not clear the pin")
    }

    func testPinnedAreOrderedByRecency() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        store.recordRadio(station("a", at: t0))
        store.recordRadio(station("b", at: t0.addingTimeInterval(100)))
        store.setRadioPinned(listId: "a", pinned: true)
        store.setRadioPinned(listId: "b", pinned: true)
        XCTAssertEqual(store.pinnedRadios().map(\.listId), ["b", "a"])
    }

    func testIsPinnedReportsTheFlag() {
        store.recordRadio(station("RDAMVMabc"))
        XCTAssertFalse(store.isRadioPinned(listId: "RDAMVMabc"))
        store.setRadioPinned(listId: "RDAMVMabc", pinned: true)
        XCTAssertTrue(store.isRadioPinned(listId: "RDAMVMabc"))
    }

    func testPinningAnUnknownRadioDoesNotCreateARow() {
        store.setRadioPinned(listId: "never-played", pinned: true)
        XCTAssertTrue(store.pinnedRadios().isEmpty)
    }

    // MARK: - Migration

    func testMigrationKeepsExistingPlaysAndTags() throws {
        store.record(PlayRecord(videoId: "v1", title: "Song", artist: "A", album: nil,
                                durationMs: 200_000, playedMs: 200_000, startedAt: Date(),
                                artworkURL: nil))
        store.saveTags(artist: "A", digest: TagTaxonomy.Digest(genres: ["Rock"], decades: []))
        store.waitForPendingWrites()
        store = nil

        let reopened = try PlayHistoryStore(path: path)
        XCTAssertEqual(reopened.topTracks(since: Date(timeIntervalSince1970: 0)).count, 1)
        XCTAssertEqual(reopened.tags(for: ["A"])["A"]?.genres, ["Rock"])
        reopened.recordRadio(station("RDAMVMabc"))
        XCTAssertEqual(reopened.recentRadios(limit: 5).count, 1)
        store = reopened
    }
}
