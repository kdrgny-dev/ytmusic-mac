import XCTest
@testable import YTMusicMac

/// Reading Spotify's own data export.
///
/// This route exists because the Web API refuses playlists the user didn't
/// create — in Development Mode, which is the only mode a personal app can get.
/// The export has no such limit: Spotify documents it as covering playlists
/// "created or saved", contents included.
///
/// The exact field names are NOT documented anywhere authoritative, so the
/// parser accepts the shapes seen in the wild and, when it recognises nothing,
/// says what it saw instead of returning an empty import.
final class SpotifyExportParserTests: XCTestCase {

    private func data(_ s: String) -> Data { Data(s.utf8) }

    // MARK: - The shape the export is expected to use

    func testParsesPlaylistsWithTracks() throws {
        let result = SpotifyExportParser.parse(data: data("""
        { "playlists": [
            { "name": "Türkçe Rock",
              "lastModifiedDate": "2026-01-02",
              "items": [
                { "track": { "trackName": "Ahtapotlar", "artistName": "Zakkum",
                             "albumName": "Sen", "trackUri": "spotify:track:abc" },
                  "episode": null, "localTrack": null, "addedDate": "2025-01-01" },
                { "track": { "trackName": "Hercai", "artistName": "Çelik",
                             "albumName": "Ateş", "trackUri": "spotify:track:def" } }
              ] }
          ] }
        """))
        XCTAssertEqual(result.playlists.count, 1)
        XCTAssertEqual(result.playlists.first?.name, "Türkçe Rock")
        XCTAssertEqual(result.playlists.first?.tracks.map(\.title), ["Ahtapotlar", "Hercai"])
        XCTAssertEqual(result.playlists.first?.tracks.first?.artist, "Zakkum")
        XCTAssertEqual(result.playlists.first?.tracks.first?.album, "Sen")
        XCTAssertNil(result.unrecognised)
    }

    /// A podcast row has no track; importing it as a blank would corrupt the
    /// playlist's order.
    func testSkipsEpisodesAndLocalFiles() throws {
        let result = SpotifyExportParser.parse(data: data("""
        { "playlists": [
            { "name": "Karışık", "items": [
                { "track": null, "episode": { "episodeName": "Bölüm 3" } },
                { "track": null, "localTrack": { "trackName": "Ripped" } },
                { "track": { "trackName": "Real", "artistName": "A" } }
              ] }
          ] }
        """))
        XCTAssertEqual(result.playlists.first?.tracks.map(\.title), ["Real"])
    }

    /// The export carries no durations, so the duration guard has nothing to
    /// check — and must not therefore reject everything.
    func testATrackWithoutADurationIsStillImported() throws {
        let result = SpotifyExportParser.parse(data: data("""
        { "playlists": [ { "name": "P", "items": [
            { "track": { "trackName": "T", "artistName": "A" } } ] } ] }
        """))
        XCTAssertEqual(result.playlists.first?.tracks.first?.durationMs, 0)
        XCTAssertTrue(SpotifyTrack.durationsAgree(spotifyMs: 0, ytMs: 200_000))
    }

    func testSkipsARowMissingATitleOrArtist() throws {
        let result = SpotifyExportParser.parse(data: data("""
        { "playlists": [ { "name": "P", "items": [
            { "track": { "trackName": "", "artistName": "A" } },
            { "track": { "trackName": "No artist" } },
            { "track": { "trackName": "Real", "artistName": "A" } } ] } ] }
        """))
        XCTAssertEqual(result.playlists.first?.tracks.map(\.title), ["Real"])
    }

    func testAnEmptyPlaylistIsDropped() throws {
        let result = SpotifyExportParser.parse(data: data("""
        { "playlists": [ { "name": "Boş", "items": [] },
                         { "name": "Dolu", "items": [
                            { "track": { "trackName": "T", "artistName": "A" } } ] } ] }
        """))
        XCTAssertEqual(result.playlists.map(\.name), ["Dolu"])
    }

    func testAPlaylistWithoutANameGetsAFallback() throws {
        let result = SpotifyExportParser.parse(data: data("""
        { "playlists": [ { "items": [ { "track": { "trackName": "T", "artistName": "A" } } ] } ] }
        """))
        XCTAssertFalse(result.playlists.first?.name.isEmpty ?? true)
    }

    // MARK: - Shape variants

    /// Field names aren't documented anywhere authoritative, so the plainer
    /// spellings are accepted too rather than betting on one.
    func testAcceptsPlainerFieldNames() throws {
        let result = SpotifyExportParser.parse(data: data("""
        { "playlists": [
            { "name": "P", "items": [
                { "track": { "name": "T1", "artist": "A1", "album": "Al1" } } ] } ] }
        """))
        XCTAssertEqual(result.playlists.first?.tracks.first?.title, "T1")
        XCTAssertEqual(result.playlists.first?.tracks.first?.artist, "A1")
        XCTAssertEqual(result.playlists.first?.tracks.first?.album, "Al1")
    }

    /// Some exports nest the track under `item` (matching the Web API's 2026
    /// rename) rather than `track`.
    func testAcceptsItemInsteadOfTrack() throws {
        let result = SpotifyExportParser.parse(data: data("""
        { "playlists": [ { "name": "P", "items": [
            { "item": { "trackName": "T", "artistName": "A" } } ] } ] }
        """))
        XCTAssertEqual(result.playlists.first?.tracks.map(\.title), ["T"])
    }

    /// YourLibrary.json holds saved tracks — the export's version of Liked Songs.
    func testParsesTheSavedTracksLibrary() throws {
        let result = SpotifyExportParser.parse(data: data("""
        { "tracks": [ { "artist": "Zakkum", "album": "Sen", "track": "Ahtapotlar",
                        "uri": "spotify:track:abc" },
                      { "artist": "Çelik", "album": "Ateş", "track": "Hercai" } ] }
        """))
        XCTAssertEqual(result.playlists.count, 1)
        XCTAssertEqual(result.playlists.first?.tracks.map(\.title), ["Ahtapotlar", "Hercai"])
        XCTAssertEqual(result.playlists.first?.tracks.first?.artist, "Zakkum")
    }

    // MARK: - When we don't recognise it

    /// The lesson of this whole feature: a silent empty import is the worst
    /// outcome, because nobody can tell it from "you had nothing".
    func testAnUnrecognisedFileReportsWhatItSaw() throws {
        let result = SpotifyExportParser.parse(data: data("""
        { "something": { "totally": "different" }, "other": 1 }
        """))
        XCTAssertTrue(result.playlists.isEmpty)
        let seen = try XCTUnwrap(result.unrecognised)
        XCTAssertTrue(seen.contains("something"), "should name the keys it found: \(seen)")
        XCTAssertTrue(seen.contains("other"))
    }

    func testInvalidJsonIsReportedNotIgnored() throws {
        let result = SpotifyExportParser.parse(data: data("not json at all"))
        XCTAssertTrue(result.playlists.isEmpty)
        XCTAssertNotNil(result.unrecognised)
    }

    /// A recognised file that happens to be empty is not an unrecognised file —
    /// those need different messages.
    func testAnEmptyButRecognisedFileIsNotReportedAsUnknown() throws {
        let result = SpotifyExportParser.parse(data: data("""
        { "playlists": [] }
        """))
        XCTAssertTrue(result.playlists.isEmpty)
        XCTAssertNil(result.unrecognised)
    }
}
