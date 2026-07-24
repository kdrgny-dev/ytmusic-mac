import Foundation

/// Whether a listen counts as a scrobble.
///
/// Deliberately separate from `PlayTracker`, which decides what goes into the
/// local history using 30s-or-half-the-track. Last.fm's rule differs in two ways
/// that matter: it caps the requirement at four minutes, so a long track
/// scrobbles well before its midpoint, and it refuses tracks under 30 seconds
/// outright however much of one played.
///
/// Reusing PlayTracker's threshold would be nearly right, which for anything
/// over eight minutes means wrong in both directions.
enum ScrobbleRules {

    /// Last.fm ignores anything shorter than this.
    static let minimumTrackMs: Int64 = 30_000
    /// Four minutes is enough regardless of length.
    static let sufficientPlayedMs: Int64 = 240_000

    static func qualifies(durationMs: Int64, playedMs: Int64) -> Bool {
        // Duration 0 means YT didn't report one. Half of nothing is nothing, so
        // fall back to the four-minute rule rather than scrobbling instantly —
        // and don't reject it as "too short", since we don't know that it is.
        guard durationMs > 0 else { return playedMs >= sufficientPlayedMs }
        guard durationMs >= minimumTrackMs else { return false }
        return playedMs >= min(durationMs / 2, sufficientPlayedMs)
    }
}
