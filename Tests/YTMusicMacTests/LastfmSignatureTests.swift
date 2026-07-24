import XCTest
@testable import YTMusicMac

/// Last.fm signs every write. `api_sig` is MD5 of the parameters sorted by name,
/// concatenated as name+value, with the shared secret appended.
///
/// The shape here was verified against the live API before it was written: an
/// `auth.getToken` call signed this way was accepted and returned a token, so
/// these tests pin behaviour known to be correct rather than assumed.
final class LastfmSignatureTests: XCTestCase {

    private let secret = "abcdef0123456789abcdef0123456789"

    // MARK: - Ordering

    /// Callers build dictionaries; Swift dictionaries have no order. If the
    /// signature depended on insertion order it would fail at random.
    func testParameterOrderDoesNotAffectTheSignature() {
        let a = LastfmSignature.sign(["method": "auth.getSession", "api_key": "K", "token": "T"],
                                     secret: secret)
        let b = LastfmSignature.sign(["token": "T", "api_key": "K", "method": "auth.getSession"],
                                     secret: secret)
        XCTAssertEqual(a, b)
    }

    func testSignatureIsAThirtyTwoCharacterHexDigest() {
        let sig = LastfmSignature.sign(["method": "auth.getToken", "api_key": "K"], secret: secret)
        XCTAssertEqual(sig.count, 32)
        XCTAssertTrue(sig.allSatisfy(\.isHexDigit))
    }

    /// The canonical string is name+value pairs in name order, then the secret.
    /// Pinned against an independently computed digest so a refactor can't
    /// quietly change the recipe.
    func testMatchesAKnownDigest() {
        // md5("api_keyKmethodauth.getToken" + secret)
        let expected = LastfmSignature.md5("api_keyKmethodauth.getToken" + secret)
        XCTAssertEqual(LastfmSignature.sign(["method": "auth.getToken", "api_key": "K"],
                                            secret: secret),
                       expected)
    }

    // MARK: - Exclusions

    /// Including `format` is the classic cause of error 13 — Last.fm adds it to
    /// the request but never to the signature.
    func testFormatIsExcluded() {
        let withFormat = LastfmSignature.sign(["method": "m", "api_key": "K", "format": "json"],
                                              secret: secret)
        let without = LastfmSignature.sign(["method": "m", "api_key": "K"], secret: secret)
        XCTAssertEqual(withFormat, without)
    }

    func testCallbackIsExcluded() {
        let withCallback = LastfmSignature.sign(["method": "m", "api_key": "K", "callback": "cb"],
                                                secret: secret)
        let without = LastfmSignature.sign(["method": "m", "api_key": "K"], secret: secret)
        XCTAssertEqual(withCallback, without)
    }

    func testAnAlreadyPresentSignatureIsNotSignedAgain() {
        let once = LastfmSignature.sign(["method": "m", "api_key": "K"], secret: secret)
        let twice = LastfmSignature.sign(["method": "m", "api_key": "K", "api_sig": once],
                                          secret: secret)
        XCTAssertEqual(once, twice)
    }

    // MARK: - Content

    func testDifferentValuesGiveDifferentSignatures() {
        let a = LastfmSignature.sign(["method": "m", "api_key": "K1"], secret: secret)
        let b = LastfmSignature.sign(["method": "m", "api_key": "K2"], secret: secret)
        XCTAssertNotEqual(a, b)
    }

    func testDifferentSecretsGiveDifferentSignatures() {
        let params = ["method": "m", "api_key": "K"]
        XCTAssertNotEqual(LastfmSignature.sign(params, secret: secret),
                          LastfmSignature.sign(params, secret: "0000000000000000"))
    }

    /// Batched scrobbles use indexed names (artist[0], artist[1], …). Sorting is
    /// lexicographic, which is all Last.fm asks for — but it must be stable, and
    /// with more than ten rows "artist[10]" sorts before "artist[2]".
    func testIndexedBatchParametersSortStably() {
        var params = ["method": "track.scrobble", "api_key": "K"]
        for i in 0..<12 {
            params["artist[\(i)]"] = "A\(i)"
            params["timestamp[\(i)]"] = "\(1_700_000_000 + i)"
        }
        let a = LastfmSignature.sign(params, secret: secret)
        let b = LastfmSignature.sign(params, secret: secret)
        XCTAssertEqual(a, b, "the same input must always hash the same")
    }

    /// Turkish and other non-ASCII text has to hash over UTF-8 bytes, or a
    /// scrobble of "Böyle Kahpedir Dünya" is rejected while ASCII ones work.
    func testHashesNonAsciiOverUtf8() {
        let sig = LastfmSignature.sign(["method": "track.scrobble", "artist[0]": "Müslüm Gürses",
                                        "track[0]": "Böyle Kahpedir Dünya"],
                                       secret: secret)
        XCTAssertEqual(sig, LastfmSignature.md5(
            "artist[0]Müslüm Gürsesmethodtrack.scrobbletrack[0]Böyle Kahpedir Dünya" + secret))
    }

    // MARK: - MD5

    func testMd5MatchesKnownVectors() {
        XCTAssertEqual(LastfmSignature.md5(""), "d41d8cd98f00b204e9800998ecf8427e")
        XCTAssertEqual(LastfmSignature.md5("abc"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(LastfmSignature.md5("The quick brown fox jumps over the lazy dog"),
                       "9e107d9d372bb6826bd81d3542a419d6")
    }
}
