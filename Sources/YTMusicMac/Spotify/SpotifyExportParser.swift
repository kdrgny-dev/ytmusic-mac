import Foundation

/// One playlist out of a Spotify data export.
struct SpotifyExportPlaylist: Identifiable, Equatable {
    let name: String
    let tracks: [SpotifyTrack]
    var id: String { name }
}

/// Reads the JSON files from Spotify's "Download your data" package.
///
/// Why this route exists at all: the Web API refuses to hand over playlists the
/// user didn't create, and the only quota mode a personal app can reach is
/// Development Mode, where that restriction applies. Extended quota needs a
/// registered business with 250k monthly users. The export has no such limit —
/// Spotify documents it as covering playlists "created or saved", contents
/// included — and it's Spotify handing over the data themselves, so there's
/// nothing to work around.
///
/// The field names are not documented anywhere authoritative. So this accepts the
/// spellings seen in the wild, and when it recognises nothing it reports the keys
/// it *did* see. That matters more than it sounds: twice in this feature a wrong
/// assumption produced an empty result that looked exactly like "you had nothing".
enum SpotifyExportParser {

    struct Result {
        var playlists: [SpotifyExportPlaylist] = []
        /// Set only when the file's shape meant nothing to us — carries the
        /// top-level keys so the next fix doesn't need another guess.
        var unrecognised: String?
    }

    static func parse(data: Data) -> Result {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return Result(unrecognised: "unreadable JSON")
        }

        // Playlist1.json
        if let raw = json["playlists"] as? [[String: Any]] {
            return Result(playlists: raw.compactMap(playlist(from:)))
        }
        // YourLibrary.json — saved tracks, the export's Liked Songs.
        if let raw = json["tracks"] as? [[String: Any]] {
            let tracks = raw.compactMap(savedTrack(from:))
            guard !tracks.isEmpty else { return Result() }
            return Result(playlists: [SpotifyExportPlaylist(name: L10n.t("spotify.likedSongs"),
                                                            tracks: tracks)])
        }
        return Result(unrecognised: json.keys.sorted().joined(separator: ", "))
    }

    // MARK: - Rows

    private static func playlist(from dict: [String: Any]) -> SpotifyExportPlaylist? {
        let items = (dict["items"] as? [[String: Any]]) ?? []
        let tracks = items.compactMap(track(from:))
        // An empty playlist on this side helps nobody, and the export contains
        // plenty of them.
        guard !tracks.isEmpty else { return nil }
        let name = (dict["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? L10n.t("spotify.untitledPlaylist")
        return SpotifyExportPlaylist(name: name, tracks: tracks)
    }

    private static func track(from row: [String: Any]) -> SpotifyTrack? {
        // A podcast row carries `episode` and a null track; a local file carries
        // `localTrack`. Neither can be looked up on YT Music.
        guard let payload = (row["track"] ?? row["item"]) as? [String: Any] else { return nil }
        return makeTrack(title: string(payload, "trackName", "name", "track"),
                         artist: string(payload, "artistName", "artist"),
                         album: string(payload, "albumName", "album"))
    }

    private static func savedTrack(from row: [String: Any]) -> SpotifyTrack? {
        makeTrack(title: string(row, "track", "trackName", "name"),
                  artist: string(row, "artist", "artistName"),
                  album: string(row, "album", "albumName"))
    }

    private static func makeTrack(title: String?, artist: String?, album: String?) -> SpotifyTrack? {
        guard let title, !title.isEmpty, let artist, !artist.isEmpty else { return nil }
        // The export carries no duration, so the duration guard sees 0 and stands
        // aside rather than rejecting the whole import.
        return SpotifyTrack(title: title, artist: artist, album: album, durationMs: 0)
    }

    /// First of the candidate keys that holds a non-empty string.
    private static func string(_ dict: [String: Any], _ keys: String...) -> String? {
        for key in keys {
            if let value = dict[key] as? String, !value.isEmpty { return value }
        }
        return nil
    }
}
