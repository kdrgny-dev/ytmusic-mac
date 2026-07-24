import XCTest
@testable import YTMusicMac

/// When a listen counts as a scrobble.
///
/// The app's own `PlayTracker` uses 30s-or-half-the-track for local history.
/// Last.fm's rule is different in two ways that matter, and this is where the
/// difference lives rather than being approximated.
final class ScrobbleRulesTests: XCTestCase {

    // MARK: - The minimum track length

    /// Last.fm refuses tracks under 30 seconds outright, however much of one
    /// played. The local history happily records them.
    func testATrackShorterThanThirtySecondsNeverScrobbles() {
        XCTAssertFalse(ScrobbleRules.qualifies(durationMs: 20_000, playedMs: 20_000))
        XCTAssertFalse(ScrobbleRules.qualifies(durationMs: 29_999, playedMs: 29_999))
    }

    func testExactlyThirtySecondsIsLongEnoughToBeEligible() {
        XCTAssertTrue(ScrobbleRules.qualifies(durationMs: 30_000, playedMs: 30_000))
    }

    // MARK: - Half the track

    func testHalfOfAnOrdinaryTrackQualifies() {
        // 3 minutes: half is 90s.
        XCTAssertTrue(ScrobbleRules.qualifies(durationMs: 180_000, playedMs: 90_000))
        XCTAssertFalse(ScrobbleRules.qualifies(durationMs: 180_000, playedMs: 89_999))
    }

    // MARK: - The four-minute cap

    /// The case where Last.fm and PlayTracker disagree: for anything over eight
    /// minutes, four minutes is less than half, so a long track scrobbles well
    /// before its midpoint.
    func testFourMinutesIsEnoughForALongTrack() {
        // 10 minutes: half would be 300s, but 240s is the real threshold.
        XCTAssertTrue(ScrobbleRules.qualifies(durationMs: 600_000, playedMs: 240_000))
        XCTAssertFalse(ScrobbleRules.qualifies(durationMs: 600_000, playedMs: 239_000))
    }

    func testAtEightMinutesBothRulesAgree() {
        // Exactly the crossover: half == 240s.
        XCTAssertTrue(ScrobbleRules.qualifies(durationMs: 480_000, playedMs: 240_000))
        XCTAssertFalse(ScrobbleRules.qualifies(durationMs: 480_000, playedMs: 239_000))
    }

    func testAVeryLongTrackStillOnlyNeedsFourMinutes() {
        // An hour-long DJ set.
        XCTAssertTrue(ScrobbleRules.qualifies(durationMs: 3_600_000, playedMs: 240_000))
    }

    // MARK: - Unknown duration

    /// YT doesn't always report a duration. Half of nothing is nothing, so fall
    /// back to the four-minute rule rather than scrobbling instantly.
    func testUnknownDurationFallsBackToFourMinutes() {
        XCTAssertTrue(ScrobbleRules.qualifies(durationMs: 0, playedMs: 240_000))
        XCTAssertFalse(ScrobbleRules.qualifies(durationMs: 0, playedMs: 60_000))
    }

    func testUnknownDurationIsNotRejectedAsTooShort() {
        // The under-30s rule is about the *track*, and we don't know it here.
        XCTAssertTrue(ScrobbleRules.qualifies(durationMs: 0, playedMs: 300_000))
    }

    // MARK: - Nothing played

    func testSkippingImmediatelyDoesNotScrobble() {
        XCTAssertFalse(ScrobbleRules.qualifies(durationMs: 180_000, playedMs: 0))
        XCTAssertFalse(ScrobbleRules.qualifies(durationMs: 180_000, playedMs: 5_000))
    }

    // MARK: - Divergence from the local rule

    /// Documents the gap deliberately: the local history records this listen and
    /// Last.fm would not, and vice versa. If someone later "simplifies" the
    /// scrobbler to reuse PlayTracker's threshold, this fails.
    func testDiffersFromTheLocalHistoryThresholdWhereItShould() {
        // A 20-minute track at 40s: PlayTracker counts it (30s reached),
        // Last.fm does not (needs 240s).
        XCTAssertFalse(ScrobbleRules.qualifies(durationMs: 1_200_000, playedMs: 40_000))

        // A 20-minute track at 250s: Last.fm counts it, half-the-track wouldn't.
        XCTAssertTrue(ScrobbleRules.qualifies(durationMs: 1_200_000, playedMs: 250_000))
    }
}
