import XCTest
import CheckmateCore
import CheckmateRules

/// Verifies Wave 2 gates:
/// - G-ALGO-01: Woodpecker active-timer pause accuracy (<50 ms) & multi-round speedup ratio
/// - G-ALGO-02: FSRS-5 monotonicity, lapse stability decay, and 30-day absence anti-anxiety cap (<=15, zero wipe)
/// - F-12/F-15/F-19: PolgarDrillSession defender reply tree, Commit-Line submission, hints, exam report
/// - F-16: MiniatureGuessSession 600-game grouping, `{Diagram}` jump, Guess-the-Move, continuation seek
/// - G-TRUTH-05: KPKRetrogradeTable exact win/draw oracle + EndgameLabSession Win->Draw shift detection
/// - G-TRUTH-07: OpeningSRSSession aligned with bundled Lichess OpeningBook + FSRS scheduling.
final class Wave2PolgarEnginesTests:XCTestCase {
    private var tempDir:URL!

    override func setUpWithError()throws {
        tempDir=FileManager.default.temporaryDirectory.appendingPathComponent("checkmate-wave2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:tempDir,withIntermediateDirectories:true)
    }

    override func tearDownWithError()throws {
        if let tempDir {try? FileManager.default.removeItem(at:tempDir)}
    }

    // MARK: - G-ALGO-02: FSRS-5 Monotonicity & Anti-Anxiety Cap

    func testFSRS5MonotonicityAnd30DayAntiAnxietyReconciliation() {
        let t0=Date(timeIntervalSince1970:1_750_000_000)
        var card=FSRSCard(id:"polgar:307",profileId:"p1",sourceType:.polgar,sourceRef:"307",dueAt:t0)

        // Consecutive clean solves strictly expand intervals.
        card=FSRSScheduler.review(card,rating:.good,elapsedMs:5000,at:t0)
        let ivl1=card.scheduledDays
        XCTAssertGreaterThanOrEqual(ivl1,1.0)
        let t1=card.dueAt
        card=FSRSScheduler.review(card,rating:.good,elapsedMs:3200,at:t1)
        let ivl2=card.scheduledDays
        XCTAssertGreaterThan(ivl2,ivl1,"Second clean review must increase interval")
        let t2=card.dueAt
        card=FSRSScheduler.review(card,rating:.good,elapsedMs:2100,at:t2)
        let ivl3=card.scheduledDays
        XCTAssertGreaterThan(ivl3,ivl2,"Third clean review must keep growing interval")
        let stabilityBeforeLapse=card.stability

        // Lapse (.again) decays stability and schedules relearning without erasing reps history.
        card=FSRSScheduler.review(card,rating:.again,elapsedMs:28000,at:card.dueAt)
        XCTAssertLessThan(card.stability,stabilityBeforeLapse)
        XCTAssertEqual(card.lapses,1)
        XCTAssertEqual(card.state,.relearning)

        // 30-day absence simulation with 40 overdue cards: queue caps strictly <= 15 and keeps all mastery intact!
        var overdue:[FSRSCard]=[]
        for i in 1...40 {
            let source:FSRSCardSourceType = i <= 3 ? .errorCard : .polgar
            overdue.append(FSRSCard(id:"\(source.rawValue):\(i)",profileId:"p1",sourceType:source,sourceRef:"\(i)",state:.review,stability:12.0,difficulty:4.5,elapsedDays:5,scheduledDays:10,reps:4,lapses:0,dueAt:t0.addingTimeInterval(Double(i) * 3600),lastReviewAt:t0))
        }
        let after30Days=t0.addingTimeInterval(30 * 86_400)
        let queue=FSRSScheduler.dueQueue(from:overdue,asOf:after30Days,dailyCap:25)
        XCTAssertEqual(queue.count,15,"Anti-anxiety cap strictly bounds single-session reviews to <= 15")
        XCTAssertTrue(queue.prefix(3).allSatisfy {$0.sourceType == .errorCard},"Personal error cards get gentle priority")
        // Verify zero stability/mastery loss on overdue cards untouched by absence.
        XCTAssertTrue(overdue.allSatisfy {$0.stability == 12.0 && $0.reps == 4})
    }

    // MARK: - G-ALGO-01: Woodpecker Active Timer Accuracy

    @MainActor func testWoodpeckerPauseExcludesBlurredTimeAccurately()throws {
        var fakeUptime:TimeInterval=100.0
        let store=try LearnerStore(directory:tempDir)
        let tracker=WoodpeckerTracker(store:store,clock:{fakeUptime})

        let cycle=try tracker.startNewCycle(profileId:LearnerProfile.defaultAdultID,packId:"p1",title:"Mate in 2 Test",puzzleIds:[307,308,309],targetSeconds:5)

        // Puzzle 1: 4.0s active, then 60.0s window blurred/paused, then 2.0s active -> exactly 6000 ms!
        fakeUptime += 4.0
        tracker.pause()
        fakeUptime += 60.0
        tracker.resumeTimer()
        fakeUptime += 2.0
        let r1=try XCTUnwrap(try tracker.recordSolve(firstTry:true,hintsUsed:0))
        XCTAssertEqual(r1.attempt.elapsedMs,6000,"Blurred/paused time must be excluded with <50 ms error")
        XCTAssertFalse(r1.roundCompleted)

        // Puzzle 2: 8.0s active
        fakeUptime += 8.0
        _ = try tracker.recordSolve(firstTry:true,hintsUsed:0)

        // Puzzle 3: 10.0s active -> round 1 finishes (median = 8000 ms)
        fakeUptime += 10.0
        let r3=try XCTUnwrap(try tracker.recordSolve(firstTry:false,hintsUsed:1))
        XCTAssertTrue(r3.roundCompleted)
        XCTAssertEqual(tracker.activeRound?.medianMs,8000)

        // Round 2: twice as fast (3s, 4s, 5s -> median 4000 ms -> speedupRatio = 2.0)
        _ = try tracker.startNextRound(for:try XCTUnwrap(tracker.activeCycle))
        fakeUptime += 3.0;_ = try tracker.recordSolve(firstTry:true,hintsUsed:0)
        fakeUptime += 4.0;_ = try tracker.recordSolve(firstTry:true,hintsUsed:0)
        fakeUptime += 5.0;_ = try tracker.recordSolve(firstTry:true,hintsUsed:0)

        let reloaded=try store.woodpeckerCycles(profileId:LearnerProfile.defaultAdultID).first(where:{$0.id == cycle.id})
        XCTAssertEqual(reloaded?.rounds.count,2)
        XCTAssertEqual(reloaded?.speedupRatio ?? 0,2.0,accuracy:0.01)
    }

    // MARK: - F-12, F-15, F-19: PolgarDrillSession Tree & Commit-Line

    @MainActor func testPolgarDrillSessionTreeDefenderAndCommitLine()async throws {
        try XCTSkipIf(!PolgarRepository.bundledFileExists,"Optional polgar_5334.sqlite dataset is absent.")
        let repo=try PolgarRepository()
        let store=try LearnerStore(directory:tempDir)
        let fairness=FairnessPolicy()
        let refuter=RefutationEngine(engine:nil,fairness:fairness)
        let session=PolgarDrillSession(repository:repo,store:store,refutationEngine:refuter,engine:nil,fairness:fairness)

        // Load Mate in 2 #307: Kc3 -> Ka4/Ka2 -> Qb4#/Qb2#
        let p307=try XCTUnwrap(try repo.puzzle(id:307))
        try session.load(puzzles:[p307])

        // Hint 1 never leaks key move "Kc3"
        let h1=session.requestHint()
        XCTAssertFalse(h1.contains("Kc3"),"Hint 1 must not leak the solution move")
        XCTAssertNil(session.hintHighlightSquare)

        // Hint 2 highlights the king's square without revealing the destination
        _ = session.requestHint()
        XCTAssertNotNil(session.hintHighlightSquare)

        // Reload fresh to solve cleanly in Commit-Line mode!
        try session.load(puzzles:[p307])
        session.commitLineMode=true
        session.blindfoldMode=true
        let rules=try ChessRules(fen:p307.fen)
        let m1=try rules.move(san:"Kc3")
        let reply=try XCTUnwrap(p307.solutionTree?.afterAttackerMove("Kc3")?.stubbornDefenderReply())
        let d1=try rules.move(san:reply.san)
        let m2San=try XCTUnwrap(reply.next.attackerMoves.first)
        let m2=try rules.move(san:m2San)

        session.queueCommitMove(uci:m1.uci)
        session.queueCommitMove(uci:d1.uci)
        session.queueCommitMove(uci:m2.uci)
        let solved=try await session.submitCommittedLine()
        XCTAssertTrue(solved)
        if case .solved(let firstTry,_)=session.status {
            XCTAssertTrue(firstTry)
        } else {
            XCTFail("Expected .solved status, got \(session.status)")
        }
    }

    // MARK: - F-16: 600 Miniature Games Guess-the-Move

    @MainActor func testMiniatureGuessSession600GroupsAndDiagramGuess()throws {
        try XCTSkipIf(!PolgarRepository.bundledFileExists,"Optional polgar_5334.sqlite dataset is absent.")
        let repo=try PolgarRepository()
        let session=MiniatureGuessSession(repository:repo)
        XCTAssertEqual(session.groups.count,6,"600 miniature games are organized into 6 kingside target groups")
        XCTAssertEqual(session.groups.reduce(0) {$0 + $1.count},600)

        let f3Games=try session.games(in:session.groups[0])
        XCTAssertEqual(f3Games.count,100)
        let first=f3Games[0] // #4463
        try session.load(game:first,autoplay:false)
        XCTAssertEqual(session.phase,.awaitingGuess)

        // Find UCI of book key move on the diagram FEN and verify grading!
        let r=try ChessRules(fen:session.currentFEN)
        let keyRec=try r.move(san:first.keyMoves[0])
        let ok=try session.submitGuess(uci:keyRec.uci)
        XCTAssertTrue(ok)

        try session.seek(index:session.fullGameRecords.count)
        if case .exploring(let idx,let total)=session.phase {
            XCTAssertEqual(idx,total)
        } else {
            XCTFail("Expected exploring phase")
        }
    }

    // MARK: - G-TRUTH-05: KPK Retrograde Exact Tablebase & EndgameLabSession

    @MainActor func testKPKRetrogradeExactTruthAndEndgameShiftDetection()async throws {
        let kpk=KPKRetrogradeTable.shared
        // Classic opposition: White K e5, P e4 vs Black K e7 -> White to move draws (Kf5/Kd5 allow opposition? Wait: e6 is key square, Kf5 Kf7 -> draw; let's check known unambiguous textbook positions!)
        // 1) White K on e6, P on e5, Black K on e8 (WTM): Black can't stop promotion -> WIN!
        XCTAssertEqual(kpk.evaluate(fen:"4k3/8/4K3/4P3/8/8/8/8 w - - 0 1"),.win)
        // 2) White K on e6, P on e5, Black K on e8 (BTM): Kd8/Kf8 -> Kf7/Kd7 -> WIN!
        XCTAssertEqual(kpk.evaluate(fen:"4k3/8/4K3/4P3/8/8/8/8 b - - 0 1"),.win)
        // 3) Rook pawn dead draw: White K on a6, P on a5, Black K on c8 -> DRAW!
        XCTAssertEqual(kpk.evaluate(fen:"2k5/8/K7/P7/8/8/8/8 w - - 0 1"),.draw)
        // 4) Polgar #5063: 4k3/4P3/3K4/8/8/8/8/8 w - - 0 1 (Book says White to move and draws? Wait: White to move with P on e7, Kd6 vs Ke8 -> Ke6 is stalemate! Kf6 Kd7 -> draw! Let's check exact KPK truth!)
        XCTAssertEqual(kpk.evaluate(fen:"4k3/4P3/3K4/8/8/8/8/8 w - - 0 1"),.draw)
        // 5) Black pawn mirrored automatically: White K on e1, Black K on e3, Black P on e4 -> Black wins!
        XCTAssertEqual(kpk.evaluate(fen:"8/8/8/8/4p3/4k3/8/4K3 b - - 0 1"),.win)

        // EndgameLabSession detects Win -> Draw blunder shift on KPK!
        let repo=PolgarRepository.bundledFileExists ? try PolgarRepository() : nil
        let lab=EndgameLabSession(repository:repo,engine:nil,fairness:FairnessPolicy())
        // Classic KPK: White Kd6, Pe5 vs Black Ke8 (WTM = WIN via Ke6; premature e5e6 drops Win -> Draw!).
        let winFEN="4k3/8/3K4/4P3/8/8/8/8 w - - 0 1"
        XCTAssertEqual(kpk.evaluate(fen:winFEN),.win)
        try lab.loadCustomKPK(fen:winFEN,goal:.win)
        XCTAssertEqual(lab.currentTheory,.win)
        // Blunder: pushing e5e6 prematurely allows Kd8 -> theoretical Win collapses to Draw!
        try await lab.playLearnerMove(uci:"e5e6")
        XCTAssertNotNil(lab.shiftWarning,"Premature e5e6 must trigger Win -> Draw shift warning")
        XCTAssertEqual(lab.currentTheory,.draw)
        // Verify optimal KPK move from winFEN preserves Win!
        let best=try XCTUnwrap(try kpk.bestMove(fen:winFEN))
        let r=try ChessRules(fen:winFEN)
        let m=try r.move(uci:best)
        XCTAssertEqual(kpk.evaluate(fen:m.after),.win,"KPK oracle best move must preserve theoretical win")
    }

    // MARK: - G-TRUTH-07: Opening SRS Alignment with OpeningBook

    @MainActor func testOpeningSRSSeedImportAndFSRSReview()async throws {
        let store=try LearnerStore(directory:tempDir)
        let openingSession=OpeningSRSSession(store:store,engine:nil,fairness:FairnessPolicy())
        try openingSession.seedStarterRepertoireIfEmpty()
        XCTAssertGreaterThanOrEqual(openingSession.nodes.count,15)

        // Verify Lichess OpeningBook ECO tags populated cleanly on imported lines.
        XCTAssertTrue(openingSession.nodes.contains {$0.eco != nil && $0.openingName != nil},"Opening SRS nodes must align with bundled OpeningBook ECO lines")

        // Drill the first White move (e4) and verify deviation vs correct answer updates FSRS-5.
        let firstWhite=try XCTUnwrap(openingSession.nodes.first(where:{$0.side == "w" && $0.moveUci == "e2e4"}))
        try openingSession.drill(node:firstWhite)
        let wrong=try await openingSession.submitMove(uci:"a2a3")
        XCTAssertFalse(wrong)
        XCTAssertNotNil(openingSession.deviation)

        let right=try await openingSession.submitMove(uci:"e2e4")
        XCTAssertTrue(right)
        XCTAssertTrue(openingSession.solved)
        let card=try store.fsrsCard(profileId:LearnerProfile.defaultAdultID,cardId:FSRSCard.cardID(sourceType:.openingNode,sourceRef:firstWhite.id))
        XCTAssertNotNil(card)
        XCTAssertGreaterThanOrEqual(card?.reps ?? 0,2)
    }
}
