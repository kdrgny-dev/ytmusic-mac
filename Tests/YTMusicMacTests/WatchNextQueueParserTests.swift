import XCTest
@testable import YTMusicMac

/// The queue parser, and specifically the counterpart problem.
///
/// Signed in, YT ships a track's video version alongside the song version:
/// the row arrives as `playlistPanelVideoWrapperRenderer` holding a
/// `primaryRenderer` plus a `counterpart`. Both halves are a full
/// `playlistPanelVideoRenderer` with *different* videoIds, so a walker that
/// recurses the whole tree emits two rows for one track — which is what showed
/// every song twice in the queue panel. Captured from a real response:
///
///   counterpartIds = ["rD6CxKapVWw", "RkYr-VvUFvU"]
///   dupe "Mavi"    -> ["LCBnl2suevc@19", "rD6CxKapVWw@20"]
final class WatchNextQueueParserTests: XCTestCase {

    private func row(_ videoId: String, _ title: String, _ artist: String = "Gripin") -> String {
        """
        { "playlistPanelVideoRenderer": {
            "videoId": "\(videoId)",
            "title": { "runs": [{ "text": "\(title)" }] },
            "longBylineText": { "runs": [{ "text": "\(artist)" }, { "text": " • Album" }] },
            "thumbnail": { "thumbnails": [{ "url": "https://img/\(videoId)" }] }
        }}
        """
    }

    /// A wrapper as YT actually ships it: the song version as primary, the music
    /// video as counterpart.
    private func wrapped(primary: String, counterpart: String, title: String) -> String {
        """
        { "playlistPanelVideoWrapperRenderer": {
            "primaryRenderer": \(row(primary, title)),
            "counterpart": [
              { "counterpartRenderer": \(row(counterpart, title)),
                "counterpartVideoStartTimeMilliseconds": 0 }
            ]
        }}
        """
    }

    private func queue(_ items: String) throws -> [NativeShellViewModel.QueueItem] {
        let json = """
        { "contents": { "singleColumnMusicWatchNextResultsRenderer": {
            "playlist": { "playlistPanelRenderer": { "contents": [\(items)] } }
        }}}
        """
        return WatchNextParser.queue(data: Data(json.utf8))
    }

    // MARK: - The bug

    func testACounterpartDoesNotBecomeItsOwnRow() throws {
        let items = try queue([row("aaa", "Fomalhaut"),
                              wrapped(primary: "LCBnl2suevc", counterpart: "rD6CxKapVWw", title: "Mavi"),
                              row("bbb", "Cemalım")].joined(separator: ","))
        XCTAssertEqual(items.map(\.title), ["Fomalhaut", "Mavi", "Cemalım"])
    }

    /// The song version is what the queue should play, not the video.
    func testKeepsThePrimaryVideoIdNotTheCounterparts() throws {
        let items = try queue(wrapped(primary: "LCBnl2suevc", counterpart: "rD6CxKapVWw", title: "Mavi"))
        XCTAssertEqual(items.map(\.videoId), ["LCBnl2suevc"])
    }

    /// The real response carried two wrappers among 52 rows — the duplicates
    /// aren't adjacent to each other in any useful way, so a consecutive-id
    /// check can never catch them.
    func testHandlesSeveralWrappersScatteredThroughTheQueue() throws {
        var rows = [row("v0", "Track 0")]
        rows.append(wrapped(primary: "LCBnl2suevc", counterpart: "rD6CxKapVWw", title: "Mavi"))
        for i in 1...5 { rows.append(row("v\(i)", "Track \(i)")) }
        rows.append(wrapped(primary: "J-3a3DD9FXw", counterpart: "RkYr-VvUFvU", title: "Cemalım"))
        let items = try queue(rows.joined(separator: ","))
        XCTAssertEqual(items.count, 8)
        XCTAssertFalse(items.contains { $0.videoId == "rD6CxKapVWw" })
        XCTAssertFalse(items.contains { $0.videoId == "RkYr-VvUFvU" })
    }

    /// A counterpart's videoId must be dropped because of *where it sits*, not
    /// because we recognised the id: the same track can legitimately be its own
    /// row elsewhere in the queue.
    func testATrackThatIsAlsoSomeonesCounterpartStillGetsItsOwnRow() throws {
        let items = try queue([wrapped(primary: "LCBnl2suevc", counterpart: "rD6CxKapVWw", title: "Mavi"),
                               row("rD6CxKapVWw", "Mavi (video)")].joined(separator: ","))
        XCTAssertEqual(items.map(\.title), ["Mavi", "Mavi (video)"])
    }

    // MARK: - Existing behaviour must survive

    func testPlainRowsAreUnaffected() throws {
        let items = try queue([row("a", "One"), row("b", "Two"), row("c", "Three")].joined(separator: ","))
        XCTAssertEqual(items.map(\.title), ["One", "Two", "Three"])
        XCTAssertEqual(items.map(\.id), [0, 1, 2])
    }

    func testStillDropsAConsecutiveRepeatOfTheSameVideoId() throws {
        let items = try queue([row("a", "One"), row("a", "One"), row("b", "Two")].joined(separator: ","))
        XCTAssertEqual(items.map(\.title), ["One", "Two"])
    }

    func testTakesOnlyTheFirstBylineRun() throws {
        let items = try queue(row("a", "One", "Gripin"))
        XCTAssertEqual(items.first?.artist, "Gripin")
    }

    func testRowsWithoutATitleAreDropped() throws {
        let json = """
        { "contents": [{ "playlistPanelVideoRenderer": { "videoId": "x" } }, \(row("a", "Real"))] }
        """
        XCTAssertEqual(WatchNextParser.queue(data: Data(json.utf8)).map(\.title), ["Real"])
    }

    func testIndicesStayContiguousAfterDroppingCounterparts() throws {
        let items = try queue([row("v0", "A"),
                               wrapped(primary: "p", counterpart: "c", title: "B"),
                               row("v1", "C")].joined(separator: ","))
        XCTAssertEqual(items.map(\.id), [0, 1, 2], "the view keys rows by id; gaps break the jump target")
    }
}
