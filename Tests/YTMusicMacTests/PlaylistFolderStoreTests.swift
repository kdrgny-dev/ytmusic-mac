import XCTest
@testable import YTMusicMac

/// Sidebar folders. Purely local — YT Music has no folder concept — so the store
/// is an array plus a UserDefaults round trip, and every rule lives here rather
/// than in the view.
final class PlaylistFolderStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var store: PlaylistFolderStore!

    override func setUp() {
        // A private suite per test: the real one is the user's live sidebar.
        defaults = UserDefaults(suiteName: "folders-test-\(UUID().uuidString)")!
        store = PlaylistFolderStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: defaults.description)
        store = nil
    }

    /// createFolder returns nil only for a blank name, which the dedicated test
    /// covers — everywhere else a folder is expected, so force-unwrap and let a
    /// regression crash the test loudly.
    private func make(_ name: String, with playlistId: String? = nil) -> String {
        store.createFolder(named: name, with: playlistId)!
    }

    // MARK: - Creating

    func testStartsWithNoFolders() {
        XCTAssertTrue(store.folders.isEmpty)
    }

    func testCreatesAFolder() {
        let id = make("Akşam")
        XCTAssertEqual(store.folders.map(\.name), ["Akşam"])
        XCTAssertEqual(store.folders.first?.id, id)
        XCTAssertTrue(store.folders.first?.playlistIds.isEmpty ?? false)
    }

    /// The common route in: right-click a playlist, "New folder…".
    func testCreatesAFolderAlreadyHoldingAPlaylist() {
        store.createFolder(named: "Akşam", with: "PL1")
        XCTAssertEqual(store.folders.first?.playlistIds, ["PL1"])
    }

    func testAFolderNameIsTrimmed() {
        store.createFolder(named: "   Akşam  ")
        XCTAssertEqual(store.folders.first?.name, "Akşam")
    }

    func testRefusesABlankName() {
        store.createFolder(named: "   ")
        XCTAssertTrue(store.folders.isEmpty, "a nameless folder is unusable in a sidebar")
    }

    /// Two folders may share a name — the id is what identifies them, so a rename
    /// can't orphan contents or collide.
    func testTwoFoldersCanShareAName() {
        let a = make("Same")
        let b = make("Same")
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(store.folders.count, 2)
    }

    // MARK: - Filing playlists

    func testAddsAPlaylistToAFolder() {
        let f = make("Akşam")
        store.add(playlistId: "PL1", to: f)
        XCTAssertEqual(store.folders.first?.playlistIds, ["PL1"])
    }

    /// A playlist in two folders would show up twice in one sidebar, which reads
    /// as a duplicate rather than as organisation.
    func testMovingToAnotherFolderRemovesItFromTheFirst() {
        let a = make("A", with: "PL1")
        let b = make("B")
        store.add(playlistId: "PL1", to: b)
        XCTAssertEqual(store.folder(id: a)?.playlistIds, [])
        XCTAssertEqual(store.folder(id: b)?.playlistIds, ["PL1"])
    }

    func testAddingTheSamePlaylistTwiceKeepsOneEntry() {
        let f = make("A")
        store.add(playlistId: "PL1", to: f)
        store.add(playlistId: "PL1", to: f)
        XCTAssertEqual(store.folder(id: f)?.playlistIds, ["PL1"])
    }

    func testRemovesAPlaylistFromItsFolder() {
        let f = make("A", with: "PL1")
        store.remove(playlistId: "PL1")
        XCTAssertEqual(store.folder(id: f)?.playlistIds, [])
    }

    func testRemovingAPlaylistThatIsNotFiledIsHarmless() {
        store.createFolder(named: "A", with: "PL1")
        store.remove(playlistId: "PL-unknown")
        XCTAssertEqual(store.folders.first?.playlistIds, ["PL1"])
    }

    func testReportsWhichFolderHoldsAPlaylist() {
        let f = make("A", with: "PL1")
        XCTAssertEqual(store.folderId(holding: "PL1"), f)
        XCTAssertNil(store.folderId(holding: "PL2"))
    }

    func testAddingToAnUnknownFolderChangesNothing() {
        store.createFolder(named: "A", with: "PL1")
        store.add(playlistId: "PL2", to: "no-such-folder")
        XCTAssertEqual(store.folders.first?.playlistIds, ["PL1"])
    }

    // MARK: - Renaming and ungrouping

    func testRenameKeepsTheIdAndContents() {
        let f = make("Eski", with: "PL1")
        store.rename(folderId: f, to: "Yeni")
        XCTAssertEqual(store.folder(id: f)?.name, "Yeni")
        XCTAssertEqual(store.folder(id: f)?.playlistIds, ["PL1"])
    }

    func testRenameRefusesABlankName() {
        let f = make("Eski")
        store.rename(folderId: f, to: "  ")
        XCTAssertEqual(store.folder(id: f)?.name, "Eski")
    }

    /// The dangerous one: a container the user filled must never take its
    /// contents down with it.
    func testUngroupingRemovesTheFolderAndKeepsThePlaylists() {
        let f = make("A", with: "PL1")
        store.add(playlistId: "PL2", to: f)
        store.ungroup(folderId: f)
        XCTAssertTrue(store.folders.isEmpty)
        XCTAssertNil(store.folderId(holding: "PL1"))
        XCTAssertNil(store.folderId(holding: "PL2"))
    }

    // MARK: - Collapse

    func testCollapseStateToggles() {
        let f = make("A")
        XCTAssertFalse(store.folder(id: f)?.collapsed ?? true)
        store.setCollapsed(folderId: f, true)
        XCTAssertTrue(store.folder(id: f)?.collapsed ?? false)
    }

    // MARK: - Rendering against a live library

    private func summary(_ id: String) -> NativeShellViewModel.PlaylistSummary {
        NativeShellViewModel.PlaylistSummary(id: id, title: "Title \(id)", thumbnailURL: nil)
    }

    /// A folder holding an id the library no longer returns must render short,
    /// not show a ghost row.
    func testContentsSkipPlaylistsMissingFromTheLibrary() {
        let f = make("A", with: "PL1")
        store.add(playlistId: "PL-gone", to: f)
        let contents = store.contents(of: f, in: [summary("PL1")])
        XCTAssertEqual(contents.map(\.id), ["PL1"])
    }

    /// ...but the id has to survive in storage, or a playlist that merely failed
    /// to load this launch gets silently unfiled forever.
    func testAMissingPlaylistIsNotDroppedFromStorage() {
        let f = make("A", with: "PL-gone")
        _ = store.contents(of: f, in: [summary("PL1")])
        XCTAssertEqual(store.folder(id: f)?.playlistIds, ["PL-gone"])
    }

    func testContentsFollowTheFolderOrderNotTheLibraryOrder() {
        let f = make("A", with: "PL2")
        store.add(playlistId: "PL1", to: f)
        let contents = store.contents(of: f, in: [summary("PL1"), summary("PL2")])
        XCTAssertEqual(contents.map(\.id), ["PL2", "PL1"])
    }

    func testLoosePlaylistsAreTheLibraryMinusEverythingFiled() {
        let f = make("A", with: "PL2")
        store.add(playlistId: "PL4", to: f)
        let loose = store.loose(from: [summary("PL1"), summary("PL2"),
                                      summary("PL3"), summary("PL4")])
        XCTAssertEqual(loose.map(\.id), ["PL1", "PL3"], "order of the input is preserved")
    }

    func testEverythingIsLooseWhenThereAreNoFolders() {
        let loose = store.loose(from: [summary("PL1"), summary("PL2")])
        XCTAssertEqual(loose.count, 2)
    }

    // MARK: - Persistence

    func testFoldersSurviveAReload() {
        let f = make("Akşam", with: "PL1")
        store.setCollapsed(folderId: f, true)

        let reloaded = PlaylistFolderStore(defaults: defaults)
        XCTAssertEqual(reloaded.folders.count, 1)
        XCTAssertEqual(reloaded.folders.first?.name, "Akşam")
        XCTAssertEqual(reloaded.folders.first?.playlistIds, ["PL1"])
        XCTAssertTrue(reloaded.folders.first?.collapsed ?? false)
    }

    /// Bad stored data must degrade to "no folders", not crash the sidebar.
    func testCorruptStoredDataLoadsAsEmpty() {
        defaults.set("not json at all", forKey: PlaylistFolderStore.storageKey)
        let reloaded = PlaylistFolderStore(defaults: defaults)
        XCTAssertTrue(reloaded.folders.isEmpty)
    }

    func testNothingStoredLoadsAsEmpty() {
        XCTAssertTrue(PlaylistFolderStore(defaults: defaults).folders.isEmpty)
    }
}
