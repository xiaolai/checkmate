import AppKit
import CheckmateTestSupport
import XCTest
@testable import CheckmateNative
import CheckmateCore
@testable import CheckmateDomain
@testable import CheckmateApplication

@MainActor final class DiscoveryNativeTests:XCTestCase {
    private var directory:URL!

    override func setUpWithError()throws {
        directory=try isolateDataDirectory()
    }

    func testP0_1_DiscoveryEntryExitAndReviewIsolationAndProfileSync()throws {
        let model=try NativeModel()
        defer {model.shutdown()}

        // Command Palette exposes Discovery Board and opens Discovery mode cleanly.
        let paletteItem=model.palette.allItems.first(where:{$0.destination == .discovery})
        XCTAssertNotNil(paletteItem,"Command Palette must include Discovery Board entry")
        if let item=paletteItem {
            model.palette.execute(item)
        }
        XCTAssertTrue(model.discoveryActive)

        // Selecting a Place exits Discovery cleanly.
        model.selectPlace(.course)
        XCTAssertFalse(model.discoveryActive)

        // Course Place entry opens Discovery cleanly.
        model.coursePlace.onOpenDiscovery?()
        XCTAssertTrue(model.discoveryActive)

        // ControlBar prioritizes Review over Discovery even if discoveryActive were stale.
        let doc=try PGNImporter.parse(Data("1. e4 e5 *".utf8))[0]
        model.openReview(doc)
        XCTAssertFalse(model.discoveryActive,"Opening Review must exit Discovery")
        let barInReview=ControlBarModel.make(
            session:model.session,
            learning:model.learning,
            review:model.review,
            training:model.training,
            network:model.network,
            voice:.off(unavailable:nil),
            discovery:model.discovery,
            discoveryActive:true
        )
        XCTAssertTrue(barInReview.centre.contains(where:{$0.action == .reviewPrevious}),"Review ControlBar must take precedence over Discovery")

        // Profile switch reloads Discovery mastery for the new profile instead of leaking previous profile state.
        model.openDiscovery(world:.w3)
        XCTAssertEqual(model.discovery.mastery.currentWorld,.w3)
        model.createProfile(name:"Kid Tester",avatar:.owl,mode:.kid)
        XCTAssertEqual(model.discovery.mastery.currentWorld,.w0,"New profile must start Discovery at W0, not inherit previous profile's W3")
    }

    func testP0_2_SynchronousSourceSelectionAndDragOntoFriendlyTriggersFriendlyOccupied()async {
        let controller=DiscoverySessionController(opponent:DiscoveryMoveSelector())
        controller.jumpToWorld(.w1,customBoard:["a1":"wr","c1":"wb","f8":"bb"])

        // Synchronous source selection sets selectedSquare immediately (required for BoardView.mouseDragged).
        XCTAssertTrue(controller.selectSourceSquare("a1"))
        XCTAssertEqual(controller.selectedSquare,"a1")

        // Dragging onto friendly piece routes through handleDrop -> .friendlyOccupied (never silent switch).
        var bouncedFrom:String?=nil
        controller.onIllegalBounce={from,_,_ in bouncedFrom=from}
        await controller.handleDrop(from:"a1",to:"c1")
        XCTAssertEqual(bouncedFrom,"a1")
        XCTAssertEqual(controller.blockerHighlightSquare,"c1")
        XCTAssertEqual(controller.illegalBounceSquare,"a1")
    }

    func testP0_1R2_OpenDiscoveryNormalizesNetworkAndLessonAndGuestJoinExitsDiscovery()throws {
        let model=try NativeModel()
        defer {model.shutdown()}

        // 1) Opening Discovery from .lesson must cleanly leave .lesson into .practice.
        model.lesson(0)
        XCTAssertEqual(model.session.mode,.lesson)
        model.openDiscovery()
        XCTAssertTrue(model.discoveryActive)
        XCTAssertEqual(model.session.mode,.practice,"openDiscovery from .lesson must transition out of .lesson")
        XCTAssertEqual(model.session.activity,.at(.practice))

        // 2) Opening Discovery from .network lobby must cleanly leave .network into .practice.
        model.playOnNetwork()
        XCTAssertEqual(model.session.mode,.network)
        model.openDiscovery()
        XCTAssertTrue(model.discoveryActive)
        XCTAssertEqual(model.session.mode,.practice,"openDiscovery from .network lobby must transition out of .network")

        // 3) Guest join (participation role != nil) must immediately exit Discovery so network games are never hijacked.
        model.fairness.participation.begin(.player)
        XCTAssertFalse(model.discoveryActive,"Starting a network game must unconditionally exit Discovery")
        model.fairness.participation.end()
    }

    func testP1_1R2_DiscoveryMenuValidationShortcutCopyVoiceAndOrientationIsolation()throws {
        let model=try NativeModel()
        defer {model.shutdown()}
        let window=GameWindow(model:model)

        // Set up a background Practice game playing Black with moves so canResign, shownRecord, and blackAtBottom would otherwise be active.
        model.session.newGame(side:"b")
        try model.session.rules.move(uci:"e2e4")
        model.session.emit(save:false)
        XCTAssertTrue(model.session.canResign)

        model.openDiscovery(world:.w0)
        window.refresh()

        // Orientation stays White-at-bottom in Discovery regardless of hidden Practice side.
        XCTAssertFalse(window.board.blackAtBottom,"Discovery must not inherit hidden Practice Black orientation")

        // Copy FEN/PGN & Voice Coach are disabled in Discovery.
        XCTAssertNil(model.shownRecord,"Discovery must not leak hidden Practice FEN/PGN")
        XCTAssertFalse(model.voiceMayConnect,"Practice Voice Coach must not connect during Discovery")

        // Menu validation disables Resign, Type a Move (⌘L), Hint (⇧⌘H), and Lesson Play/Pause.
        let resignItem=NSMenuItem(title:"Resign",action:#selector(GameWindow.resign),keyEquivalent:"")
        let typeMoveItem=NSMenuItem(title:"Type a Move",action:#selector(GameWindow.typeMove),keyEquivalent:"l")
        let hintItem=NSMenuItem(title:"Hint",action:#selector(GameWindow.barHint),keyEquivalent:"h")
        let lessonPlayItem=NSMenuItem(title:"Play",action:#selector(GameWindow.lessonPlayPause),keyEquivalent:"p")
        let newGameItem=NSMenuItem(title:"New Game",action:#selector(GameWindow.newGame),keyEquivalent:"n")
        XCTAssertFalse(window.validateMenuItem(resignItem),"Resign must be disabled in Discovery")
        XCTAssertFalse(window.validateMenuItem(typeMoveItem),"Type a Move (⌘L) must be disabled in Discovery")
        XCTAssertFalse(window.validateMenuItem(hintItem),"Hint (⇧⌘H) must be disabled in Discovery")
        XCTAssertFalse(window.validateMenuItem(lessonPlayItem),"Lesson playback must be disabled in Discovery")
        XCTAssertTrue(window.validateMenuItem(newGameItem),"New Game (reset) must be enabled in Discovery when idle")

        // Background showError / showBoardCue must not overwrite Discovery's active caption.
        let beforeCaption=window.board.wrongMoveCaption?.text
        window.showError(CheckmateError.invalid("Background practice warning"))
        XCTAssertEqual(window.board.wrongMoveCaption?.text,beforeCaption,"Background cues must not overwrite Discovery captions")
    }
}
