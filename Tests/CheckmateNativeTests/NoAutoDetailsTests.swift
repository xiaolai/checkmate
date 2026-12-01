import XCTest
import CheckmateCore
@testable import CheckmateNative

@MainActor final class NoAutoDetailsTests:XCTestCase {
    override func setUpWithError()throws {try isolateDataDirectory()}

    func testOnlyTheUserToggleChangesDetails()async throws {
        let model=try NativeModel()
        model.session.state.window.right=false
        let window=GameWindow(model:model)
        defer {window.window?.delegate=nil;model.shutdown()}
        func checkClosed(file:StaticString=#filePath,line:UInt=#line)async throws {
            // Drain Combine deliveries and the window's coalesced refresh before observing the drawer.
            try await Task.sleep(for:.milliseconds(50))
            XCTAssertFalse(window.desiredRight,file:file,line:line)
            XCTAssertFalse(model.session.state.window.right,file:file,line:line)
        }
        model.lesson(0);try await checkClosed()
        model.practice()
        model.session.report("Move unavailable.")
        try await checkClosed()
        XCTAssertEqual(window.board.wrongMoveCaption?.text,"Move unavailable.")
        model.puzzles();model.learning.openPuzzle(id:"extra-1")
        model.learning.click("f3");model.learning.click("h4")
        XCTAssertFalse(model.learning.feedback.isEmpty)
        try await checkClosed()
        XCTAssertNotNil(window.board.wrongMoveCaption)
        model.practice();model.voice.receive(["type":"session.updated"])
        XCTAssertEqual(model.voice.connection,.ready)
        try await checkClosed()
        model.voice.receive(["type":"error","error":["code":"session_expired"]])
        guard case .failed=model.voice.connection else{return XCTFail("Expected a voice connection failure")}
        try await checkClosed()
        XCTAssertNotNil(window.board.wrongMoveCaption)
        model.voice.disconnect()
        model.playOnNetwork()
        XCTAssertEqual(model.session.activity,.at(.network))
        try await checkClosed()
        window.toggleInspector(nil)
        XCTAssertTrue(window.desiredRight)
        model.lesson(0)
        try await Task.sleep(for:.milliseconds(50))
        XCTAssertTrue(window.desiredRight)
        window.toggleInspector(nil)
        try await checkClosed()
    }
}
