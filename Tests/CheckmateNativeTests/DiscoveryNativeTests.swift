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
}
