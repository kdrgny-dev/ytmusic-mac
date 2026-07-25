import Foundation

/// YT's human-readable durations, "3:21" and "1:02:03".
///
/// One shared implementation: the playlist view had a private copy, and the
/// Spotify import's duration guard needs the same parsing to tell a song from
/// somebody's hour-long upload of it.
enum TrackDuration {

    static func milliseconds(from text: String?) -> Int64? {
        guard let text else { return nil }
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard parts.count == 2 || parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return nil }
        let numbers = parts.compactMap { Int64($0) }
        guard numbers.count == parts.count else { return nil }
        let seconds = numbers.count == 2
            ? numbers[0] * 60 + numbers[1]
            : numbers[0] * 3600 + numbers[1] * 60 + numbers[2]
        return seconds * 1000
    }

    /// The duration at the end of a bullet-joined subtitle
    /// ("Şarkı • Zakkum • Sen • 3:51"), or nil when that row carries none — an
    /// artist row ends in a listener count, a video row in a view count.
    static func trailingDuration(in subtitle: String) -> Int64? {
        guard let last = subtitle.split(separator: "•").last else { return nil }
        return milliseconds(from: String(last))
    }
}
