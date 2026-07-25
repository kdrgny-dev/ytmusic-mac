import Foundation

/// One track out of a Spotify data export, reduced to what a YT search needs.
struct SpotifyTrack: Equatable {
    let title: String
    let artist: String
    let album: String?
    /// The export carries no durations, so this is 0 in practice. Kept because
    /// the match guard is written against it, and 0 is what makes that guard
    /// stand aside rather than reject everything.
    let durationMs: Int64

    /// What we hand to YT's song search.
    ///
    /// Featured credits are dropped: "Song (feat. X)" fights the search rather
    /// than helping it, and the export already gives us the artist separately.
    /// Version information ("Akustik Version", "Remix") is kept — that is part of
    /// which recording this is, and dropping it matches the wrong one.
    var searchQuery: String {
        let cleaned = Self.featureCredit
            .stringByReplacingMatches(in: title, range: NSRange(title.startIndex..., in: title),
                                      withTemplate: "")
            .trimmingCharacters(in: .whitespaces)
        return "\(artist) \(cleaned.isEmpty ? title : cleaned)"
    }

    /// "(feat. X)", "[feat. X]", "- feat. X", also "ft." and "featuring".
    private static let featureCredit = try! NSRegularExpression(
        pattern: #"\s*(\(|\[|-\s*)(feat|ft|featuring)\.?\s[^)\]]*(\)|\])?\s*$"#,
        options: [.caseInsensitive])

    /// Whether a YT hit is plausibly the same recording.
    ///
    /// Either side missing a duration means the match stands. That is the normal
    /// case for export data, which carries none — so today this only ever guards
    /// against a YT row whose length is absurd for a track we do know the length
    /// of, and refusing on absent data would reject an entire import.
    static func durationsAgree(spotifyMs: Int64, ytMs: Int64?) -> Bool {
        guard let ytMs, ytMs > 0, spotifyMs > 0 else { return true }
        return abs(spotifyMs - ytMs) <= 15_000
    }
}
