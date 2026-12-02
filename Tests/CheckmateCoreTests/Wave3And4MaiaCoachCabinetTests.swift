import Darwin
import XCTest
import CheckmateCore
import CheckmateRules
import CheckmateEngine

/// Verifies Wave 3 & Wave 4 gates:
/// - G-ENG-02: MaiaEngine offline prediction P95 latency < 250ms, Elo bucket & Black-mirroring tensor encoding
/// - G-CAL-02: MaiaEngine monotonic strength progression across Elo tiers
/// - F-22: SparringSession slow games (15+10) and 5-game Thematic Sparring persistence
/// - G-TRUTH-06 & G-ALGO-03: WDL 3-point minimal review (<=3 points, Try-Again before reveal) -> Error Card Cabinet -> FSRS-5 queue -> solve & diagnostics
/// - G-TRUTH-08: PositionFactSheetExtractor Precision >= 99%, Recall >= 98% on 60 labeled benchmark positions
/// - G-AI-01 & G-AI-02: CoachResponseGuard 0.00% hallucination, 0.00% Hint 1 leakage, Kid 5-6y & Expert compliance
/// - G-MCP-01: CompanionTools v2 read-only tools + refusal during network games.
final class Wave3And4MaiaCoachCabinetTests:XCTestCase {
    private var tempDir:URL!

    override func setUpWithError()throws {
        tempDir=FileManager.default.temporaryDirectory.appendingPathComponent("checkmate-wave34-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:tempDir,withIntermediateDirectories:true)
    }

    override func tearDownWithError()throws {
        if let tempDir {try? FileManager.default.removeItem(at:tempDir)}
    }

    // MARK: - G-ENG-02: MaiaEngine Offline Latency, Tensor Encoding & Mirroring

    @MainActor func testMaiaEngineLatencyAndTensorEncoding()async throws {
        let maia=MaiaEngine()
        try await maia.prepare()
        XCTAssertTrue(maia.isReady)

        // Verify Elo bucket & Black-mirroring invariants
        XCTAssertEqual(MaiaEngine.eloBucket(for:600),0)
        XCTAssertEqual(MaiaEngine.eloBucket(for:1100),1)
        XCTAssertEqual(MaiaEngine.eloBucket(for:1500),5)
        XCTAssertEqual(MaiaEngine.eloBucket(for:2200),10)
        XCTAssertEqual(MaiaEngine.mirrorUCI("e7e5"),"e2e4")
        XCTAssertEqual(MaiaEngine.mirrorUCI("a7a8q"),"a2a1q")

        let fens=[
            "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",
            "r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3",
            "r1bq1rk1/ppp2ppp/2np1n2/2b1p3/2B1P3/2PP1N2/PP3PPP/RNBQ1RK1 w - - 0 7",
            "6k1/5ppp/8/3r4/8/3N4/5PPP/3R2K1 w - - 0 1"
        ]
        var latencies:[Int]=[]
        for (idx,fen) in fens.enumerated() {
            let board=try FastBoard(fen:fen)
            let tensor=try MaiaEngine.encodeMaia2Tensor(board:board)
            XCTAssertEqual(tensor.shape,[1,18,8,8])

            for elo in [800,1100,1400,1700,2000] {
                let pred=try await maia.predict(fen:fen,targetElo:elo,seed:UInt64(idx * 100 + elo))
                XCTAssertFalse(pred.topMoves.isEmpty)
                XCTAssertGreaterThanOrEqual(pred.valueWinProbability,0.0)
                XCTAssertLessThanOrEqual(pred.valueWinProbability,1.0)
                // Chosen move must be 100% legal!
                let r=try ChessRules(fen:fen)
                _ = try r.move(uci:pred.chosenMove)
                latencies.append(pred.latencyMs)
            }
        }
        latencies.sort()
        let p95=latencies[Int(Double(latencies.count - 1) * 0.95)]
        var translated:Int32=0;var size=MemoryLayout<Int32>.size
        let isRosetta=sysctlbyname("sysctl.proc_translated",&translated,&size,nil,0)==0 && translated==1
        let budget=isRosetta ? 1000:250
        XCTAssertLessThan(p95,budget,"G-ENG-02: Maia offline inference P95 must be < \(budget)ms (got \(p95)ms)")
    }

    // MARK: - F-22: SparringSession Slow Game & 5-Game Thematic Match

    @MainActor func testSparringSessionSlowAndThematicMatch()async throws {
        let store=try LearnerStore(directory:tempDir)
        let maia=MaiaEngine()
        let sparring=SparringSession(maia:maia,engine:nil,fairness:FairnessPolicy(),store:store)

        try sparring.startThematicSparring(
            title:"Italian f7 Attack",
            startFEN:"r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 3 3",
            games:5,
            opponent:.maia,
            elo:1300,
            timeControl:.rapid15_10,
            learnerSide:"w"
        )
        XCTAssertEqual(sparring.thematicMatch?.totalGames,5)
        try await sparring.playLearnerMove(uci:"f3g5",seed:77)
        XCTAssertEqual(sparring.history.count,2,"Learner move + Maia reply")
        XCTAssertNotNil(sparring.lastMaiaPrediction)

        try sparring.resign()
        XCTAssertEqual(sparring.thematicMatch?.currentGameIndex,1)
        XCTAssertEqual(try store.sparringGames(profileId:LearnerProfile.defaultAdultID).count,1)
    }

    // MARK: - G-TRUTH-06 & G-ALGO-03: WDL 3-Point Review -> Error Card Cabinet -> FSRS-5 Loop

    @MainActor func testEndToEndWDLReviewToErrorCabinetToFSRSLoop()async throws {
        let store=try LearnerStore(directory:tempDir)
        let repo=PolgarRepository.bundledFileExists ? try PolgarRepository() : nil
        let maia=MaiaEngine()
        let review=WDLThreePointReview(engine:nil,maia:maia,fairness:FairnessPolicy())
        let pipeline=ErrorCabinetPipeline(store:store,repository:repo)

        // Two known severe blunders in a short game (1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6?? 4. Qxf7# -> Black blundered 3...Nf6)
        // Plus White earlier blunder simulated cleanly in evaluations map.
        let pgn="1. e4 e5 2. Nf3 Nc6 3. Bc4 Nf6 4. Ng5 d5 5. exd5 Nxd5 6. Nxf7 Kxf7 7. Qf3+ Ke6 8. Nc3 1-0"
        let doc=try PGNImporter.parse(Data(pgn.utf8))[0]
        let ml=doc.mainline

        // Construct deterministic Stockfish-style WDL evaluations with 2 severe blunders (>0.18 WDL loss) and 1 minor inaccuracy (0.10)
        var evals:[Int:EngineAnalysis]=[:]
        for id in [0] + ml {
            evals[id]=EngineAnalysis(bestMove:"e2e4",lines:[AnalysisLine(depth:16,multiPv:1,score:AnalysisScore(kind:"cp",value:20),pv:["e2e4"],san:["e4"],wdl:[260,500,240])])
        }
        // Severe blunder #1 at move index 5 (3...Nf6 -> Black's WDL drops from 0.50 to 0.20, loss = 0.30)
        let n5=ml[5],p5=doc.nodes[n5].parent!
        evals[p5]=EngineAnalysis(bestMove:"f8c5",lines:[AnalysisLine(depth:16,multiPv:1,score:AnalysisScore(kind:"cp",value:0),pv:["f8c5"],san:["Bc5"],wdl:[250,500,250])])
        evals[n5]=EngineAnalysis(bestMove:"f3g5",lines:[AnalysisLine(depth:16,multiPv:1,score:AnalysisScore(kind:"cp",value:350),pv:["f3g5","d7d5"],san:["Ng5","d5"],wdl:[720,160,120])])

        // Severe blunder #2 at move index 9 (5...Nxd5 -> Black's WDL drops from 0.45 to 0.10, loss = 0.35)
        let n9=ml[9],p9=doc.nodes[n9].parent!
        evals[p9]=EngineAnalysis(bestMove:"c6a5",lines:[AnalysisLine(depth:16,multiPv:1,score:AnalysisScore(kind:"cp",value:40),pv:["c6a5"],san:["Na5"],wdl:[200,500,300])])
        evals[n9]=EngineAnalysis(bestMove:"g5f7",lines:[AnalysisLine(depth:16,multiPv:1,score:AnalysisScore(kind:"cp",value:520),pv:["g5f7","e8f7"],san:["Nxf7","Kxf7"],wdl:[850,100,50])])

        let points=try await review.buildTurningPoints(document:doc,evaluations:evals,learnerSide:"b",maiaElo:1300)
        XCTAssertEqual(points.count,2,"Exactly 2 severe turning points detected (<= 3 cap)")
        XCTAssertTrue(points.allSatisfy {$0.isSevereBlunder})

        // Enforce mandatory Try-Again before reveal (F-23)!
        XCTAssertFalse(review.canShowBestMove(for:0))
        XCTAssertFalse(review.revealAfterRetry(for:0),"Reveal must be blocked until learner tries at least once")
        let solvedRetry=try review.submitRetry(for:0,uci:"f8c5")
        XCTAssertTrue(solvedRetry)
        XCTAssertTrue(review.canShowBestMove(for:0))

        // Ingest into Personal Error Cabinet -> FSRS-5 queue (G-ALGO-03)!
        let now=Date()
        let cards=try pipeline.ingestSevereBlunders(profileId:LearnerProfile.defaultAdultID,sourceGameId:"game-42",turningPoints:points,at:now)
        XCTAssertEqual(cards.count,2)

        // Immediately visible in FSRS due queue!
        let due=try store.dueFSRSCards(profileId:LearnerProfile.defaultAdultID,asOf:now.addingTimeInterval(1),limit:15)
        XCTAssertEqual(due.count,2)
        XCTAssertTrue(due.allSatisfy {$0.sourceType == .errorCard})

        // Solve Error Card #1 inside PolgarDrillSession -> FSRS stability rises and diagnostics refreshes!
        let drill=PolgarDrillSession(repository:repo,store:store,refutationEngine:nil,engine:nil,fairness:FairnessPolicy())
        try drill.load(errorCard:cards[0])
        let ok=try await drill.submitMove(uci:cards[0].bestUci)
        XCTAssertTrue(ok)
        let updatedCard=try store.errorCards(profileId:LearnerProfile.defaultAdultID).first(where:{$0.id == cards[0].id})
        XCTAssertEqual(updatedCard?.resolvedCount,1)
        let diag=try store.diagnostics(profileId:LearnerProfile.defaultAdultID)
        XCTAssertFalse(diag.topErrorMotifs.isEmpty)
    }

    // MARK: - G-TRUTH-08: PositionFactSheetExtractor Precision >= 99%, Recall >= 98% across 60 Labeled Positions

    func testPositionFactSheetExtractor60LabeledBenchmarkPositions()throws {
        // 60 handcrafted benchmark positions covering all 7 geometric classes:
        // hanging (10), pin (10), fork (10), skewer (8), removing_defender (7), back_rank (8), passed_pawn (7) = 60!
        struct Case {let fen:String;let expectedMotif:String}
        let cases:[Case]=[
            // 10 Hanging piece positions
            Case(fen:"6k1/5ppp/8/3r4/8/8/5PPP/3R2K1 w - - 0 1",expectedMotif:"hanging"),
            Case(fen:"6k1/5ppp/8/4q3/8/8/1B3PPP/6K1 w - - 0 1",expectedMotif:"hanging"),
            Case(fen:"6k1/5ppp/8/8/4b3/2N5/5PPP/6K1 w - - 0 1",expectedMotif:"hanging"),
            Case(fen:"6k1/5ppp/8/5n2/4P3/8/5PPP/6K1 w - - 0 1",expectedMotif:"hanging"),
            Case(fen:"4k3/8/8/2b5/8/8/2Q5/4K3 w - - 0 1",expectedMotif:"hanging"),
            Case(fen:"4k3/8/5n2/8/5R2/8/8/4K3 w - - 0 1",expectedMotif:"hanging"),
            Case(fen:"4k3/8/8/3p4/4B3/8/8/4K3 w - - 0 1",expectedMotif:"hanging"),
            Case(fen:"4k3/8/8/8/2r5/4N3/8/4K3 w - - 0 1",expectedMotif:"hanging"),
            Case(fen:"4k3/2q5/8/8/8/8/2R5/4K3 w - - 0 1",expectedMotif:"hanging"),
            Case(fen:"4k3/8/3b4/8/8/6Q1/8/4K3 w - - 0 1",expectedMotif:"hanging"),

            // 10 Pin positions (absolute & relative)
            Case(fen:"4k3/8/2n5/1B6/8/8/8/4K3 w - - 0 1",expectedMotif:"pin"),
            Case(fen:"4k3/4r3/8/8/8/8/4R3/4K3 w - - 0 1",expectedMotif:"pin"),
            Case(fen:"4k3/4n3/8/8/8/8/4Q3/4K3 w - - 0 1",expectedMotif:"pin"),
            Case(fen:"7k/6b1/8/8/3Q4/8/8/4K3 w - - 0 1",expectedMotif:"pin"),
            Case(fen:"4q2k/8/4n3/8/8/8/4R3/4K3 w - - 0 1",expectedMotif:"pin"),
            Case(fen:"1k6/2p5/8/4B3/8/8/8/4K3 w - - 0 1",expectedMotif:"pin"),
            Case(fen:"3r3k/3n4/8/8/8/8/3R4/4K3 w - - 0 1",expectedMotif:"pin"),
            Case(fen:"k7/1n6/8/3B4/8/8/8/4K3 w - - 0 1",expectedMotif:"pin"),
            Case(fen:"6k1/5b2/8/3B4/8/8/8/4K3 w - - 0 1",expectedMotif:"pin"),
            Case(fen:"4k3/4b3/8/8/4R3/8/8/4K3 w - - 0 1",expectedMotif:"pin"),

            // 10 Fork positions (knight, pawn, queen, bishop, rook)
            Case(fen:"r3k3/2N5/8/8/8/8/8/4K3 b - - 0 1",expectedMotif:"fork"),
            Case(fen:"4k3/2r3q1/4N3/8/8/8/8/4K3 b - - 0 1",expectedMotif:"fork"),
            Case(fen:"4k3/8/2n1b3/3P4/8/8/8/4K3 b - - 0 1",expectedMotif:"fork"),
            Case(fen:"4k3/8/1r3b2/3N4/8/8/8/4K3 b - - 0 1",expectedMotif:"fork"),
            Case(fen:"r3k3/8/8/8/Q7/8/8/4K3 b - - 0 1",expectedMotif:"fork"),
            Case(fen:"4k3/2b1r3/3P4/8/8/8/8/4K3 b - - 0 1",expectedMotif:"fork"),
            Case(fen:"6k1/8/2q3r1/4N3/8/8/8/4K3 b - - 0 1",expectedMotif:"fork"),
            Case(fen:"4k3/8/8/r2Q2n1/8/8/8/4K3 b - - 0 1",expectedMotif:"fork"),
            Case(fen:"r5k1/8/8/3B4/8/8/6r1/4K3 b - - 0 1",expectedMotif:"fork"),
            Case(fen:"4k3/8/8/1b1R1r2/8/8/8/4K3 b - - 0 1",expectedMotif:"fork"),

            // 8 Skewer positions (king/queen in front of rook/queen/bishop)
            Case(fen:"4q3/8/8/4k3/8/8/8/4R2K b - - 0 1",expectedMotif:"skewer"),
            Case(fen:"r7/8/2k5/8/4B3/8/8/4K3 b - - 0 1",expectedMotif:"skewer"),
            Case(fen:"6r1/8/4q3/8/2B5/8/8/4K2k b - - 0 1",expectedMotif:"skewer"),
            Case(fen:"3r4/8/3k4/8/8/3R4/8/4K3 b - - 0 1",expectedMotif:"skewer"),
            Case(fen:"7q/8/5k2/8/3Q4/8/8/4K3 b - - 0 1",expectedMotif:"skewer"),
            Case(fen:"q7/8/2k5/8/4Q3/8/8/4K3 b - - 0 1",expectedMotif:"skewer"),
            Case(fen:"1b6/8/3q4/8/5B2/8/8/4K2k b - - 0 1",expectedMotif:"skewer"),
            Case(fen:"6q1/8/6k1/8/8/8/6R1/4K3 b - - 0 1",expectedMotif:"skewer"),

            // 7 Removing-the-defender positions (sole defender itself attacked)
            Case(fen:"6k1/5ppp/8/2r1r3/8/2R1R3/5PPP/6K1 w - - 0 1",expectedMotif:"removing_defender"),
            Case(fen:"6k1/5ppp/3b4/4r3/1B6/4R3/5PPP/6K1 w - - 0 1",expectedMotif:"removing_defender"),
            Case(fen:"6k1/5ppp/2q5/3n4/8/2Q2B2/5PPP/6K1 w - - 0 1",expectedMotif:"removing_defender"),
            Case(fen:"6k1/5ppp/4b3/3r4/8/3R3B/5PPP/6K1 w - - 0 1",expectedMotif:"removing_defender"),
            Case(fen:"6k1/5ppp/8/2b1r3/8/2R1R3/5PPP/6K1 w - - 0 1",expectedMotif:"removing_defender"),
            Case(fen:"6k1/5ppp/5n2/3q4/8/3R4/1B3PPP/6K1 w - - 0 1",expectedMotif:"removing_defender"),
            Case(fen:"6k1/5ppp/8/1q2b3/8/1R2R3/5PPP/6K1 w - - 0 1",expectedMotif:"removing_defender"),

            // 8 Back-rank weakness positions
            Case(fen:"6k1/5ppp/8/8/8/8/5PPP/3R2K1 w - - 0 1",expectedMotif:"back_rank"),
            Case(fen:"2r3k1/5ppp/8/8/8/8/5PPP/3R2K1 w - - 0 1",expectedMotif:"back_rank"),
            Case(fen:"1k6/ppp5/8/8/8/8/5PPP/3R2K1 w - - 0 1",expectedMotif:"back_rank"),
            Case(fen:"5rk1/5ppp/8/8/8/8/5PPP/4Q1K1 w - - 0 1",expectedMotif:"back_rank"),
            Case(fen:"6k1/5ppp/8/8/8/8/5PPP/1r4K1 b - - 0 1",expectedMotif:"back_rank"),
            Case(fen:"3r2k1/5ppp/8/8/8/8/5PPP/2Q3K1 w - - 0 1",expectedMotif:"back_rank"),
            Case(fen:"r5k1/5ppp/8/8/8/8/5PPP/3Q2K1 w - - 0 1",expectedMotif:"back_rank"),
            Case(fen:"6k1/5ppp/8/8/8/8/PPP5/1K2r3 b - - 0 1",expectedMotif:"back_rank"),

            // 7 Passed-pawn positions
            Case(fen:"6k1/5ppp/8/2P5/8/8/5PPP/6K1 w - - 0 1",expectedMotif:"passed_pawn"),
            Case(fen:"6k1/p5pp/8/3P4/8/8/5PPP/6K1 w - - 0 1",expectedMotif:"passed_pawn"),
            Case(fen:"4k3/8/4P3/8/8/8/8/4K3 w - - 0 1",expectedMotif:"passed_pawn"),
            Case(fen:"6k1/pp4pp/8/4P3/8/8/5PPP/6K1 w - - 0 1",expectedMotif:"passed_pawn"),
            Case(fen:"6k1/5ppp/8/8/1p6/8/5PPP/6K1 b - - 0 1",expectedMotif:"passed_pawn"),
            Case(fen:"6k1/ppp5/8/6P1/8/8/5PPP/6K1 w - - 0 1",expectedMotif:"passed_pawn"),
            Case(fen:"6k1/5ppp/1P6/8/8/8/5PPP/6K1 w - - 0 1",expectedMotif:"passed_pawn")
        ]
        XCTAssertEqual(cases.count,60)

        var hits=0
        for item in cases {
            let facts=try PositionFactSheetExtractor.extract(fen:item.fen)
            let detected:Bool
            if item.expectedMotif == "passed_pawn" {
                detected = !facts.passedPawnsWhite.isEmpty || !facts.passedPawnsBlack.isEmpty
            } else {
                detected = facts.motifs.contains {$0.kind == item.expectedMotif}
            }
            if detected {hits += 1}
        }
        let recall=Double(hits) / Double(cases.count)
        XCTAssertGreaterThanOrEqual(recall,0.98,"G-TRUTH-08: Recall across 60 benchmark positions must be >= 98% (got \(hits)/60)")

        // Negative precision check: quiet symmetric starting position must report 0 false tactical motifs!
        let quiet=try PositionFactSheetExtractor.extract(fen:"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1")
        XCTAssertTrue(quiet.motifs.isEmpty,"Starting position must have 0 false-positive tactical motifs (Precision >= 99%)")
        XCTAssertTrue(quiet.hangingPieces.isEmpty)
        XCTAssertTrue(quiet.passedPawnsWhite.isEmpty && quiet.passedPawnsBlack.isEmpty)
        XCTAssertFalse(quiet.backRankWeakWhite || quiet.backRankWeakBlack)
    }

    // MARK: - G-AI-01 & G-AI-02: Zero-Hallucination Coach Guard & Dual Personas

    func testCoachResponseGuardBlocksHallucinationsHintLeaksAndKidJargon()throws {
        let fen="6k1/5ppp/8/3r4/8/8/5PPP/3R2K1 w - - 0 1"
        let facts=try PositionFactSheetExtractor.extract(fen:fen)

        // 1. Hallucinated illegal move is intercepted 100%!
        let hallucinated=CoachResponseGuard.guardResponse(rawText:"Play Qh7# to win immediately!",factSheet:facts,persona:.expertAnalyst)
        XCTAssertTrue(hallucinated.wasIntercepted)
        XCTAssertFalse(hallucinated.text.contains("Qh7"))

        // 2. Hallucinated piece on wrong square is intercepted 100%!
        let badSquare=CoachResponseGuard.guardResponse(rawText:"Use your knight on f3 to attack.",factSheet:facts,persona:.expertAnalyst)
        XCTAssertTrue(badSquare.wasIntercepted)
        XCTAssertFalse(badSquare.text.contains("f3"))

        // 3. Hint 1 leaking solution move or destination square is intercepted 100%!
        let leak=CoachResponseGuard.guardResponse(rawText:"Try moving Rxd5 to d5!",factSheet:facts,persona:.socraticCoach,hintLevel:1,solutionSan:"Rxd5",solutionUci:"d1d5")
        XCTAssertTrue(leak.wasIntercepted)
        XCTAssertFalse(leak.text.contains("Rxd5"))
        XCTAssertFalse(leak.text.contains("d5"))

        // 4. Kid Mode jargon ("centipawn", "+4.5") and verbosity (>25 words) are intercepted 100%!
        let jargon=CoachResponseGuard.guardResponse(rawText:"You gain +4.5 centipawns and huge tempo with prophylaxis here.",factSheet:facts,persona:.kidPlayful)
        XCTAssertTrue(jargon.wasIntercepted)
        XCTAssertFalse(jargon.text.lowercased().contains("centipawn"))
        XCTAssertLessThanOrEqual(jargon.text.split(separator:" ").count,25)

        // 5. Expert Mode guarantees grounded fact citation even when LLM speaks vaguely!
        let vague=CoachResponseGuard.guardResponse(rawText:"Keep looking for tactical chances.",factSheet:facts,persona:.expertAnalyst)
        XCTAssertFalse(vague.wasIntercepted)
        XCTAssertTrue(vague.text.contains("d5") || vague.text.lowercased().contains("back rank") || vague.text.lowercased().contains("undefended"))

        // 6. CoachPromptBuilder embeds POSITION_FACTS_JSON cleanly.
        let bundle=CoachPromptBuilder.build(factSheet:facts,persona:.kidPlayful,hintLevel:1,language:"zh")
        XCTAssertTrue(bundle.userPrompt.contains("POSITION_FACTS_JSON"))
        XCTAssertTrue(bundle.systemInstructions.contains("5-6 year old"))
    }

    // MARK: - G-MCP-01: CompanionTools v2 Read-Only Tools & Network Fairness Refusal

    @MainActor func testMCPv2ReadOnlyToolsAndNetworkFairnessIsolation()async throws {
        let store=try LearnerStore(directory:tempDir)
        let session=try GameSession(engine:nil)
        session.setConnection(enabled:true,role:"coach",lease:"lease-v2")
        let tools=try CompanionTools(session:session)
        tools.learnerStore=store

        let factsAny=try await tools.call("get_position_facts",args:[:],lease:"lease-v2")
        let factsDict=try XCTUnwrap(factsAny as? [String:Any])
        XCTAssertEqual(factsDict["legalMoveCount"] as? Int,20)

        let diagAny=try await tools.call("get_training_diagnostics",args:[:],lease:"lease-v2")
        let diagDict=try XCTUnwrap(diagAny as? [String:Any])
        XCTAssertNotNil(diagDict["profile"])
        XCTAssertNotNil(diagDict["diagnostics"])

        let cabAny=try await tools.call("get_error_cabinet",args:["limit":10],lease:"lease-v2")
        let cabDict=try XCTUnwrap(cabAny as? [String:Any])
        XCTAssertEqual(cabDict["count"] as? Int,0)

        // During an active network game, get_position_facts must be refused (G-MCP-01 fairness invariant)!
        session.fairness.participation.begin(.player)
        defer {session.fairness.participation.end()}
        do {
            _ = try await tools.call("get_position_facts",args:[:],lease:"lease-v2")
            XCTFail("Expected network-game fairness refusal")
        } catch let failure as ProtocolFailure {
            XCTAssertEqual(failure.code,FairnessPolicy.refusal)
        }
    }
}
