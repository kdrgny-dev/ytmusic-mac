# Radio history and pinning

Date: 2026-07-24
Status: approved

## Problem

Nothing records that you listened to a radio. Two separate gaps:

- The **local store** (`plays` in history.sqlite) records tracks only. A radio is
  a container, and containers leave no trace — so a radio you liked is
  unrecoverable once it scrolls off the page.
- The **History page** shows YT's own watch history, which is also tracks only.
  YT has no concept of "radios I listened to".

And the radio page is entirely generated: every row is recomputed from listening
history and rerolled by refresh. There is no way to hold onto a radio you want to
come back to — the card you liked yesterday may simply not be there today.

## Decisions

1. **Record every radio start automatically.** No "save" button to remember to
   press. The user asked to be able to go back to a radio, and the only reliable
   way is to have written it down when it played.
2. **One row per radio, not per play.** Upsert on the playlist id: bump a counter
   and a timestamp. That gives "recently listened", "most listened" and pinning
   from one table, and the table can't grow without bound the way a session log
   would.
3. **Pinning is a flag on that same row.** A pinned radio is one you already
   played — there is no way to pin a radio you've never opened, and inventing one
   would mean a second concept for the same thing.
4. **Surfaced in both places the user named.** A "Radios" section on the History
   page, and pinned + recent rows at the top of the radio page.
5. **Pinned and recent rows survive refresh.** Refresh rerolls generated rows;
   these two are records, not suggestions, so reroll must not touch them.

## Data

Migration v4 on `history.sqlite`:

```sql
CREATE TABLE radio_plays (
  list_id       TEXT PRIMARY KEY,   -- RDAMVM… or YT's own RD…/VLRD…
  seed_video_id TEXT NOT NULL,
  title         TEXT NOT NULL,
  artist        TEXT,
  artwork_url   TEXT,
  first_at      INTEGER NOT NULL,
  last_at       INTEGER NOT NULL,
  plays         INTEGER NOT NULL DEFAULT 1,
  pinned        INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX idx_radio_last ON radio_plays(last_at);
```

`list_id` is the identity because it's what actually plays: two different seeds
never share one, and the same seed always produces the same one. Keyed on the
seed instead, YT's own mixes (which have no seed of ours) would have nowhere to go.

Artwork is stored at the size the card wants; `YTImageURL` already rewrites the
size suffix on read, the same as the `plays` table does.

## Recording

Two entry points exist and both must record, or the feature silently covers half
the radios:

| Path | What starts | Recorded as |
|---|---|---|
| `startRadio(_ t: TrackSummary)` | our stations, `RDAMVM<seed>` | seed = the track |
| `playHomeCard(_ c: HomeCard)` where id is `RD…`/`VLRD…` | YT's own mixes | seed = "" |

`startRadio(_ station: RadioStation)` already funnels into the TrackSummary
variant, so it needs no separate hook.

A YT mix has no seed video of ours; replaying it means loading its playlist id,
not seeding from a track. So `seed_video_id` is empty for those and the replay
path branches on that — one field, not a second table.

Write is fire-and-forget on the store's existing serial queue, like `record(_:)`:
a failed insert must never interrupt playback.

## Surfaces

**Radio page**, above every generated row:

- `Sabitlenenler` / *Pinned* — `pinned = 1`, most recent first. Hidden when empty.
- `Son dinlediklerin` / *Recently played* — `pinned = 0`, by `last_at`, capped at
  12. Hidden when empty.

Both are built by `RadioSectionsBuilder` alongside the genre rows so section
ordering lives in one place, and both are excluded from the reroll.

**History page** gets a radios section at the top of the existing list. It renders
from the local table, so unlike the rest of that page it works when signed out.

**Pin toggle** goes in the context menu that radio cards already have
(`radioStationContextMenu`), plus the mix-card menu. Label flips between
`Sabitle` and `Sabitlemeyi kaldır`.

## Replay

Tapping a recorded radio starts it again:

- seed present → the existing `startRadio` path, unchanged
- seed empty (a YT mix) → load `/watch?list=<list_id>`

Both keep the shuffle guard behaviour that `startRadio` already arms, since a
replayed radio is still a radio page and the keeper must stay out of it.

## Failure handling

- **History disabled** — nothing is recorded and both rows are absent, matching
  how every other local-history feature is gated by `Preferences.historyEnabled`.
- **A radio whose id we can't determine** — not recorded rather than recorded
  wrong. A row that can't be replayed is worse than a missing row.
- **Pin on a radio no longer in the table** — impossible by construction: pinning
  is only reachable from a row that exists.

## Testing

The store and the section building are the parts worth testing:

- upsert: playing the same radio twice leaves one row, `plays = 2`, `last_at`
  advanced, `first_at` untouched
- a YT mix records with an empty seed and still replays
- recents exclude pinned rows, so a radio never appears in both rows at once
- recents are ordered by `last_at`, not by play count
- recents are capped
- pinning survives a reroll, and reroll doesn't reorder either row
- pinned/recent rows come before the genre rows
- rows are absent, not empty, when there's nothing to show
- toggling pin twice returns to the original state

## Out of scope

- Editing a recorded radio's title or artwork.
- Syncing any of this to YT — YT has no radio-history concept to sync with.
- Playlist folders and the Last.fm scrobbler, still their own specs.
