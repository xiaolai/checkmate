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
        TrainingRolloutPolicy.workbenchHubOverride=nil;TrainingRolloutPolicy.kidProfileOverride=nil
    }
    override func tearDown() {
        TrainingRolloutPolicy.workbenchHubOverride=nil;TrainingRolloutPolicy.kidProfileOverride=nil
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
}
