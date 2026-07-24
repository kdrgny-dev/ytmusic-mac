import Foundation

/// One sidebar folder. Local only — YouTube Music has no folder concept in its
/// API or its own UI, so there is nothing to sync and nothing to reconcile.
struct PlaylistFolder: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var playlistIds: [String]
    var collapsed: Bool

    init(id: String = UUID().uuidString, name: String,
         playlistIds: [String] = [], collapsed: Bool = false) {
        self.id = id
        self.name = name
        self.playlistIds = playlistIds
        self.collapsed = collapsed
    }
}

/// Owns the sidebar's folders and the rules about them.
///
/// Kept out of the view model on purpose: this is a small amount of state with a
/// few real invariants, and those invariants are worth testing without a view or
/// a database. Backed by UserDefaults, following `playlistOrder`'s precedent —
/// folders are sidebar state, not listening data, so `history.sqlite` would mean
/// a migration for something the history has no interest in.
final class PlaylistFolderStore {
    static let storageKey = "pref.playlistFolders"

    private let defaults: UserDefaults
    private(set) var folders: [PlaylistFolder] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    // MARK: - Reading

    func folder(id: String) -> PlaylistFolder? {
        folders.first { $0.id == id }
    }

    func folderId(holding playlistId: String) -> String? {
        folders.first { $0.playlistIds.contains(playlistId) }?.id
    }

    /// A folder's playlists, in the folder's order, resolved against the library
    /// we actually have.
    ///
    /// Ids the library doesn't return are skipped rather than rendered as a ghost
    /// row — a playlist can vanish (deleted elsewhere) or merely fail to load
    /// this launch, and we can't tell those apart. They stay in storage either
    /// way, so a failed load doesn't silently unfile them.
    func contents(of folderId: String,
                  in library: [NativeShellViewModel.PlaylistSummary]
    ) -> [NativeShellViewModel.PlaylistSummary] {
        guard let folder = folder(id: folderId) else { return [] }
        let byId = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return folder.playlistIds.compactMap { byId[$0] }
    }

    /// Everything not filed in any folder, in the order it arrived.
    func loose(from library: [NativeShellViewModel.PlaylistSummary]
    ) -> [NativeShellViewModel.PlaylistSummary] {
        guard !folders.isEmpty else { return library }
        let filed = Set(folders.flatMap(\.playlistIds))
        return library.filter { !filed.contains($0.id) }
    }

    // MARK: - Mutating

    /// Returns the new folder's id, or nil when the name was blank — a nameless
    /// folder is unusable in a sidebar.
    @discardableResult
    func createFolder(named name: String, with playlistId: String? = nil) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let playlistId { detach(playlistId) }
        let folder = PlaylistFolder(name: trimmed,
                                    playlistIds: playlistId.map { [$0] } ?? [])
        folders.append(folder)
        save()
        return folder.id
    }

    /// Files a playlist, taking it out of whatever folder held it: two copies in
    /// one sidebar read as a duplicate, not as organisation.
    func add(playlistId: String, to folderId: String) {
        guard folders.contains(where: { $0.id == folderId }) else { return }
        detach(playlistId)
        guard let index = folders.firstIndex(where: { $0.id == folderId }) else { return }
        folders[index].playlistIds.append(playlistId)
        save()
    }

    func remove(playlistId: String) {
        guard folderId(holding: playlistId) != nil else { return }
        detach(playlistId)
        save()
    }

    func rename(folderId: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = folders.firstIndex(where: { $0.id == folderId }) else { return }
        folders[index].name = trimmed
        save()
    }

    /// Removes the folder and keeps every playlist — they return to the loose
    /// list. Never called "delete" in the UI for exactly this reason.
    func ungroup(folderId: String) {
        folders.removeAll { $0.id == folderId }
        save()
    }

    func setCollapsed(folderId: String, _ collapsed: Bool) {
        guard let index = folders.firstIndex(where: { $0.id == folderId }) else { return }
        folders[index].collapsed = collapsed
        save()
    }

    /// Drops a playlist from wherever it currently sits, without saving — every
    /// caller saves once it has finished its own change.
    private func detach(_ playlistId: String) {
        for index in folders.indices {
            folders[index].playlistIds.removeAll { $0 == playlistId }
        }
    }

    // MARK: - Persistence

    private func load() {
        guard let data = defaults.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([PlaylistFolder].self, from: data)
        else {
            // Absent or unreadable: an empty sidebar section beats a crash.
            folders = []
            return
        }
        folders = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(folders) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
