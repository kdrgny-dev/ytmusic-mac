import Foundation
import AppKit

/// Runs a Spotify → YT Music import from Spotify's own data export.
///
/// There is no API path here, on purpose. Spotify's Web API only hands over
/// playlists the user *created*, and the only quota mode a personal app can
/// reach is Development Mode, where that restriction applies — extended quota
/// needs a registered business with 250k monthly users. The export covers
/// playlists "created or saved", contents included, and Spotify hands it over
/// themselves. Since the export is a superset, keeping OAuth, PKCE, a loopback
/// listener and a Keychain token around bought nothing but surface.
///
/// The matching and playlist-creation halves already existed for the
/// similar-tracks feature. What this adds is the reporting an import needs —
/// chiefly a list of what didn't match, because a silent 12-of-15 import is
/// worse than a loud one.
@MainActor
final class SpotifyImporter: ObservableObject {

    enum Stage: Equatable {
        case idle
        case picking                                   // files read, waiting on the user
        case importing(playlist: String, done: Int, total: Int)
        case finished(Report)
    }

    /// What actually happened, per playlist.
    struct Report: Equatable {
        struct Entry: Equatable, Identifiable {
            let name: String
            let matched: Int
            let total: Int
            /// "Artist — Title" for each track with no YT match, so the user can
            /// see exactly what they lost rather than only a count.
            let missed: [String]
            var id: String { name }
        }
        var entries: [Entry] = []

        var matched: Int { entries.reduce(0) { $0 + $1.matched } }
        var total: Int { entries.reduce(0) { $0 + $1.total } }
        var missed: [String] { entries.flatMap(\.missed) }
    }

    @Published private(set) var stage: Stage = .idle
    @Published private(set) var playlists: [SpotifyExportPlaylist] = []
    @Published var selected: Set<String> = []
    @Published private(set) var error: String?

    private var importTask: Task<Void, Never>?

    /// Supplied by the view model: matching and creating both live there, where
    /// the InnerTube client and the library state are.
    private let matcher: (SpotifyTrack) async -> NativeShellViewModel.TrackSummary?
    private let creator: (String, String, [String]) async -> Bool

    init(matcher: @escaping (SpotifyTrack) async -> NativeShellViewModel.TrackSummary?,
         creator: @escaping (String, String, [String]) async -> Bool) {
        self.matcher = matcher
        self.creator = creator
    }

    // MARK: - Reading the export

    /// Reads the JSON files out of Spotify's "Download your data" package.
    ///
    /// The user picks the extracted `.json` files; unzipping is left to Finder
    /// rather than shipping an archive reader for a once-per-migration step.
    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.json]
        panel.message = L10n.t("spotify.export.pickMessage")
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }

        var found: [SpotifyExportPlaylist] = []
        var unknown: [String] = []
        for url in panel.urls {
            guard let data = try? Data(contentsOf: url) else {
                unknown.append(url.lastPathComponent)
                continue
            }
            let result = SpotifyExportParser.parse(data: data)
            found.append(contentsOf: result.playlists)
            // Naming what we saw beats importing nothing quietly — the field
            // names in this file are undocumented, so this is the path a wrong
            // guess takes.
            if let seen = result.unrecognised {
                unknown.append("\(url.lastPathComponent) — \(seen)")
            }
        }

        playlists = found
        selected = []
        error = unknown.isEmpty ? nil : L10n.t("spotify.export.unrecognised",
                                               unknown.joined(separator: "; "))
        stage = found.isEmpty ? .idle : .picking
    }

    func toggle(_ playlist: SpotifyExportPlaylist) {
        if selected.contains(playlist.id) { selected.remove(playlist.id) }
        else { selected.insert(playlist.id) }
    }

    /// One click for a 90-playlist export; selecting them by hand is the kind of
    /// chore that makes people give up on migrating.
    func toggleAll() {
        selected = selected.count == playlists.count ? [] : Set(playlists.map(\.id))
    }

    var selectedTrackCount: Int {
        playlists.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.tracks.count }
    }

    // MARK: - Import

    func startImport() {
        guard case .picking = stage else { return }
        let chosen = playlists.filter { selected.contains($0.id) }
        guard !chosen.isEmpty else { return }

        importTask = Task { [weak self] in
            guard let self else { return }
            var report = Report()
            for playlist in chosen {
                if Task.isCancelled { break }
                report.entries.append(await self.importOne(playlist))
            }
            self.stage = .finished(report)
        }
    }

    /// Matches one playlist's tracks and creates it.
    ///
    /// Always returns an entry, even for an empty playlist: one that quietly
    /// vanishes from the report is the silent failure the report exists to stop.
    private func importOne(_ playlist: SpotifyExportPlaylist) async -> Report.Entry {
        let tracks = playlist.tracks
        stage = .importing(playlist: playlist.name, done: 0, total: tracks.count)

        var videoIds: [String] = []
        var missed: [String] = []
        let batchSize = 6                    // the cap the app already uses on YT

        var index = 0
        while index < tracks.count {
            if Task.isCancelled { break }
            let slice = Array(tracks[index..<min(index + batchSize, tracks.count)])
            let results = await withTaskGroup(of: (Int, String?).self) { group -> [(Int, String?)] in
                for (offset, track) in slice.enumerated() {
                    group.addTask { [matcher] in
                        guard let hit = await matcher(track) else { return (offset, nil) }
                        return (offset, hit.id)
                    }
                }
                var acc: [(Int, String?)] = []
                for await pair in group { acc.append(pair) }
                return acc
            }
            // Keep the export's order: the group finishes out of order.
            for (offset, id) in results.sorted(by: { $0.0 < $1.0 }) {
                if let id { videoIds.append(id) }
                else { missed.append("\(slice[offset].artist) — \(slice[offset].title)") }
            }
            index += batchSize
            stage = .importing(playlist: playlist.name,
                               done: min(index, tracks.count), total: tracks.count)
        }

        if !videoIds.isEmpty {
            let description = L10n.t("spotify.importedDescription",
                                     DateFormatter.localizedString(from: Date(),
                                                                   dateStyle: .medium,
                                                                   timeStyle: .none))
            // Created private whatever it was on Spotify: a public playlist is a
            // publishing act, and this is a migration.
            _ = await creator(playlist.name, description, videoIds)
        }
        return Report.Entry(name: playlist.name, matched: videoIds.count,
                            total: tracks.count, missed: missed)
    }

    func cancel() {
        importTask?.cancel()
        importTask = nil
        stage = playlists.isEmpty ? .idle : .picking
    }

    func reset() {
        importTask?.cancel()
        importTask = nil
        stage = .idle
        playlists = []
        selected = []
        error = nil
    }
}
