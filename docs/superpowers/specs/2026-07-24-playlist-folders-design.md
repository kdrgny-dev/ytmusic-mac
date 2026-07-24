# Playlist folders in the sidebar

Date: 2026-07-24
Status: approved

## Problem

The sidebar is one flat list of every playlist in the library. Drag-to-reorder
(`playlistOrder`) is the only organising tool, and reordering stops helping once
the list is long enough to scroll — a scroll is not a structure. There is no way
to say "these six belong together".

## Why local

YouTube Music has no folder concept, in its API or its own UI. So there is
nothing to sync and nothing to reconcile: folders are a local view over
`playlists`, exactly like `playlistOrder` already is.

That also decides the failure mode. Folders reference playlists by browseId, and
the library is refetched on every launch — so a folder can end up holding an id
that no longer exists (playlist deleted on the phone, library access lost). The
folder must render what it can and silently ignore the rest, never show an empty
ghost row.

## Decisions

1. **Stored in UserDefaults as JSON**, under `pref.playlistFolders`, following
   `playlistOrder`'s precedent. Folders are sidebar state, not listening data —
   putting them in `history.sqlite` would mean a migration for something the
   history has no interest in.
2. **Folders sit above the loose playlists**, in their own order. Not interleaved:
   interleaving means one ordering model spanning two kinds of thing, and the
   payoff — a folder in the middle of the list — is worth less than the
   complexity. The existing `orderedPlaylists` behaviour is untouched below.
3. **No nesting.** A folder holds playlists, never other folders. Nesting is what
   turns a sidebar into a file browser.
4. **A playlist lives in at most one folder.** Moving it into a second removes it
   from the first — two copies in the sidebar would read as duplicates, the same
   reason the radio rows dedupe.
5. **Deleting a folder never deletes playlists.** It ungroups them: they return
   to the loose list. The word "delete" next to a container the user filled is
   the most dangerous label in the design, so the menu says *Ungroup* instead.
6. **The collapsed sidebar stays flat.** The icon rail is 44px wide with no room
   for hierarchy; it keeps showing every playlist as today. Folders are an
   expanded-sidebar affordance.
7. **Collapse state persists per folder.** A folder the user closed must stay
   closed across launches, or it isn't organisation.

## Data

```swift
struct PlaylistFolder: Codable, Identifiable, Equatable {
    var id: String          // UUID string, stable across renames
    var name: String
    var playlistIds: [String]
    var collapsed: Bool
}
```

`id` is a UUID rather than the name so a rename can't orphan the contents or
collide with another folder.

`PlaylistFolderStore` owns the array: load, save, and every mutation
(create/rename/ungroup/add/remove/move). Pure logic over an in-memory array plus
one UserDefaults read and write, so the whole thing is testable without a view.

The store enforces the invariants rather than trusting callers:

- adding a playlist removes it from whatever folder held it
- a folder never holds the same id twice
- ids unknown to the current library are kept in storage but filtered on read,
  so a playlist that temporarily fails to load doesn't get silently unfiled

## Sidebar behaviour

Expanded sidebar, top to bottom: folder rows (each expandable), then the loose
playlists exactly as they render today.

A folder row shows a chevron, a folder glyph, the name, and the count of
playlists it holds. Clicking the row toggles collapse — nothing else, because a
folder has nothing to open.

**Getting a playlist into a folder**, two ways, because each fails where the
other works:

- *Drag* the playlist onto a folder row. Direct, but useless when the folder is
  scrolled out of view.
- *Context menu → Move to folder ▸* listing every folder plus **New folder…**.
  Works regardless of scroll position, and is the only route on a trackpad the
  user would rather not drag on.

**Getting it out**: context menu → *Remove from folder* on a playlist inside one.

**Folder context menu**: Rename, Ungroup.

The rename prompt reuses the existing overlay pattern (`RenamePlaylistOverlay`
and its `renameTarget` published property) rather than inventing a second dialog
style — a new folder is created by the same prompt, with an empty initial name.

Dragging a playlist that already sits in a folder onto a *different* folder moves
it. Dropping it on its own folder is a no-op, not a duplicate.

## Out of scope

- Reordering folders themselves, and reordering playlists inside a folder. Both
  are the same drag machinery as the loose list and can be added later; shipping
  the grouping first is what makes the sidebar usable.
- Nested folders.
- Folders in the collapsed icon rail.
- Any attempt to represent folders in YT.

## Testing

`PlaylistFolderStore` carries the tests, and it needs no view or database:

- create a folder, and create one seeded with a playlist
- adding a playlist to a second folder removes it from the first
- adding the same playlist twice leaves one entry
- removing a playlist from a folder leaves the playlist alone
- ungrouping deletes the folder and keeps every playlist
- renaming preserves contents and id
- ids not present in the library are filtered out of the rendered contents but
  survive in storage across a save/load round trip
- collapse state round-trips
- loose playlists are exactly the library minus everything filed, in the existing
  `orderedPlaylists` order
- a corrupt or absent UserDefaults value loads as "no folders" rather than
  throwing
