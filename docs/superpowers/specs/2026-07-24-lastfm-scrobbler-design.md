# Last.fm scrobbler

Date: 2026-07-24
Status: approved

## Problem

The app tracks every listen locally (`plays` in history.sqlite) but that history
goes nowhere. Last.fm is already a dependency — it powers the similar-tracks
playlist and, since the genre rows, artist tags — yet the relationship is
one-way: we read from it and send nothing back.

## What exists to build on

- `LastfmClient` with a working `apiKey`, and now a `sharedSecret` verified live
  against `auth.getToken` (the signature was accepted and a token returned).
- `PlayTracker`, which already decides when a listen "counts" and fires once per
  qualifying play. Its threshold is close to Last.fm's but not the same, which is
  the one piece of real logic this feature adds beyond plumbing.

## Decisions

1. **Desktop auth flow, no callback URL.** `auth.getToken` → open
   `last.fm/api/auth/?api_key=…&token=…` in the browser → user approves →
   `auth.getSession` exchanges the token for a session key that does not expire.
   Web auth would need a callback URL and a local listener or URL scheme for no
   benefit; the API account was created without one deliberately.
2. **Session key in the Keychain, not UserDefaults.** It grants write access to
   the user's Last.fm account for as long as it isn't revoked. It is a
   credential, and credentials do not belong in a plist.
3. **Scrobbles queue in SQLite and survive quitting.** A listen that happened is
   a fact; losing it because the network blinked or the app closed defeats the
   feature. The queue is the source of truth and the network is a drain on it.
4. **Last.fm's threshold, not ours.** `PlayTracker` records a play at 30s or half
   the track. Last.fm's rule is half the track *or* four minutes, whichever comes
   first, and it refuses tracks under 30s entirely. Those differ for anything
   over eight minutes, so the scrobbler applies Last.fm's rule itself rather than
   inheriting a nearly-right one.
5. **Scrobbling is off until connected, and can be turned off while connected.**
   Sending listening history to a third party is not a default.
6. **Timestamps are the listen's start, in UTC seconds.** Last.fm dedupes on
   artist+track+timestamp, so a replayed queue must not shift them or the same
   listen lands twice.

## Architecture

Four units, three of them pure and therefore where the tests live.

### `LastfmSignature` (pure)

`api_sig` = MD5 of every parameter sorted by name, concatenated as name+value,
with the shared secret appended. `format` and `callback` are excluded from the
signature — including them is the classic cause of error 13.

Verified against the real API before any of this was written, so the tests pin
behaviour that is known correct rather than assumed.

### `ScrobbleRules` (pure)

Given a track's duration and how much of it played, answers "does this scrobble?"

- under 30s of duration → never, whatever happened
- played >= min(duration / 2, 240s) → yes
- otherwise no

Duration unknown (0) falls back to 240s played, since half of nothing is nothing.

### `ScrobbleQueue` — migration v6 on `history.sqlite`

```sql
CREATE TABLE scrobbles (
  id         INTEGER PRIMARY KEY,
  artist     TEXT NOT NULL,
  track      TEXT NOT NULL,
  album      TEXT,
  duration_s INTEGER NOT NULL DEFAULT 0,
  started_at INTEGER NOT NULL,
  attempts   INTEGER NOT NULL DEFAULT 0,
  UNIQUE(artist, track, started_at)
);
```

`UNIQUE(artist, track, started_at)` is Last.fm's own dedupe key, enforced locally
so a double-fire from the bridge can't queue the same listen twice.

`attempts` bounds retries: a scrobble Last.fm keeps rejecting (a malformed track,
a banned artist) must eventually be dropped rather than blocking the queue
forever. Dropped after 5 attempts.

### `LastfmScrobbler`

Owns the session and drains the queue.

- `nowPlaying` on track change — fire and forget, never queued. It is a
  transient status; a stale one is worse than none.
- `scrobble` in batches of up to 50 (the API's limit), oldest first.
- Drains on: a new scrobble arriving, coming back online
  (`ConnectionMonitor` already exists), and app launch.
- A batch that fails as a whole increments `attempts` and stays queued. Rows
  Last.fm reports as individually ignored are deleted — retrying them can only
  fail again.

## Settings

One section: connect/disconnect, the connected username, and a count of anything
waiting in the queue. Disconnecting clears the session key from the Keychain and
leaves the queue alone — reconnecting should not lose listens.

## Failure handling

- **No `sharedSecret`** — the section says scrobbling is unavailable, like the
  similar-tracks feature does with no key.
- **Not connected** — nothing is queued at all. Queuing listens for an account
  that may never be connected would replay a stranger's history on connect.
- **Offline** — listens queue and drain later. This is the normal case, not an
  error.
- **Session revoked on Last.fm's side** (error 9) — clear the session, mark as
  disconnected, keep the queue. The user reconnects and the backlog goes.
- **Rate limited** (error 29) — stop draining, retry on the next trigger.

## Testing

The pure units carry the real tests:

- signature: parameter order doesn't matter, `format`/`callback` excluded, a
  known parameter set produces a stable hash
- rules: a 20s track never scrobbles; a 3-minute track at 90s does; a
  10-minute track at 241s does but at 239s does not; unknown duration needs 240s
- queue: FIFO, the unique constraint rejects a duplicate listen, batches cap at
  50, `attempts` increments and a row is dropped at the limit, deleting one row
  leaves the rest
- migration: v6 applies with plays, tags and radio rows intact

The session exchange and the network drain are covered by one live integration
test, skipped unless `YTM_LIVE_LASTFM=1`, following `RadioTasteIntegrationTests`.

## Out of scope

- Loving tracks on Last.fm from the app (the like button stays YT-only).
- Importing Last.fm history into the local store.
- Scrobbling to anything else (ListenBrainz).
