import Foundation
import AppKit

/// Scrobbles listens to Last.fm.
///
/// The queue in `history.sqlite` is the source of truth; this drains it. Nothing
/// here decides *whether* a listen counts — that's `ScrobbleRules` — and nothing
/// here signs — that's `LastfmSignature`. What's left is the session and the
/// draining, both of which need the network and so aren't unit-testable.
@MainActor
final class LastfmScrobbler: ObservableObject {
    static let shared = LastfmScrobbler()

    @Published private(set) var session: LastfmSession?
    @Published private(set) var pendingCount = 0
    @Published private(set) var lastError: String?
    /// True between opening the browser and the user coming back to confirm.
    @Published private(set) var awaitingApproval = false

    private let apiKey: String
    private let secret: String
    private let urlSession: URLSession
    private let base = URL(string: "https://ws.audioscrobbler.com/2.0/")!

    /// The token handed out by `auth.getToken`, waiting for the user to approve
    /// it in the browser. Single use and short-lived, so it isn't persisted.
    private var pendingToken: String?
    private var draining = false

    init(apiKey: String = LastfmSecret.apiKey,
         secret: String = LastfmSecret.sharedSecret,
         urlSession: URLSession = .shared) {
        self.apiKey = apiKey
        self.secret = secret
        self.urlSession = urlSession
        self.session = LastfmSessionStore.load()
        refreshPendingCount()
    }

    /// Scrobbling needs a signed call, so the shared secret is what gates it —
    /// the read-only features only ever needed the key.
    var isAvailable: Bool { !apiKey.isEmpty && !secret.isEmpty }
    var isConnected: Bool { session != nil }

    // MARK: - Connecting

    /// Step one: get a token and send the user to Last.fm to approve it. There's
    /// no callback URL (the API account was created without one deliberately),
    /// so the user comes back and confirms in the app.
    func beginConnect() async {
        guard isAvailable else { return }
        lastError = nil
        guard let token = await call(["method": "auth.getToken"], signed: true)?["token"] as? String
        else {
            lastError = L10n.t("lastfm.error.tokenFailed")
            return
        }
        pendingToken = token
        awaitingApproval = true
        var comps = URLComponents(string: "https://www.last.fm/api/auth/")!
        comps.queryItems = [URLQueryItem(name: "api_key", value: apiKey),
                            URLQueryItem(name: "token", value: token)]
        if let url = comps.url { NSWorkspace.shared.open(url) }
    }

    /// Step two, after the user approved in the browser: trade the token for a
    /// session key that doesn't expire.
    func completeConnect() async {
        guard let token = pendingToken else { return }
        lastError = nil
        guard let body = await call(["method": "auth.getSession", "token": token], signed: true),
              let s = body["session"] as? [String: Any],
              let key = s["key"] as? String,
              let name = s["name"] as? String
        else {
            // Almost always "the user hasn't clicked allow yet" — keep the token
            // so they can approve and try again without starting over.
            lastError = L10n.t("lastfm.error.notApproved")
            return
        }
        let session = LastfmSession(username: name, key: key)
        LastfmSessionStore.save(session)
        self.session = session
        pendingToken = nil
        awaitingApproval = false
        await drain()
    }

    func cancelConnect() {
        pendingToken = nil
        awaitingApproval = false
        lastError = nil
    }

    /// Forgets the session but keeps the queue — reconnecting shouldn't lose
    /// listens that piled up.
    func disconnect() {
        LastfmSessionStore.clear()
        session = nil
        lastError = nil
    }

    // MARK: - Sending

    /// Transient status, never queued: a stale "now playing" is worse than none.
    func updateNowPlaying(artist: String, track: String, album: String?, durationMs: Int64) {
        guard isConnected, let sk = session?.key, !artist.isEmpty, !track.isEmpty else { return }
        var params = ["method": "track.updateNowPlaying", "artist": artist,
                      "track": track, "sk": sk]
        if let album, !album.isEmpty { params["album"] = album }
        if durationMs > 0 { params["duration"] = String(durationMs / 1000) }
        Task { _ = await call(params, signed: true, post: true) }
    }

    /// Queue a finished listen, then try to send. Queueing first is the point:
    /// if the send fails the listen is already safe.
    func record(artist: String, track: String, album: String?,
                durationMs: Int64, playedMs: Int64, startedAt: Date) {
        guard isConnected, let store = PlayHistoryStore.shared,
              ScrobbleRules.qualifies(durationMs: durationMs, playedMs: playedMs)
        else { return }
        store.queueScrobble(PendingScrobble(id: 0,
                                            artist: ArtistName.primary(artist),
                                            track: track, album: album,
                                            durationSeconds: durationMs / 1000,
                                            startedAt: startedAt, attempts: 0))
        refreshPendingCount()
        Task { await drain() }
    }

    /// Sends everything waiting, oldest first, in batches of 50.
    func drain() async {
        guard isConnected, isAvailable, !draining, let store = PlayHistoryStore.shared else { return }
        draining = true
        defer {
            draining = false
            refreshPendingCount()
        }

        while true {
            let batch = store.pendingScrobbles(limit: 50)
            guard !batch.isEmpty else { return }
            guard let sk = session?.key else { return }

            var params = ["method": "track.scrobble", "sk": sk]
            for (i, s) in batch.enumerated() {
                params["artist[\(i)]"] = s.artist
                params["track[\(i)]"] = s.track
                params["timestamp[\(i)]"] = String(Int64(s.startedAt.timeIntervalSince1970))
                if let album = s.album, !album.isEmpty { params["album[\(i)]"] = album }
                if s.durationSeconds > 0 { params["duration[\(i)]"] = String(s.durationSeconds) }
            }

            guard let body = await call(params, signed: true, post: true) else {
                // Whole batch failed — offline, rate limited, or rejected.
                store.recordScrobbleFailure(ids: batch.map(\.id))
                return
            }
            if let error = body["error"] as? Int {
                // 9 = invalid session key: revoked on Last.fm's side. Stop and
                // ask for a reconnect rather than burning attempts.
                if error == 9 {
                    disconnect()
                    lastError = L10n.t("lastfm.error.reconnect")
                } else {
                    store.recordScrobbleFailure(ids: batch.map(\.id))
                }
                return
            }
            // Accepted (individually ignored rows are dropped too — retrying a
            // row Last.fm refused can only fail again).
            store.deleteScrobbles(ids: batch.map(\.id))
            if batch.count < 50 { return }
        }
    }

    func refreshPendingCount() {
        pendingCount = PlayHistoryStore.shared?.pendingScrobbleCount() ?? 0
    }

    // MARK: - Transport

    private func call(_ params: [String: String], signed: Bool,
                      post: Bool = false) async -> [String: Any]? {
        guard isAvailable else { return nil }
        var all = params
        all["api_key"] = apiKey
        if signed { all["api_sig"] = LastfmSignature.sign(all, secret: secret) }
        all["format"] = "json"

        var request: URLRequest
        if post {
            request = URLRequest(url: base)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(formEncoded(all).utf8)
        } else {
            var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)!
            comps.percentEncodedQuery = formEncoded(all)
            guard let url = comps.url else { return nil }
            request = URLRequest(url: url)
        }
        request.setValue("YTMusicMac", forHTTPHeaderField: "User-Agent")

        guard let (data, _) = try? await urlSession.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return json
    }

    /// Last.fm's own encoder expects `+`-free percent encoding; URLComponents
    /// leaves some characters (notably `+` and `&` inside values) alone, which
    /// silently corrupts titles that contain them.
    private func formEncoded(_ params: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return params
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }
}
