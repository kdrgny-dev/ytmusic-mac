import XCTest
@testable import YTMusicMac

/// Proves the app's own signature implementation is one Last.fm accepts.
///
/// The unit tests pin the recipe against known MD5 vectors, but a hand-rolled
/// MD5 could still be subtly wrong in a way those don't reach — the only
/// authority on `api_sig` is Last.fm. `auth.getToken` is the right probe: it is
/// signed, so a bad signature fails with error 13, and it needs no user
/// approval, so running it costs nothing.
///
/// Skipped unless `YTM_LIVE_LASTFM=1`, like RadioTasteIntegrationTests.
///
///   YTM_LIVE_LASTFM=1 ./test.sh --filter LastfmSignatureLiveTests
final class LastfmSignatureLiveTests: XCTestCase {

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["YTM_LIVE_LASTFM"] == "1",
                          "live Last.fm test — set YTM_LIVE_LASTFM=1 to run")
        try XCTSkipUnless(!LastfmSecret.apiKey.isEmpty && !LastfmSecret.sharedSecret.isEmpty,
                          "LastfmSecret.swift has no key/secret")
    }

    func testLastfmAcceptsOurSignature() async throws {
        var params = ["method": "auth.getToken", "api_key": LastfmSecret.apiKey]
        params["api_sig"] = LastfmSignature.sign(params, secret: LastfmSecret.sharedSecret)
        params["format"] = "json"

        var comps = URLComponents(string: "https://ws.audioscrobbler.com/2.0/")!
        comps.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: comps.url!)
        request.setValue("YTMusicMac", forHTTPHeaderField: "User-Agent")

        let (data, _) = try await URLSession.shared.data(for: request)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])

        if let error = json["error"] as? Int {
            // 13 is "Invalid method signature supplied" — the exact failure this
            // test exists to catch.
            XCTFail("Last.fm rejected our signature: error \(error) — \(json["message"] as? String ?? "")")
            return
        }
        let token = try XCTUnwrap(json["token"] as? String)
        XCTAssertEqual(token.count, 32, "a token means the signature was accepted")
        print("\n=== live signature check: accepted, token length \(token.count) ===")
    }

    /// The same check for a POST with a batch-shaped parameter set, which is what
    /// scrobbling actually sends — indexed names and non-ASCII values are where a
    /// signature implementation tends to break.
    func testLastfmAcceptsABatchShapedSignature() async throws {
        // No session key, so this is expected to fail with error 9
        // ("Invalid session key") — but NOT with 13. Reaching 9 proves the
        // signature over indexed, non-ASCII parameters was computed correctly.
        var params = [
            "method": "track.scrobble",
            "api_key": LastfmSecret.apiKey,
            "sk": "0000000000000000000000000000000",
            "artist[0]": "Müslüm Gürses",
            "track[0]": "Böyle Kahpedir Dünya",
            "timestamp[0]": "1700000000"
        ]
        params["api_sig"] = LastfmSignature.sign(params, secret: LastfmSecret.sharedSecret)
        params["format"] = "json"

        var request = URLRequest(url: URL(string: "https://ws.audioscrobbler.com/2.0/")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("YTMusicMac", forHTTPHeaderField: "User-Agent")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = Data(params
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").utf8)

        let (data, _) = try await URLSession.shared.data(for: request)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let error = json["error"] as? Int
        print("\n=== live batch signature check: error \(error.map(String.init) ?? "none") — "
              + "\(json["message"] as? String ?? "accepted") ===")
        XCTAssertNotEqual(error, 13,
                          "signature rejected over indexed/non-ASCII parameters: \(json)")
    }
}
