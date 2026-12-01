import CheckmateApplication
import CheckmateDomain
import CheckmateRules
import CheckmateTestSupport
import XCTest

@MainActor final class PeekControllerTests: XCTestCase {
    private func assertShortSentence(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThan(CopyGuide.wordCount(text), 0, file: file, line: line)
        XCTAssertTrue(CopyGuide.isShortFeedback(text), text, file: file, line: line)
        XCTAssertTrue(CopyDenylist.isClean(text), text, file: file, line: line)
        XCTAssertTrue(text.hasSuffix("."), text, file: file, line: line)
    }

    func testImmediateGlowUsesLearnerSideAndFitsOneFrame() throws {
        let peek = PeekController(fairness: FairnessPolicy())
        let engine = GatedCountingEngine()
        // White's rook on a1 is loose, its knight on c3 is defended by b2, and its king is in check.
        let fen = "r3r1k1/8/8/8/1b6/2N5/1P6/R3K3 w - - 17 42"
        let expected = [
            PeekThreat(attackerSquare: "a8", targetSquare: "a1", severity: .hanging),
            PeekThreat(attackerSquare: "b4", targetSquare: "c3", severity: .tactical),
            PeekThreat(attackerSquare: "e8", targetSquare: "e1", severity: .check)
        ]
        let runtimes = JavaScriptCoreChessRuntime.instancesCreated
        let clock = ContinuousClock()
        let elapsed = try clock.measure { try peek.beginPeek(fen: fen, learnerSide: "w", engine: engine) }
        XCTAssertLessThan(elapsed, .milliseconds(16))
        XCTAssertEqual(peek.snapshot.threats, expected)
        XCTAssertTrue(peek.snapshot.ghostLine.isEmpty)
        XCTAssertEqual(JavaScriptCoreChessRuntime.instancesCreated, runtimes)
        XCTAssertEqual(engine.calls, 0)
        assertShortSentence(peek.doubleTapExplanation())
        peek.endPeek()
        XCTAssertEqual(peek.snapshot, PeekSnapshot(baseFEN: fen))

        try peek.beginPeek(fen: fen, learnerSide: "b")
        XCTAssertEqual(peek.snapshot.threats, [.init(attackerSquare: "a1", targetSquare: "a8", severity: .tactical)])
    }

    func testAuthoredMovesTakePrecedenceAndUseLegalSAN() async throws {
        let peek = PeekController(fairness: FairnessPolicy())
        let engine = GatedCountingEngine()
        let fen = "r3k2r/8/8/3pP3/8/8/8/R3K2R w KQkq d6 0 28"
        try peek.beginPeek(fen: fen, learnerSide: "w", authoredLine: ["e5d6", "O-O", "O-O-O", "a8b8"], engine: engine)
        try await poll("authored line", tries: 100, every: .milliseconds(5)) { !peek.snapshot.ghostLine.isEmpty }
        XCTAssertEqual(peek.snapshot.ghostLine, [
            .init(piece: "p", from: "e5", to: "d6", san: "exd6"),
            .init(piece: "k", from: "e8", to: "g8", san: "O-O"),
            .init(piece: "k", from: "e1", to: "c1", san: "O-O-O")
        ])
        XCTAssertEqual(engine.calls, 0)
        assertShortSentence(peek.snapshot.summarySentence)
        peek.endPeek()
        XCTAssertEqual(peek.snapshot, PeekSnapshot(baseFEN: fen))
    }

    func testEnginePrincipalVariationAndBestMoveOnlyReply() async throws {
        let fen = NetworkStart.standard
        let engine = ContinuationEngine()
        let peek = PeekController(fairness: FairnessPolicy())
        try peek.beginPeek(fen: fen, learnerSide: "w", engine: engine)
        try await poll("engine request", tries: 100, every: .milliseconds(5)) { engine.continuations.count == 1 }
        let line = AnalysisLine(depth: 6, multiPv: 1, score: .init(kind: "cp", value: 20),
                                pv: ["e2e4", "c7c5", "g1f3", "d7d6"], san: [])
        engine.continuations[0].resume(returning: EngineAnalysis(lines: [line]))
        try await poll("engine line", tries: 100, every: .milliseconds(5)) { !peek.snapshot.ghostLine.isEmpty }
        XCTAssertEqual(peek.snapshot.ghostLine.map(\.san), ["e4", "c5", "Nf3"])
        assertShortSentence(peek.snapshot.summarySentence)
        peek.endPeek()

        try peek.beginPeek(fen: fen, learnerSide: "w", engine: engine)
        try await poll("first move", tries: 100, every: .milliseconds(5)) { engine.continuations.count == 2 }
        engine.finish(at: 1, "e2e4")
        try await poll("reply", tries: 100, every: .milliseconds(5)) { engine.continuations.count == 3 }
        engine.finish(at: 2, "c7c5")
        try await poll("two plies", tries: 100, every: .milliseconds(5)) { !peek.snapshot.ghostLine.isEmpty }
        XCTAssertEqual(peek.snapshot.ghostLine.map(\.san), ["e4", "c5"])
    }

    func testReleasedAndRevokedSearchesCannotPublishLateResults() async throws {
        let policy = FairnessPolicy()
        let peek = PeekController(fairness: policy)
        let engine = ContinuationEngine()
        let fen = NetworkStart.standard
        for role in [nil, NetworkParticipation.Role.player, .spectator] {
            let index = engine.continuations.count
            try peek.beginPeek(fen: fen, learnerSide: "w", engine: engine)
            try await poll("held search", tries: 100, every: .milliseconds(5)) { engine.continuations.count > index }
            if let role {
                policy.participation.begin(role)
                XCTAssertThrowsError(try policy.requireEngineHelp())
                XCTAssertThrowsError(try peek.beginPeek(fen: fen, learnerSide: "w", authoredLine: ["e4"]))
                policy.participation.end()
            } else {
                peek.endPeek()
            }
            XCTAssertEqual(peek.snapshot, PeekSnapshot(baseFEN: fen))
            try peek.beginPeek(fen: fen, learnerSide: "w", authoredLine: ["d4", "d5"])
            engine.finish(at: index, "e2e4")
            try await poll("replacement hold", tries: 100, every: .milliseconds(5)) { !peek.snapshot.ghostLine.isEmpty }
            await yields(10)
            XCTAssertEqual(engine.continuations.count, index + 1)
            XCTAssertEqual(peek.snapshot.ghostLine.map(\.san), ["d4", "d5"])
            peek.endPeek()
        }
    }
}
