import AppKit
import XCTest
import CheckmateCore
import CheckmateTestSupport
@testable import CheckmateNative

@MainActor final class HoldSpacePeekTests:XCTestCase {
    override func setUpWithError()throws {try isolateDataDirectory()}

    private func space(_ type:NSEvent.EventType,at time:TimeInterval)->NSEvent {
        NSEvent.keyEvent(with:type,location:.zero,modifierFlags:[],timestamp:time,windowNumber:0,
                         context:nil,characters:" ",charactersIgnoringModifiers:" ",isARepeat:false,keyCode:49)!
    }

    func testTapAndHoldDriveDifferentLessonActions()throws {
        let model=try NativeModel(),window=GameWindow(model:model)
        defer {window.window?.delegate=nil;model.shutdown()}
        model.lesson(0);model.learning.pause();window.refresh()
        let board=window.board
        XCTAssertEqual(BoardView.peekHoldThreshold,0.2)
        board.keyDown(with:space(.keyDown,at:1))
        board.keyUp(with:space(.keyUp,at:1.199))
        XCTAssertTrue(model.learning.playing)
        board.keyDown(with:space(.keyDown,at:2))
        board.keyUp(with:space(.keyUp,at:2.201))
        XCTAssertFalse(model.learning.playing)
        XCTAssertEqual(model.lessonPeek.telemetry.peeksPerSession,1)
        XCTAssertFalse(model.lessonPeek.snapshot.isActive)
    }

    private final class LineEngine:TestEngineService {
        func analyze(fen:String,skill:Int,budget:Int,multiPv:Int)async throws -> EngineAnalysis {
            EngineAnalysis(lines:[AnalysisLine(depth:4,multiPv:1,score:.init(kind:"cp",value:0),
                                               pv:["e1f2","e8f8"],san:[])])
        }
    }

    func testOptionAndSpaceShowAccessibleLayersAndReleaseTheExactPosition()async throws {
        let model=try NativeModel(),window=GameWindow(model:model)
        defer {window.window?.delegate=nil;model.shutdown()}
        let board=window.board
        model.session.engine=LineEngine()
        try model.session.rules.load("4r1k1/8/8/8/8/8/8/R3K3 w - - 17 42")
        let fen=try model.session.rules.currentFEN(),pieces=model.session.rules.board
        window.refresh()
        func option(_ modifiers:NSEvent.ModifierFlags)->NSEvent {
            NSEvent.keyEvent(with:.flagsChanged,location:.zero,modifierFlags:modifiers,timestamp:3,windowNumber:0,
                             context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:58)!
        }
        for reduceMotion in [false,true] {
            board.automationReduceMotion=reduceMotion
            if reduceMotion {board.flagsChanged(with:option(.option))}
            else {board.keyDown(with:space(.keyDown,at:1))}
            try await poll("Peek on the displayed board",tries:200,every:.milliseconds(5)) {
                !board.peekGhostPieces.isEmpty
            }
            XCTAssertEqual(model.session.peekSnapshot.baseFEN,fen)
            XCTAssertEqual(board.peekThreats,["e1"])
            XCTAssertEqual(board.peekGhostPieces.first?.piece,"wk")
            XCTAssertTrue(board.rotorSquares(.peek).contains("e1"))
            XCTAssertTrue(board.rotorSquares(.peek).contains("f2"))
            XCTAssertEqual(board.position,pieces)
            if reduceMotion {XCTAssertFalse(board.breathing);board.flagsChanged(with:option([]))}
            else {
                board.flagsChanged(with:option(.option))
                board.keyUp(with:space(.keyUp,at:1.4))
                XCTAssertTrue(model.session.peekSnapshot.isActive)
                board.flagsChanged(with:option([]))
            }
            XCTAssertFalse(model.session.peekSnapshot.isActive)
            XCTAssertTrue(board.peekGhostPieces.isEmpty)
            XCTAssertTrue(board.rotorSquares(.peek).isEmpty)
            XCTAssertEqual(try model.session.rules.currentFEN(),fen)
            XCTAssertEqual(board.position,pieces)
        }
        board.onDoubleTapBoard?()
        XCTAssertEqual(board.wrongMoveCaption?.text,"Your king is in check from e8.")
        model.fairness.participation.begin(.player)
        board.flagsChanged(with:option(.option))
        XCTAssertFalse(model.session.peekSnapshot.isActive)
        XCTAssertTrue(board.peekArrows.isEmpty)
    }
}
