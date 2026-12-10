import XCTest
import CheckmateCore
import CheckmateApplication
import CheckmateDomain
import CheckmateSupport

final class PuzzlePackStoreTests:XCTestCase {
    private var tempDir:URL!
    private var packsDir:URL!

    override func setUpWithError()throws {
        tempDir=FileManager.default.temporaryDirectory.appendingPathComponent("checkmate-pack-tests-\(UUID().uuidString)",isDirectory:true)
        packsDir=tempDir.appendingPathComponent("Packs",isDirectory:true)
        try FileManager.default.createDirectory(at:tempDir,withIntermediateDirectories:true)
    }

    override func tearDownWithError()throws {
        if let tempDir {try? FileManager.default.removeItem(at:tempDir)}
    }

    /// Creates a minimal, 100% synthetic, copyright-clean SQLite puzzle database matching Checkmate's schema.
    private func makeSyntheticDatabase(at url:URL,titlePrefix:String="Synthetic")throws {
        let db=try SQLiteDatabase(url:url,readOnly:false)
        defer {db.close()}
        try db.execute("""
            CREATE TABLE puzzles (
                id INTEGER PRIMARY KEY,
                chapter_key TEXT NOT NULL,
                chapter_title TEXT NOT NULL,
                subsection TEXT NOT NULL,
                goal TEXT NOT NULL,
                side_to_move TEXT NOT NULL,
                fen TEXT NOT NULL,
                start_fen TEXT,
                verified INTEGER NOT NULL DEFAULT 1,
                status TEXT NOT NULL DEFAULT 'verified',
                key_moves_json TEXT NOT NULL,
                moves_json TEXT NOT NULL,
                opening_moves_json TEXT NOT NULL,
                continuation_moves_json TEXT NOT NULL,
                solution_tree_json TEXT,
                eval_symbol TEXT,
                variations_raw TEXT,
                meta_author TEXT,
                meta_eco TEXT,
                meta_white TEXT,
                meta_black TEXT,
                meta_event TEXT
            );
        """)
        let treeJSON="\"Qa8#\""
        try db.run(
            """
            INSERT INTO puzzles (id, chapter_key, chapter_title, subsection, goal, side_to_move, fen, start_fen, verified, status, key_moves_json, moves_json, opening_moves_json, continuation_moves_json, solution_tree_json)
            VALUES (?, ?, ?, ?, ?, ?, ?, NULL, 1, 'verified', ?, ?, '[]', '[]', ?);
            """,
            bindings:[
                .integer(1),
                .text("mate_in_1"),
                .text("\(titlePrefix) Mate in 1"),
                .text("Back Rank"),
                .text("mate_in_1"),
                .text("w"),
                .text("6k1/5ppp/8/8/8/8/5PPP/Q5K1 w - - 0 1"),
                .text("[\"Qa8#\"]"),
                .text("[\"Qa8#\"]"),
                .text(treeJSON)
            ]
        )
        try db.run(
            """
            INSERT INTO puzzles (id, chapter_key, chapter_title, subsection, goal, side_to_move, fen, start_fen, verified, status, key_moves_json, moves_json, opening_moves_json, continuation_moves_json, solution_tree_json, meta_white, meta_black, meta_eco)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, 1, 'verified', ?, ?, ?, ?, NULL, 'White', 'Black', 'C20');
            """,
            bindings:[
                .integer(2),
                .text("miniature_games"),
                .text("Miniatures"),
                .text("f7 Target"),
                .text("miniature_game"),
                .text("w"),
                .text("r1bqkbnr/pppp1ppp/2n5/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4"),
                .text("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"),
                .text("[\"Qxf7#\"]"),
                .text("[\"Qxf7#\"]"),
                .text("[\"e4\",\"e5\",\"Qh5\",\"Nc6\",\"Bc4\"]"),
                .text("[\"Qxf7#\"]")
            ]
        )
        try db.run(
            """
            INSERT INTO puzzles (id, chapter_key, chapter_title, subsection, goal, side_to_move, fen, start_fen, verified, status, key_moves_json, moves_json, opening_moves_json, continuation_moves_json, solution_tree_json)
            VALUES (?, ?, ?, ?, ?, ?, ?, NULL, 1, 'verified', '[]', '[]', '[]', '[]', NULL);
            """,
            bindings:[
                .integer(3),
                .text("simple_endgames"),
                .text("Simple Endgames"),
                .text("King and Pawn"),
                .text("win"),
                .text("w"),
                .text("4k3/8/4K3/4P3/8/8/8/8 w - - 0 1")
            ]
        )
    }

    func testImportStandaloneSQLiteAndResolveDefaultURL()throws {
        let source=tempDir.appendingPathComponent("tactics_starter_pack.sqlite")
        try makeSyntheticDatabase(at:source)

        let store=PuzzlePackStore(directory:packsDir)
        XCTAssertTrue(store.installedPacks().isEmpty)
        XCTAssertNil(store.activeDatabaseURL())

        let installed=try store.importPack(from:source)
        XCTAssertEqual(installed.title,"Tactics Starter Pack")
        XCTAssertEqual(installed.puzzleCount,3)
        XCTAssertEqual(installed.sourceFormat,"sqlite")
        XCTAssertEqual(installed.chapterCounts["mate_in_1"],1)
        XCTAssertEqual(installed.chapterCounts["miniature_games"],1)
        XCTAssertEqual(installed.chapterCounts["simple_endgames"],1)

        // Persists across fresh store instances and resolves before bundled fallback.
        let reloaded=PuzzlePackStore(directory:packsDir)
        XCTAssertEqual(reloaded.installedPacks().count,1)
        XCTAssertEqual(reloaded.selectedPackID,installed.id)
        let activeURL=try XCTUnwrap(PolgarRepository.resolveDefaultURL(packsDirectory:packsDir))
        XCTAssertEqual(activeURL.standardizedFileURL,reloaded.databaseURL(for:installed).standardizedFileURL)

        let repo=try PolgarRepository(packsDirectory:packsDir)
        XCTAssertEqual(try repo.totalCount(),3)
        XCTAssertEqual(try repo.puzzle(id:1)?.fen,"6k1/5ppp/8/8/8/8/5PPP/Q5K1 w - - 0 1")
    }

    func testImportCheckmatePackBundleAndZipArchiveWithManifest()throws {
        // 1. Directory bundle `.checkmatepack`
        let bundleDir=tempDir.appendingPathComponent("Starter.checkmatepack",isDirectory:true)
        try FileManager.default.createDirectory(at:bundleDir,withIntermediateDirectories:true)
        let dbURL=bundleDir.appendingPathComponent("puzzles.sqlite")
        try makeSyntheticDatabase(at:dbURL)
        let digest=try PuzzlePackStore.sha256Hex(of:dbURL)
        let manifest=PuzzlePackManifest(id:"starter-bundle",title:"Starter Bundle",subtitle:"Demo",author:"Test",version:"1.0",puzzleCount:3,databaseFile:"puzzles.sqlite",sha256:digest)
        try JSONEncoder().encode(manifest).write(to:bundleDir.appendingPathComponent("manifest.json"))

        let store=PuzzlePackStore(directory:packsDir)
        let installed=try store.importPack(from:bundleDir)
        XCTAssertEqual(installed.id,"starter-bundle")
        XCTAssertEqual(installed.title,"Starter Bundle")
        XCTAssertEqual(installed.sourceFormat,"checkmatepack")
        XCTAssertEqual(installed.puzzleCount,3)

        // 2. Zip archive `.checkmatepack`
        let archiveURL=tempDir.appendingPathComponent("Zipped.checkmatepack")
        let zip=Process()
        zip.executableURL=URL(fileURLWithPath:"/usr/bin/ditto")
        zip.arguments=["-ck","--keepParent",bundleDir.path,archiveURL.path]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus,0)

        let zippedInstalled=try store.importPack(from:archiveURL)
        XCTAssertEqual(zippedInstalled.id,"starter-bundle")
        XCTAssertEqual(zippedInstalled.puzzleCount,3)
    }

    func testRejectsInvalidFilesMissingSchemaAndBadChecksum()throws {
        let store=PuzzlePackStore(directory:packsDir)

        // 1. Plain text disguised as .sqlite
        let fakeSQLite=tempDir.appendingPathComponent("not-a-db.sqlite")
        try Data("hello world".utf8).write(to:fakeSQLite)
        XCTAssertThrowsError(try store.importPack(from:fakeSQLite))

        // 2. Valid SQLite but missing `puzzles` table
        let wrongSchema=tempDir.appendingPathComponent("wrong_schema.sqlite")
        let db=try SQLiteDatabase(url:wrongSchema,readOnly:false)
        try db.execute("CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT);")
        db.close()
        XCTAssertThrowsError(try store.importPack(from:wrongSchema))

        // 3. Mismatched checksum in manifest
        let badBundle=tempDir.appendingPathComponent("Corrupt.checkmatepack",isDirectory:true)
        try FileManager.default.createDirectory(at:badBundle,withIntermediateDirectories:true)
        try makeSyntheticDatabase(at:badBundle.appendingPathComponent("puzzles.sqlite"))
        let badManifest=PuzzlePackManifest(id:"bad",title:"Bad Pack",databaseFile:"puzzles.sqlite",sha256:String(repeating:"0",count:64))
        try JSONEncoder().encode(badManifest).write(to:badBundle.appendingPathComponent("manifest.json"))
        XCTAssertThrowsError(try store.importPack(from:badBundle))

        // Nothing invalid should ever enter Packs/
        XCTAssertTrue(store.installedPacks().isEmpty)
    }

    func testSelectAndRemoveInstalledPacks()throws {
        let first=tempDir.appendingPathComponent("pack_one.sqlite")
        let second=tempDir.appendingPathComponent("pack_two.sqlite")
        try makeSyntheticDatabase(at:first,titlePrefix:"First")
        try makeSyntheticDatabase(at:second,titlePrefix:"Second")

        let store=PuzzlePackStore(directory:packsDir)
        let p1=try store.importPack(from:first)
        let p2=try store.importPack(from:second)
        XCTAssertEqual(store.installedPacks().count,2)
        XCTAssertEqual(store.selectedPackID,p2.id)

        try store.selectPack(id:p1.id)
        XCTAssertEqual(store.selectedPackID,p1.id)

        try store.removePack(id:p1.id)
        XCTAssertEqual(store.installedPacks().count,1)
        XCTAssertEqual(store.selectedPackID,p2.id)

        try store.removePack(id:p2.id)
        XCTAssertTrue(store.installedPacks().isEmpty)
        XCTAssertNil(store.activeDatabaseURL())
    }
}
