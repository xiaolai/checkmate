import CheckmateApplication
import CheckmateContent
import CheckmateDomain
import CheckmatePhoneEngine
import CheckmateRules
import Combine
import Darwin
import XCTest
@testable import CheckmatePhoneBoard

private final class RedrawCount: @unchecked Sendable {
    var value = 0
}

final class PhonePlayableTests: XCTestCase {
    @MainActor
    func testImportedPracticeAcceptsALegalMoveAndRefusesAnIllegalOne() throws {
        let session = try GameSession(engine: nil)
        var imported = ApplicationState()
        let saved = try ChessRules()
        _ = try saved.move("d2", "d4")
        _ = try saved.move("d7", "d5")
        imported.practice.pgn = saved.pgn
        imported.practice.fen = saved.fen
        try session.installImportedState(imported)
        XCTAssertEqual(session.rules.history, ["d4", "d5"])
        XCTAssertEqual(session.rules.fen, saved.fen)

        let illegalTap = PhoneBoard.attempt(.tap(origin: "e2", destination: "e5"))
        let illegalDrag = PhoneBoard.attempt(.drag(origin: "e2", destination: "e5"))
        XCTAssertEqual(illegalTap, illegalDrag)
        let fen = session.rules.fen
        let history = session.rules.history
        XCTAssertThrowsError(try session.playPhone(illegalTap))
        XCTAssertEqual(session.rules.fen, fen)
        XCTAssertEqual(session.rules.history, history)

        let legalTap = PhoneBoard.attempt(.tap(origin: "g1", destination: "f3"))
        let legalDrag = PhoneBoard.attempt(.drag(origin: "g1", destination: "f3"))
        XCTAssertEqual(legalTap, legalDrag)
        try session.playPhone(legalDrag)
        XCTAssertEqual(session.rules.history, ["d4", "d5", "Nf3"])
    }

    @MainActor
    func testAShippedTapAndDragOfTheSameSquaresMatch() throws {
        let side: CGFloat = 44
        let e2 = CGPoint(x: 4 * side + side / 2, y: 6 * side + side / 2)
        let e4 = CGPoint(x: 4 * side + side / 2, y: 4 * side + side / 2)
        XCTAssertEqual(
            PracticeBoardModel.square(at: e2, side: side),
            "e2"
        )
        XCTAssertEqual(
            PracticeBoardModel.square(at: e4, side: side),
            "e4"
        )
        let tapAttempt = PhoneBoard.attempt(.tap(origin: "e2", destination: "e4"))
        let dragAttempt = PhoneBoard.attempt(.drag(origin: "e2", destination: "e4"))
        XCTAssertEqual(tapAttempt, dragAttempt)

        let tapped = PracticeBoardModel()
        tapped.load()
        tapped.play(start: e2, end: e2, side: side)
        XCTAssertEqual(tapped.selected, "e2")
        tapped.play(start: e4, end: e4, side: side)

        let dragged = PracticeBoardModel()
        dragged.load()
        XCTAssertNil(dragged.selected)
        dragged.play(start: e2, end: e4, side: side)

        let tapSession = try XCTUnwrap(tapped.session)
        let dragSession = try XCTUnwrap(dragged.session)
        XCTAssertEqual(tapSession.rules.history, ["e4"])
        XCTAssertEqual(dragSession.rules.history, tapSession.rules.history)
        XCTAssertEqual(dragSession.rules.fen, tapSession.rules.fen)
        XCTAssertEqual(dragged.pieces, tapped.pieces)
        XCTAssertEqual(dragged.pieces["e4"], "♙")
        XCTAssertNil(dragged.pieces["e2"])
        XCTAssertNil(tapped.selected)
        XCTAssertNil(dragged.selected)
    }

    @MainActor
    func testADragWithNoSelectionRedrawsTheShippedBoard() throws {
        let model = PracticeBoardModel()
        model.load()
        let session = try XCTUnwrap(model.session)
        XCTAssertNil(model.selected)
        XCTAssertEqual(model.pieces["e2"], "♙")
        let generation = model.drawGeneration
        let side: CGFloat = 44
        let e2 = CGPoint(x: 4 * side + side / 2, y: 6 * side + side / 2)
        let e4 = CGPoint(x: 4 * side + side / 2, y: 4 * side + side / 2)
        let redraws = RedrawCount()
        let ticket = model.objectWillChange.sink { _ in redraws.value += 1 }
        model.play(start: e2, end: e4, side: side)
        XCTAssertGreaterThan(redraws.value, 0)
        XCTAssertGreaterThan(model.drawGeneration, generation)
        XCTAssertEqual(session.rules.history, ["e4"])
        XCTAssertEqual(model.pieces["e4"], "♙")
        XCTAssertNil(model.pieces["e2"])
        XCTAssertNil(model.selected)
        _ = ticket
    }

    @MainActor
    func testThePhoneCoachStoresAGeminiKeyAndAnOpenAIKey() throws {
        let secrets = PhoneVoiceKeychain(storage: .memory)
        let defaults = UserDefaults(suiteName: "checkmate-phone-coach-keys")!
        defaults.removePersistentDomain(forName: "checkmate-phone-coach-keys")
        let editor = CoachKeyEditor(secrets: secrets, defaults: defaults)
        let gemini = "gemini-test-key-12345678"
        editor.geminiDraft = "  \(gemini)  "
        editor.save(.gemini)
        XCTAssertEqual(secrets.apiKey(for: .gemini), gemini)
        XCTAssertEqual(editor.geminiDraft, "")
        let hint = try XCTUnwrap(editor.geminiHint)
        XCTAssertNotEqual(hint, gemini)
        XCTAssertFalse(hint.contains("test-key-1234"))
        XCTAssertEqual(hint, VoiceCredentials.mask(gemini))

        editor.geminiDraft = "   "
        editor.save(.gemini)
        XCTAssertEqual(secrets.apiKey(for: .gemini), gemini)

        let openai = "sk-openai-test-key-87654321"
        editor.openaiDraft = openai
        editor.save(.openai)
        XCTAssertEqual(secrets.apiKey(for: .openai), openai)
        XCTAssertNotEqual(editor.openaiHint, openai)

        editor.mode = .openai
        XCTAssertEqual(defaults.string(forKey: PhoneVoiceKeychain.modeKey), "openai")
        editor.clear(.gemini)
        XCTAssertNil(secrets.apiKey(for: .gemini))
        XCTAssertEqual(secrets.apiKey(for: .openai), openai)
        XCTAssertNil(editor.geminiHint)
    }

    func testInProcessEngineSendsGoNodesOnABackgroundThread() throws {
        var root = URL(fileURLWithPath: #filePath)
        let marker = "Sources/CheckmateCore/Resources/nn-1a298aa575a0.nnue"
        while root.path != "/" && !FileManager.default.fileExists(atPath: root.appendingPathComponent(marker).path) {
            root.deleteLastPathComponent()
        }
        let network = root.appendingPathComponent(marker)
        XCTAssertTrue(FileManager.default.fileExists(atPath: network.path), network.path)
        let nodes = 3000
        let engine = try InProcessStockfish(networkFile: network)
        let children = engine.childCount
        XCTAssertNotEqual(engine.engineThread, 0)
        XCTAssertNotEqual(engine.engineThread, UInt64(UInt(bitPattern: pthread_self())))
        let fen = try ChessRules().fen
        let best = try engine.search(fen: fen, nodes: nodes)
        XCTAssertEqual(engine.childCount, children)
        XCTAssertTrue(engine.commands.contains("go nodes \(nodes)"))
        let rules = try ChessRules()
        XCTAssertNoThrow(try rules.move(uci: best))
    }
}
