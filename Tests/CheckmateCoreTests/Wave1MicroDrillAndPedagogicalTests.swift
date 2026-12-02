import XCTest
import CheckmateCore
import CheckmateRules
import CheckmateEngine

/// Verifies Wave 1 gates:
/// - G-TRUTH-01: Swift BFS solver matches all 96 Stage 0 micro-drills across 9 islands
/// - G-TRUTH-02: RefutationEngine returns 100% legal refutation moves across Stage 0–4 mistakes
/// - G-TRUTH-03: HangingPieceGuardrail + Stage 1 PedagogicalOpponent 3-tier strength & Gentle baiting
/// - F-05/F-11: MicroDrillSession end-to-end play, lava refutation, persistence, and silent audio policy.
final class Wave1MicroDrillAndPedagogicalTests:XCTestCase {
    func testAll96MicroDrillsVerifyInSwiftBFSAndRules()throws {
        let pack=try MicroDrillRules.loadBundledPack()
        XCTAssertEqual(pack.islands.count,9)
        let allDrills=pack.islands.flatMap(\.drills)
        XCTAssertEqual(allDrills.count,96)

        for drill in allDrills {
            XCTAssertLessThanOrEqual(drill.caption.count,12,"\(drill.id) caption must stay <= 12 chars for 5-6y zero-reading")
            if drill.kind == .starCapture || drill.kind == .dangerAvoidance {
                let shortest=MicroDrillRules.shortestMoves(for:drill)
                XCTAssertEqual(shortest,drill.optimalMoves,"\(drill.id) Swift BFS shortest path must match audited optimalMoves")
                XCTAssertGreaterThanOrEqual(drill.maxMoves,drill.optimalMoves)
            } else if let fen=drill.fen {
                let rules=try ChessRules(fen:fen)
                let legalUcis=Set(try rules.legalMoves().map(\.uci))
                if drill.kind == .checkEscape {
                    XCTAssertTrue(try rules.isCheck(),"\(drill.id) must start in check")
                    XCTAssertEqual(Set(drill.expectedMoves),legalUcis,"\(drill.id) expectedMoves must equal all legal check evasions")
                } else if drill.kind == .checkmateVsStalemate {
                    XCTAssertTrue(legalUcis.isEmpty,"\(drill.id) must have no legal moves")
                    let actual=(try rules.isCheckmate()) ? "checkmate" : "stalemate"
                    XCTAssertEqual(actual,drill.expectedStatus)
                } else {
                    XCTAssertFalse(drill.expectedMoves.isEmpty)
                    for m in drill.expectedMoves {
                        XCTAssertTrue(legalUcis.contains(m),"\(drill.id) expected move \(m) must be legal")
                    }
                }
            }
        }
    }

    @MainActor func testMicroDrillSessionGameplayAndLavaRefutation()throws {
        let tempDir=FileManager.default.temporaryDirectory.appendingPathComponent("checkmate-micro-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:tempDir,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:tempDir)}

        let store=try LearnerStore(directory:tempDir)
        let session=try MicroDrillSession(store:store,profileId:LearnerProfile.defaultKidID)

        // 1. Illegal move triggers elastic bounce with legal destinations (zero text popup).
        let illegal=session.attemptMove(from:"a1",to:"c3")
        if case .illegalBounce(let from,let dests)=illegal {
            XCTAssertEqual(from,"a1")
            XCTAssertTrue(dests.contains("a7"))
        } else {
            XCTFail("Expected illegalBounce, got \(illegal)")
        }

        // 2. Completing Island 1 drill 1 in 1 move earns 3 stars and persists to LearnerStore.
        let win=session.attemptMove(from:"a1",to:"a7")
        XCTAssertEqual(win,.completed(stars:3))
        let persisted=try store.microDrillProgress(profileId:LearnerProfile.defaultKidID)
        XCTAssertEqual(persisted["i1-rook-01"]?.stars,3)

        // 3. Stepping into a hidden lava square triggers enemy capturer swoop refutation!
        session.openDrill("i7-lava-11") // wk a2 -> d2, enemy bb on f6 (hidden diagonal lava hitting b2)
        XCTAssertTrue(session.lavaZones.isEmpty,"Hidden lava drill hides zones before mistake")
        let hit=session.attemptMove(from:"a2",to:"b2")
        if case .lavaRefutation(let attacker,let caught)=hit {
            XCTAssertEqual(attacker,"f6")
            XCTAssertEqual(caught,"b2")
            XCTAssertFalse(session.lavaZones.isEmpty,"Stepping in lava reveals the lava beam so child sees why")
        } else {
            XCTFail("Expected lavaRefutation, got \(hit)")
        }

        // 4. Promotion drill asks for giant icon-only picker when promotion is nil, then completes cleanly.
        session.openDrill("i9-promo-01")
        XCTAssertTrue(session.requiresPromotion(from:"e7",to:"e8"))
        _ = session.attemptMove(from:"e7",to:"e8",promotion:nil)
        XCTAssertNotNil(session.pendingPromotion)
        let promoted=session.attemptMove(from:"e7",to:"e8",promotion:"q")
        XCTAssertEqual(promoted,.completed(stars:3))

        // 5. Checkmate vs Stalemate icon classification.
        session.openDrill("i8-status-02") // stalemate
        XCTAssertEqual(session.submitStatus("stalemate"),.completed(stars:3))
    }

    @MainActor func testRefutationEngineLegalityAndHangingPieceGuardrail()async throws {
        // Hanging-piece guardrail catches obvious hanging queen drop, allows safe moves.
        let guardrailFEN="r1bqkbnr/ppp2ppp/2np4/4p3/4P3/2N5/PPPP1PPP/R1BQKBNR w KQkq - 0 4"
        let warning=try HangingPieceGuardrail.check(fen:guardrailFEN,from:"d1",to:"h5")
        XCTAssertNil(warning,"Qh5 is safe")
        let blunderWarn=try HangingPieceGuardrail.check(fen:guardrailFEN,from:"d1",to:"g4")
        XCTAssertNotNil(blunderWarn,"Qg4 hangs the queen to Bc8")
        XCTAssertEqual(blunderWarn?.attackerSquares,["c8"])

        // G-TRUTH-02: RefutationEngine returns 100% legal punishment moves on blunders.
        let fairness=FairnessPolicy()
        let refuter=RefutationEngine(engine:nil,fairness:fairness)
        let blunderPositions:[(fen:String,movedTo:String?)]=[
            // Hanging queen on g4
            ("r1bqkbnr/ppp2ppp/2np4/4p3/4P1Q1/2N5/PPPP1PPP/R1B1KBNR b KQkq - 1 4","g4"),
            // Fool's mate opportunity
            ("rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq - 0 2","g4"),
            // Back rank blunder (Rd1# available)
            ("3r2k1/5ppp/8/8/8/8/5PPP/6K1 b - - 0 1",nil),
            // Undefended rook dropped on d5
            ("6k1/5ppp/8/3R4/8/2n5/5PPP/6K1 b - - 0 1","d5")
        ]
        for (fen,movedTo) in blunderPositions {
            let result=try await refuter.refute(fenAfterWrongMove:fen,movedTo:movedTo)
            let unwrapped=try XCTUnwrap(result)
            XCTAssertFalse(unwrapped.movesUci.isEmpty)
            let verify=try ChessRules(fen:fen)
            for uci in unwrapped.movesUci {
                _ = try verify.move(uci:uci)
            }
        }
    }

    func testPedagogicalOpponentTiersAndGentleBaiting()throws {
        let opponent=PedagogicalOpponent()
        let startFEN="rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        for tier in PedagogicalTier.allCases {
            let choice=try opponent.chooseMove(fen:startFEN,tier:tier,seed:42)
            let rules=try ChessRules(fen:startFEN)
            _ = try rules.move(uci:choice.uci)
        }

        // Verify Gentle tier creates clear tactical opportunities over sample 15-move games.
        var totalOpportunities=0
        let sampleGames=12
        for g in 0..<sampleGames {
            var board=try FastBoard(fen:"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1")
            var seed=UInt64(1000 + g * 97)
            for ply in 0..<30 {
                let tier:PedagogicalTier = (ply % 2 == 0) ? .steady : .gentle
                guard let pick=opponent.chooseFastMove(state:&board,tier:tier,seed:seed) else {break}
                seed &+= 17
                board.apply(pick.move)
                if tier == .gentle && (board.hasClearFreeCaptureForSideToMove() || board.hasImmediateCheckmateForSideToMove()) {
                    totalOpportunities += 1
                }
            }
        }
        let averageOpportunities=Double(totalOpportunities) / Double(sampleGames)
        XCTAssertGreaterThanOrEqual(averageOpportunities,1.5,"Gentle opponent must offer >= 1.5 clear tactical opportunities in first 15 moves (got \(averageOpportunities))")
    }

    @MainActor func testMicroAudioRespectsSilentPolicy() {
        let silentAudio=NativeAudio(automation:true,scores:[:])
        let settings=AppSettings()
        for kind in MicroSFXKind.allCases {
            XCTAssertFalse(silentAudio.playMicroSFX(kind,settings:settings),"Automation/tests must remain completely silent")
        }
        XCTAssertFalse(silentAudio.speakKidCue(key:"rook_go",language:"en",enabled:true,settings:settings))
    }
}
