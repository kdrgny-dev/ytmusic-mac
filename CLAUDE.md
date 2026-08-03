# YTMusicMac

Native macOS YouTube Music client. WKWebView + SwiftUI shell with menubar, mini-player, hotkeys, themes, queue sync.

## Ground rules

- **Don't break existing features.** Hard rule. Test golden path before claiming done.
- **Verify before shipping.** Get evidence (ytmLog → stderr, screenshots). No deployment guesses.
- **Pragmatic over perfect.** Recommend the best move, not surveys. One sentence per suggestion.
- **No unnecessary comments.** Code speaks for itself; comment only the *why* when it's non-obvious.
- **Language:** Turkish preferred.

## Deployment

```bash
./build.sh              # Build release
killall YTMusic         # Stop app
cp -r build/ /Applications/YTMusic.app
# Relaunch manually
```

Deployment interrupts the running app — do it **last** in a session.

## Key architecture

- **Native mode:** Full SwiftUI shell (sidebar, home, playlists, search, queue, lyrics) over hidden WebView
- **Player state:** `<ytmusic-player-bar>` DOM attrs (`shuffle-on`, `repeat-mode`); use PlayerBridge.swift for detection
- **Radio:** RDAMVM is the ONLY verified seed; shuffle guard prevents skips on boot
- **Shuffle keeper:** Retries against `shuffle-on` attr when YT swallows clicks; see ref_shuffle_keeper.md
- **Themes:** 11 light/dark variants; Theme.palette is source of truth; light themes need `.environment(\.colorScheme)`
- **Thumbnail cache:** CachedAsyncImage (NSCache) + PlaybackClock split to avoid per-tick re-renders
- **Lyrics:** Timed lyrics need ANONYMOUS ANDROID_MUSIC browse; web auth kills them

## Important references (in memory)

Run this in a separate tab to check project context:

```bash
cat /Users/kdrgny/.claude/projects/-Users-kdrgny-Desktop-Devs-YTMusicMac/memory/MEMORY.md
```

Key memories:
- `ref_ytm_player_state_dom.md` — where shuffle/repeat live
- `ref_shuffle_keeper.md` — how shuffle-guard works
- `ref_native_shell_theming.md` — light theme color scheme issue
- `project_deploy_flow.md` — build → swap → relaunch
- `project_status_2026_07.md` — current release state (v0.7.4)

## Current state

- **Shipped:** v0.7.4 with Last.fm scrobbler (Keychain auth) + radio genres
- **Unreleased:** Spotify import from data-export (verify parser vs real Playlist1.json)
- **Next:** Genre stats, Takeout backfill, updater→GitHub API

## Testing UI changes

**No silent verification.** Use the running app:

1. `./build.sh`
2. `killall YTMusic`
3. Swap binary, relaunch
4. Test the feature in the live app — golden path + edge cases
5. Report what you saw

Cannot screenshot (TCC + osascript hangs); you do the visual check.
