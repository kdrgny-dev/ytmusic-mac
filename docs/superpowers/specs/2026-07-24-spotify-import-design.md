# Spotify import

Date: 2026-07-24
Status: approved

## Problem

Someone arriving from Spotify has years of playlists there and an empty library
here. Rebuilding them by hand is the reason they don't switch.

Direction is one-way: Spotify → YouTube Music. This is a YT Music client; there
is nothing to send the other way.

## What already exists

The hard half is built. The similar-tracks feature already:

- searches YT for "artist track" and takes the first song hit (`firstSongMatch`)
- resolves a list of those ~6 at a time with progress reporting (`matchToTracks`)
- creates a playlist from the resulting videoIds in one call
  (`InnerTubeClient.createPlaylist(title:description:privacy:videoIds:)`)

An import is that pipeline with a different source of names. So the new work is
Spotify auth, reading Spotify's library, and the reporting an import needs that a
20-track playlist build didn't.

## Auth: PKCE, no client secret

The credentials given are a client ID and `http://127.0.0.1:8888/callback`, which
is the right shape: a desktop app cannot keep a secret, so Spotify's
Authorization Code + PKCE flow is the correct one and needs no secret.

1. Generate a random `code_verifier`, derive `code_challenge` = base64url(SHA256(verifier))
2. Open Spotify's authorize URL with `code_challenge_method=S256` and a `state`
3. A loopback HTTP listener on 127.0.0.1:8888 catches the redirect, reads `code`
4. Exchange `code` + `verifier` for an access token

Scopes, minimum for what we read: `playlist-read-private`,
`playlist-read-collaborative`, `user-library-read`.

**The `state` parameter is checked, not decorative.** A loopback listener accepts
whatever connects to it, so without verifying `state` any local process could feed
us a code.

**Nothing is persisted.** The access token lives in memory for the duration of the
import and is dropped afterwards; there is no refresh token and no Keychain entry.
An import is a one-off — storing a credential that grants read access to someone's
Spotify account, to save them one click on a rare action, is a bad trade.

The listener binds only to 127.0.0.1, never 0.0.0.0, and shuts down as soon as it
has the code or the user cancels.

## What gets imported

- **Playlists**, chosen from a list. Not all of them silently: importing 80
  playlists unasked would take an hour and fill their library with things they
  wanted to leave behind.
- **Liked Songs** as one playlist, offered the same way.

Each imported playlist is created **private**, whatever it was on Spotify. A
public playlist is a publishing act, and this is a migration.

Titles carry over as-is. The description records where it came from and when,
because six months later "why do I have two of these" is a real question.

## Matching

Reuses `firstSongMatch`, so the quality is whatever YT's own song search gives
for "artist track" — the same bar the similar-tracks feature already ships.

Two things an import needs that it didn't:

- **A report of what didn't match.** A silent 12-of-15 import is worse than a
  loud one: the user has no way to know what they lost. Unmatched tracks are
  listed at the end, copyable.
- **A duration sanity check where YT gives us one.** Search results sometimes
  carry a duration; when both sides have one and they differ by more than 15
  seconds, the match is rejected rather than importing a 10-minute live version
  of a 3-minute song. When either side is missing a duration, the match stands —
  refusing on missing data would reject most of the library.

Spotify's own metadata is the query source: the first artist and the track name.
Not the album, and not featured artists — "Artist feat. Other - Track" as a query
is worse than "Artist - Track" against YT's search.

## Rate and scale

- Spotify pages at 50 (playlists, tracks, liked) — follow `next` until exhausted.
- YT matching stays at the existing 6 concurrent; the cap is politeness, not speed.
- A 500-track playlist is ~85 batches. The UI reports progress per track and can
  be cancelled, and cancelling mid-import leaves whatever was already created
  rather than half-deleting.

## Failure handling

- **No client ID** — the import UI says it's unavailable, like the Last.fm
  features do with no key.
- **Port 8888 already in use** — reported plainly; the redirect URI is registered
  with Spotify and cannot be changed at runtime, so there is no fallback port.
- **User cancels in the browser** — Spotify redirects with `error=access_denied`;
  the listener reads it and the flow ends cleanly.
- **Token exchange fails** — the import never starts; nothing has been created yet.
- **A playlist that creates but fails to fill** — the created playlist stays and
  the failure is reported. Deleting it would be destroying something the user can
  see and might already have opened.
- **YT signed out** — import is unavailable; creating playlists needs auth.

## Testing

The pure pieces carry the tests, and they are the ones that break silently:

- `SpotifyPKCE`: verifier is in Spotify's 43–128 character range, uses only
  unreserved characters, differs per call; challenge is base64url of SHA256 with
  no padding and no `+` or `/`; a known verifier produces a known challenge
- callback parsing: extracts `code`, rejects a mismatched `state`, recognises
  `error=access_denied`, tolerates extra query parameters
- Spotify response parsing: playlist pages, track pages, liked pages; a null
  `track` (Spotify returns those for removed items) is skipped rather than
  crashing; local files are skipped; pagination follows `next` and stops at null
- duration guard: 3s apart matches, 40s apart doesn't, missing on either side
  matches
- query building: takes only the first artist, drops "feat." tails

The auth round trip and a real import are verified live, once, by hand — the
loopback listener and Spotify's consent screen are not unit-testable.

## Out of scope

- Followed artists and saved albums. Playlists and Liked Songs are the ask.
- Re-running an import as a sync. This creates playlists; it does not reconcile
  them.
- Transferring anything back to Spotify.
- Persisting Spotify credentials between imports.
