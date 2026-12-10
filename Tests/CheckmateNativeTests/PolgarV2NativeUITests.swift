import XCTest
import AppKit
import SwiftUI
@testable import CheckmateNative
import CheckmateCore
import CheckmateTestSupport

/// Verifies Checkmate v2 Polgar Edition native UI invariants:
/// - Multi-profile creation & Kid/Expert mode switching (F-03)
/// - BoardView zero-reading overlays (stars, lava zones/rays, check threat rays, elastic illegal bounce + 0.4s legal track flash, blindfold mode) (F-04, F-15)
/// - High-Contrast E-Ink monochrome theme palette (F-30)
/// - AdventureMapView, PolgarTrainingHubView, ProfileSwitcherSheet, SkillDiagnosticsView, IconPromotionPickerView mounting & layout
/// - Square board geometry preserved with PolgarTrainingHubView inside TrainingLibraryView (G-UI-01).
/// - The workbench hub and kid profiles hidden from the primary UI unless enabled; training failures shown, not dropped.
@MainActor final class PolgarV2NativeUITests:XCTestCase {
    override func setUpWithError()throws {
        try isolateDataDirectory([:])
        TrainingRolloutPolicy.workbenchHubOverride=nil
        TrainingRolloutPolicy.kidProfileOverride=nil
        TrainingRolloutPolicy.hasInstalledPuzzlePack=false
        TrainingRolloutPolicy.kidModePreference=false
    }
    override func tearDown() {
        TrainingRolloutPolicy.workbenchHubOverride=nil
        TrainingRolloutPolicy.kidProfileOverride=nil
        TrainingRolloutPolicy.hasInstalledPuzzlePack=false
        TrainingRolloutPolicy.kidModePreference=false
        super.tearDown()
    }
    private struct Failure:Error {}
    /// The hub's height when laid out alone: zero when it shows nothing.
    private func hubHeight(_ model:NativeModel)->CGFloat {
        let host=NSHostingView(rootView:PolgarTrainingHubView(model:model,coordinator:model.polgarCoordinator))
        host.frame=NSRect(x:0,y:0,width:520,height:10);host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    func testTheWorkbenchHubAndKidProfilesAreHiddenUnlessEnabled()throws {
        XCTAssertFalse(TrainingRolloutPolicy.workbenchHubEnabled,"the workbench hub is off by default")
        XCTAssertFalse(TrainingRolloutPolicy.kidProfileEnabled,"kid profiles are off by default")
        XCTAssertFalse(ProfileSwitcherSheet.offeredModes.contains(.kid));XCTAssertTrue(ProfileSwitcherSheet.offeredModes.contains(.standard))
        let model=try NativeModel();defer {model.shutdown()}
        XCTAssertEqual(model.activeProfile.mode,.standard,"a new learner starts guided, not in the workbench")
        XCTAssertNotNil(model.profiles.first{$0.mode == .kid},"the kid profile stays saved and testable")
        XCTAssertFalse(ProfileSwitcherSheet.listed(model.profiles,active:model.activeProfile.id).contains{$0.mode == .kid},"the switcher does not list it")
        XCTAssertEqual(hubHeight(model),0,"the library shows no hub")
        let kid=try XCTUnwrap(model.profiles.first{$0.mode == .kid});model.switchProfile(id:kid.id)
        XCTAssertTrue(ProfileSwitcherSheet.listed(model.profiles,active:kid.id).contains{$0.id == kid.id},"an active hidden profile is still listed")
        XCTAssertEqual(hubHeight(model),0,"no kid surface while kid profiles are off")

        TrainingRolloutPolicy.kidProfileOverride=true
        XCTAssertTrue(ProfileSwitcherSheet.offeredModes.contains(.kid))
        XCTAssertGreaterThan(hubHeight(model),0,"the kid surface shows once enabled")
        let adult=try XCTUnwrap(model.profiles.first{$0.id == LearnerProfile.defaultAdultID});model.switchProfile(id:adult.id)
        XCTAssertEqual(hubHeight(model),0,"an adult still sees no workbench")
        TrainingRolloutPolicy.workbenchHubOverride=true
        XCTAssertGreaterThan(hubHeight(model),0,"the workbench shows once enabled")
    }

    func testATrainingFailureIsShownAndCanBeDismissed()throws {
        let model=try NativeModel();defer {model.shutdown()}
        let coordinator=model.polgarCoordinator
        XCTAssertNil(coordinator.lastError);XCTAssertEqual(hubHeight(model),0)
        XCTAssertFalse(coordinator.perform{throw Failure()})
        let message=try XCTUnwrap(coordinator.lastError,"a failed action is shown, not dropped")
        XCTAssertFalse(message.isEmpty);XCTAssertTrue(CopyDenylist.isClean(message),message)
        XCTAssertGreaterThan(hubHeight(model),0,"the banner shows even while the hub is hidden")
        coordinator.clearError();XCTAssertNil(coordinator.lastError);XCTAssertEqual(hubHeight(model),0)
        XCTAssertTrue(coordinator.perform{});XCTAssertNil(coordinator.lastError)

        // A session's failure reaches the coordinator's banner too: a drill whose position cannot be set up.
        let micro=try XCTUnwrap(coordinator.microDrills)
        let broken=MicroDrillDefinition(id:"broken",islandId:"broken",order:1,kind:.checkEscape,caption:"",fen:"not a position")
        micro.load(drill:broken,in:MicroDrillIsland(id:"broken",order:1,title:"",pieceCode:"wk",symbolName:"",themeColor:"",drills:[broken]))
        XCTAssertNotNil(micro.lastError);XCTAssertEqual(coordinator.lastError,micro.lastError)
        coordinator.clearError();XCTAssertNil(micro.lastError,"dismissing clears it where it came from")
    }

    func testProfileCreationSwitchingAndCoordinatorSync()throws {
        let model=try NativeModel();defer {model.shutdown()}
        XCTAssertGreaterThanOrEqual(model.profiles.count,2)

        let kid=try XCTUnwrap(model.profiles.first(where:{$0.mode == .kid}))
        model.switchProfile(id:kid.id)
        XCTAssertEqual(model.activeProfile.id,kid.id)
        XCTAssertEqual(model.polgarCoordinator.activeProfile.mode,.kid)
        XCTAssertEqual(model.polgarCoordinator.selectedTrack,.stage0Islands)

        model.createProfile(name:"Leo",avatar:.rocket,mode:.standard)
        XCTAssertEqual(model.activeProfile.name,"Leo")
        XCTAssertEqual(model.activeProfile.mode,.standard)
        XCTAssertEqual(model.polgarCoordinator.activeProfile.name,"Leo")
    }

    func testBoardViewZeroReadingOverlaysIllegalBounceAndBlindfold() {
        let board=BoardView(frame:NSRect(x:0,y:0,width:520,height:520))
        board.position=["a1":"wr","d8":"br","e1":"wk"]
        board.starSquares=["a7","g7"]
        board.lavaZones=["d1","d2","d3","d4","d5","d6","d7"]
        board.lavaRays=[("d8","d1")]
        board.checkThreatRays=[("d8","e1")]
        board.guardrailWarningSquare="a1"
        board.elasticIllegalBounceEnabled=true

        // Trigger illegal drop bounce -> immediately illuminates legal destination tracks!
        board.triggerIllegalBounce(from:"a1",droppedAt:NSPoint(x:220,y:220),legalDestinations:["a2","a3","a7","b1"])
        XCTAssertEqual(board.flashTrackSquares,["a2","a3","a7","b1"])

        // Render bitmap to verify zero AppKit drawing crashes across all themes including High Contrast ("eink").
        for theme in AppSettings.themes.keys.sorted() {
            board.theme=theme
            let rep=board.bitmapImageRepForCachingDisplay(in:board.bounds)
            XCTAssertNotNil(rep,"Theme \(theme) must render cleanly")
            if let rep {board.cacheDisplay(in:board.bounds,to:rep)}
        }

        // Blindfold mode suppresses move animation cleanly.
        board.blindfoldHideMotion=true
        let move=MoveRecord(color:"w",from:"a1",to:"a7",piece:"r",flags:"n",san:"Ra7",before:"",after:"3r4/R7/8/8/8/8/8/4K3 b - - 1 1",captured:nil,promotion:nil)
        board.animate(move,duration:0.3)
        XCTAssertFalse(board.moveAnimationActive,"Blindfold mode must hide piece movement animations")
    }

    func testHighContrastEInkThemeAndAllPolgarViewsMountCleanly()throws {
        XCTAssertNotNil(AppSettings.themes["eink"],"High-Contrast E-Ink theme must be registered")
        let lightEink=BoardPalette.theme("eink",dark:false)
        let darkEink=BoardPalette.theme("eink",dark:true)
        XCTAssertNotEqual(lightEink.lightSquare,darkEink.lightSquare)

        let model=try NativeModel();defer {model.shutdown()}
        let game=GameWindow(model:model);defer {game.window?.delegate=nil}
        model.trainingLibrary();game.refresh();game.window?.contentView?.layoutSubtreeIfNeeded()

        // Square board area invariant preserved even with PolgarTrainingHubView inside TrainingLibraryView!
        let boardSize=game.board.frame.size
        XCTAssertGreaterThan(boardSize.width,0)
        XCTAssertEqual(game.trainingLibraryView.frame.size,boardSize)
        XCTAssertFalse(game.trainingLibraryView.isHidden)

        // Mount ProfileSwitcherSheet, SkillDiagnosticsView, and IconPromotionPickerView cleanly.
        let hosts:[NSView]=[
            NSHostingView(rootView:ProfileSwitcherSheet(model:model)),
            NSHostingView(rootView:SkillDiagnosticsView(profile:model.activeProfile,diagnostics:model.polgarCoordinator.diagnostics,summary:model.polgarCoordinator.ladderSummary,onExportBundle:{},onImportBundle:{})),
            NSHostingView(rootView:IconPromotionPickerView(side:"w",onChoose:{_ in}))
        ]
        for view in hosts {
            view.frame=NSRect(x:0,y:0,width:520,height:480)
            view.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(view.bounds.width,0)
        }
    }

    private func makeSyntheticPackSQLite()throws -> URL {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent("checkmate-ui-pack-\(UUID().uuidString)",isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let url=dir.appendingPathComponent("starter_tactics.sqlite")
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
        try db.run(
            "INSERT INTO puzzles (id, chapter_key, chapter_title, subsection, goal, side_to_move, fen, start_fen, verified, status, key_moves_json, moves_json, opening_moves_json, continuation_moves_json, solution_tree_json) VALUES (1, 'mate_in_1', 'Mate in 1', 'Back Rank', 'mate_in_1', 'w', '6k1/5ppp/8/8/8/8/5PPP/Q5K1 w - - 0 1', NULL, 1, 'verified', '[\"Qa8#\"]', '[\"Qa8#\"]', '[]', '[]', '\"Qa8#\"');"
        )
        try db.run(
            "INSERT INTO puzzles (id, chapter_key, chapter_title, subsection, goal, side_to_move, fen, start_fen, verified, status, key_moves_json, moves_json, opening_moves_json, continuation_moves_json, solution_tree_json, meta_white, meta_black, meta_eco) VALUES (2, 'miniature_games', 'Miniatures', 'f7 Attack', 'miniature_game', 'w', 'r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4', 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1', 1, 'verified', '[\"Qxf7#\"]', '[\"Qxf7#\"]', '[\"e4\",\"e5\",\"Qh5\",\"Nc6\",\"Bc4\",\"Nf6\"]', '[\"Qxf7#\"]', NULL, 'White', 'Black', 'C20');"
        )
        try db.run(
            "INSERT INTO puzzles (id, chapter_key, chapter_title, subsection, goal, side_to_move, fen, start_fen, verified, status, key_moves_json, moves_json, opening_moves_json, continuation_moves_json, solution_tree_json) VALUES (3, 'simple_endgames', 'Simple Endgames', 'King and Pawn', 'win', 'w', '4k3/8/4K3/4P3/8/8/8/8 w - - 0 1', NULL, 1, 'verified', '[]', '[]', '[]', '[]', NULL);"
        )
        return url
    }

    func testKidModeToggleAndPackImportUnlockWithoutEnvVars()throws {
        let model=try NativeModel();defer {model.shutdown()}
        XCTAssertFalse(TrainingRolloutPolicy.kidProfileEnabled)
        XCTAssertFalse(TrainingRolloutPolicy.workbenchHubEnabled)

        // Toggle Kid Mode ON via persistent Settings store (zero env var required!)
        model.setKidModeEnabled(true)
        XCTAssertTrue(model.session.state.settings.kidModeEnabled)
        XCTAssertTrue(TrainingRolloutPolicy.kidProfileEnabled)
        XCTAssertEqual(model.activeProfile.mode,.kid)
        XCTAssertGreaterThan(hubHeight(model),0)

        // Toggle Kid Mode OFF switches back cleanly to Standard profile
        model.setKidModeEnabled(false)
        XCTAssertFalse(model.session.state.settings.kidModeEnabled)
        XCTAssertFalse(TrainingRolloutPolicy.kidProfileEnabled)
        XCTAssertEqual(model.activeProfile.mode,.standard)

        // Import valid puzzle pack -> automatically unlocks Workbench Hub without env var!
        let packURL=try makeSyntheticPackSQLite()
        defer {try? FileManager.default.removeItem(at:packURL.deletingLastPathComponent())}
        XCTAssertTrue(model.importPuzzlePack(from:packURL))
        XCTAssertEqual(model.installedPuzzlePacks.count,1)
        XCTAssertTrue(TrainingRolloutPolicy.workbenchHubEnabled)
        XCTAssertNotNil(model.polgarRepository)
        XCTAssertGreaterThan(hubHeight(model),0)

        // Removing the pack locks Workbench Hub again cleanly
        let packID=try XCTUnwrap(model.installedPuzzlePacks.first?.id)
        model.removePuzzlePack(id:packID)
        XCTAssertTrue(model.installedPuzzlePacks.isEmpty)
        XCTAssertFalse(TrainingRolloutPolicy.workbenchHubEnabled)
        XCTAssertNil(model.polgarRepository)
    }

    func testMicroDrillAndStage2To5RunnersBindInteractivelyToGameWindowBoard()async throws {
        let model=try NativeModel();defer {model.shutdown()}
        let game=GameWindow(model:model);defer {game.window?.delegate=nil}

        let packURL=try makeSyntheticPackSQLite()
        defer {try? FileManager.default.removeItem(at:packURL.deletingLastPathComponent())}
        XCTAssertTrue(model.importPuzzlePack(from:packURL))

        // 1. Milestone 1: MicroDrill on GameWindow.board with overlays and interactive play
        let micro=try XCTUnwrap(model.polgarCoordinator.microDrills)
        let firstIsland=try XCTUnwrap(micro.pack.islands.first)
        model.openMicroDrill(islandId:firstIsland.id)
        game.refresh()
        XCTAssertEqual(model.activeBoardTraining,.microDrill)
        XCTAssertFalse(game.board.isHidden)
        XCTAssertTrue(game.trainingLibraryView.isHidden)
        XCTAssertEqual(game.board.position,micro.board)
        XCTAssertEqual(game.board.starSquares,micro.remainingStars)
        XCTAssertTrue(game.board.elasticIllegalBounceEnabled)

        // Playing a legal move on GameWindow.board updates MicroDrillSession
        if let active=micro.activeSquare,let dest=micro.destinations(from:active).first {
            game.select(dest)
            XCTAssertGreaterThanOrEqual(micro.movesUsed,1)
        }

        // 2. Milestone 2A: 5334 Puzzle Drill on GameWindow.board (with hint + solve)
        let packs=try XCTUnwrap(model.polgarRepository?.packs(for:.mateIn1))
        let matePack=try XCTUnwrap(packs.first)
        model.openPuzzleDrill(pack:matePack,startWoodpecker:true)
        game.refresh()
        if case .puzzleDrill=model.activeBoardTraining {} else {XCTFail("Expected puzzleDrill mode")}
        XCTAssertFalse(game.board.isHidden)
        XCTAssertEqual(game.board.position["a1"],"wq")
        XCTAssertNotNil(model.polgarCoordinator.polgarDrill.woodpecker.activeCycle)

        // Request 2 hints -> highlights attacking piece square on GameWindow.board
        _ = model.polgarCoordinator.polgarDrill.requestHint()
        _ = model.polgarCoordinator.polgarDrill.requestHint()
        game.refresh()
        XCTAssertEqual(model.polgarCoordinator.polgarDrill.hintHighlightSquare,"a1")
        XCTAssertTrue(game.board.highlights.contains(where:{$0.sq == "a1" && $0.kind == "hint"}))

        // Play Qa8# on GameWindow.board
        game.select("a1")
        XCTAssertEqual(model.boardTrainingSelectedSquare,"a1")
        game.select("a8")
        try await Task.sleep(for:.milliseconds(150))
        game.refresh()
        if case .solved=model.polgarCoordinator.polgarDrill.status {} else {
            XCTFail("Expected Qa8# to solve mate-in-1 puzzle, got \(model.polgarCoordinator.polgarDrill.status)")
        }

        // 3. Milestone 2B: Miniature Guess-the-Move on GameWindow.board
        let group=try XCTUnwrap(model.polgarCoordinator.miniatureGuess.groups.first)
        model.openMiniatureGroup(group,autoplay:false)
        game.refresh()
        if case .miniature=model.activeBoardTraining {} else {XCTFail("Expected miniature mode")}
        XCTAssertEqual(model.polgarCoordinator.miniatureGuess.phase,.awaitingGuess)
        game.select("h5")
        game.select("f7")
        game.refresh()
        if case .guessed(let correct,_,_)=model.polgarCoordinator.miniatureGuess.phase {
            XCTAssertTrue(correct)
        } else {
            XCTFail("Expected guessed phase after Qxf7#")
        }

        // 4. Milestone 2C: Endgame Lab on GameWindow.board
        model.openEndgameLab(goal:.win)
        game.refresh()
        if case .endgame=model.activeBoardTraining {} else {XCTFail("Expected endgame mode")}
        XCTAssertFalse(game.board.isHidden)
        XCTAssertEqual(game.board.position["e5"],"wp")

        // 5. Milestone 2D: Opening Repertoire SRS on GameWindow.board
        try model.polgarCoordinator.openingSRS.seedStarterRepertoireIfEmpty()
        model.openOpeningDrill(nodeIndex:0)
        game.refresh()
        if case .opening=model.activeBoardTraining {} else {XCTFail("Expected opening mode")}
        XCTAssertFalse(game.board.isHidden)

        // 6. Milestone 2E: Sparring on GameWindow.board
        model.openSparring(elo:1100,timeControl:.untimed,learnerSide:"w")
        game.refresh()
        if case .sparring=model.activeBoardTraining {} else {XCTFail("Expected sparring mode")}
        XCTAssertFalse(game.board.isHidden)
        XCTAssertEqual(game.board.position["e2"],"wp")

        // Exit returns cleanly to hub with overlays cleared
        model.exitBoardTraining(returnToHub:true)
        game.refresh()
        XCTAssertNil(model.activeBoardTraining)
        XCTAssertFalse(game.board.elasticIllegalBounceEnabled)
        XCTAssertTrue(game.board.starSquares.isEmpty)
        XCTAssertFalse(game.trainingLibraryView.isHidden)
    }
}
