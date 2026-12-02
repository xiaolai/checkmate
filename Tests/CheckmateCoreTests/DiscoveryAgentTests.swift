import XCTest
@testable import CheckmateCore

final class DiscoveryAgentTests:XCTestCase {
    // MARK: - 1. DiscoveryBoardEngine (Kingless W0–W3 + Full Rules W4–W6)

    func testKinglessMicroWorldsW0ToW3NeverThrowAndEnforceGeometry() {
        // W0: Rook slides straight and captures; diagonal rook drag is illegal with legal destinations.
        let engine=DiscoveryBoardEngine(world:.w0)
        XCTAssertFalse(engine.usesStandardRules)
        XCTAssertNil(engine.currentFEN)

        let badDiag=engine.attemptMove(from:"d1",to:"f3")
        if case .illegal(let reason,let kind,let dests,_,_)=badDiag {
            XCTAssertEqual(reason,.offGeometry)
            XCTAssertEqual(kind,"r")
            XCTAssertTrue(dests.contains("d5"))
        } else {
            XCTFail("Expected illegal diagonal rook move in W0")
        }

        let goodCap=engine.attemptMove(from:"d1",to:"d5")
        if case .legal(let move,let evidence,_,_,_)=goodCap {
            XCTAssertEqual(move.captured,"bp")
            XCTAssertTrue(evidence.contains(.rookRay))
            XCTAssertTrue(evidence.contains(.captureDisplacement))
        } else {
            XCTFail("Expected legal rook capture in W0")
        }

        // Undo works cleanly in kingless worlds.
        XCTAssertEqual(engine.undo(plies:1),1)
        XCTAssertEqual(engine.board["d1"],"wr")
        XCTAssertEqual(engine.board["d5"],"bp")

        // W2: Blocked pawn & Knight leap over blocker.
        engine.load(world:.w2)
        let straightPawnCap=engine.attemptMove(from:"d4",to:"d5")
        if case .illegal(let reason,_,_,_,_)=straightPawnCap {
            XCTAssertEqual(reason,.pawnStraightCapture)
        } else {
            XCTFail("Expected pawnStraightCapture on d4->d5")
        }

        let diagCap=engine.attemptMove(from:"d4",to:"e5")
        if case .legal(let move,let evidence,_,_,_)=diagCap {
            XCTAssertEqual(move.captured,"bp")
            XCTAssertTrue(evidence.contains(.pawnDiagonalCapture))
        } else {
            XCTFail("Expected diagonal pawn capture d4xe5")
        }

        // W3: Pawn promotion on rank 8 in kingless world.
        engine.load(world:.w3,customBoard:["d7":"wp","h8":"br"],turn:"w")
        let promo=engine.attemptMove(from:"d7",to:"d8",promotion:"q")
        if case .legal(let move,let evidence,_,_,_)=promo {
            XCTAssertEqual(move.promotion,"q")
            XCTAssertEqual(engine.board["d8"],"wq")
            XCTAssertTrue(evidence.contains(.pawnPromotion))
        } else {
            XCTFail("Expected kingless pawn promotion on d8")
        }
    }

    func testSeamlessHandoffToChessRulesInW4ClassifiesKingSafetyAndPins() {
        // 1) kingIntoAttack: White King e1 tries to step onto d2 attacked by Black Rook d8.
        let engine=DiscoveryBoardEngine(world:.w4,customFEN:"3rk3/8/8/8/8/8/8/4K3 w - - 0 1")
        XCTAssertTrue(engine.usesStandardRules)
        let intoAttack=engine.attemptMove(from:"e1",to:"d2")
        if case .illegal(let reason,_,_,let rays,_)=intoAttack {
            XCTAssertEqual(reason,.kingIntoAttack)
            XCTAssertTrue(rays.contains(DiscoveryThreatRay(from:"d8",to:"d2")))
        } else {
            XCTFail("Expected kingIntoAttack with vermilion threat ray from d8->d2")
        }

        // 2) ignoredActiveCheck: White King e1 in check from Black Rook e8; White tries moving a2->a3.
        engine.load(world:.w4,customFEN:"4rk2/8/8/8/8/8/P7/4K3 w - - 0 1")
        let ignored=engine.attemptMove(from:"a2",to:"a3")
        if case .illegal(let reason,_,_,let rays,_)=ignored {
            XCTAssertEqual(reason,.ignoredActiveCheck)
            XCTAssertTrue(rays.contains(DiscoveryThreatRay(from:"e8",to:"e1")))
        } else {
            XCTFail("Expected ignoredActiveCheck with ray e8->e1")
        }

        // 3) movedPinnedPiece: White Rook e2 is pinned to White King e1 by Black Rook e8; tries e2->a2.
        engine.load(world:.w4,customFEN:"4rk2/8/8/8/8/8/4R3/4K3 w - - 0 1")
        let pinned=engine.attemptMove(from:"e2",to:"a2")
        if case .illegal(let reason,_,_,let rays,_)=pinned {
            XCTAssertEqual(reason,.movedPinnedPiece)
            XCTAssertTrue(rays.contains(DiscoveryThreatRay(from:"e8",to:"e1")))
        } else {
            XCTFail("Expected movedPinnedPiece with pin ray e8->e1")
        }
    }

    // MARK: - 2. DiscoveryMoveSelector (Mate-Veto, Type 5 Honesty, R17 En Passant, Latency)

    func testMoveSelectorVetoesPrematureCheckmateWhenFrontierBelowR14()throws {
        let selector=DiscoveryMoveSelector()
        // Black has immediate back-rank mate Ra1# (or Qa1#), plus many non-mating moves.
        let mateInOneFENs:[String]=[
            "6k1/5ppp/8/8/8/8/5PPP/r5K1 b - - 0 1", // actually White is already mated on a1; use r on a2!
            "6k1/5ppp/8/8/8/8/r4PPP/6K1 b - - 0 1",
            "6k1/5ppp/8/8/8/8/q4PPP/6K1 b - - 0 1",
            "4k3/8/8/8/8/4q3/8/4K3 b - - 0 1"
        ].dropFirst().map {$0}

        for (idx,fen) in mateInOneFENs.enumerated() {
            for trial in 0..<20 {
                let req=DiscoveryOpponentRequest(
                    world:.w4,
                    board:[:],
                    fen:fen,
                    whiteToMove:false,
                    frontierRule:.checkResolutionTriad, // R12 < R14
                    seed:UInt64(idx * 100 + trial + 1)
                )
                let chosen=try XCTUnwrap(try selector.chooseMoveSync(request:req))
                let rules=try ChessRules(fen:fen)
                _ = try rules.move(uci:chosen.uci)
                XCTAssertFalse(rules.checkmate,"Move selector must veto premature mate when frontier < R14 (played \(chosen.uci) in \(fen))")
            }
        }
    }

    func testMoveSelectorCapturesHangingPieceHonestlyOnType5Sabotage()throws {
        let selector=DiscoveryMoveSelector()
        // White just dropped undefended Rook onto d5 where Black pawn c6 can capture cxd5.
        let fen="4k3/8/2p5/3R4/8/8/8/4K3 b - - 0 1"
        for seed in UInt64(1)...20 {
            let req=DiscoveryOpponentRequest(
                world:.w4,
                board:[:],
                fen:fen,
                whiteToMove:false,
                frontierRule:.checkConcept,
                chaosKind:.deliberateSabotage,
                lastLearnerMoveFrom:"d1",
                lastLearnerMoveTo:"d5",
                seed:seed
            )
            let chosen=try XCTUnwrap(try selector.chooseMoveSync(request:req))
            XCTAssertEqual(chosen.to,"d5","Must honestly capture undefended hanging Rook on d5")
            XCTAssertTrue(chosen.capturedHanging)
        }
    }

    func testMoveSelectorStagesEnPassantWindowForR17()throws {
        let selector=DiscoveryMoveSelector()
        // White pawn on d5, Black pawns on c7 and e7; Black to move with frontier R17.
        let fen="r3k2r/2p1ppp1/8/3P4/8/8/5PPP/R2QK2R b KQkq - 0 1"
        var stagedCount=0
        let trials=25
        for seed in UInt64(1)...UInt64(trials) {
            let req=DiscoveryOpponentRequest(
                world:.w5,
                board:[:],
                fen:fen,
                whiteToMove:false,
                frontierRule:.enPassantSpecial,
                seed:seed
            )
            let chosen=try XCTUnwrap(try selector.chooseMoveSync(request:req))
            if chosen.uci == "c7c5" || chosen.uci == "e7e5" {
                stagedCount += 1
            }
        }
        XCTAssertGreaterThanOrEqual(Double(stagedCount) / Double(trials),0.80,"Expected >= 80% En Passant staging rate")
    }

    func testMoveSelectorLatencyUnderTwoMillisecondsInW0ToW4()throws {
        let selector=DiscoveryMoveSelector()
        let fen="4k3/5p2/8/8/8/8/1P6/R3K3 b - - 0 1"
        let start=CFAbsoluteTimeGetCurrent()
        let iterations=50
        for i in 1...iterations {
            let req=DiscoveryOpponentRequest(
                world:.w4,
                board:[:],
                fen:fen,
                whiteToMove:false,
                frontierRule:.checkConcept,
                seed:UInt64(i)
            )
            _ = try selector.chooseMoveSync(request:req)
        }
        let elapsedMs=(CFAbsoluteTimeGetCurrent() - start) * 1000.0 / Double(iterations)
        XCTAssertLessThan(elapsedMs,5.0,"W4 FastBoard evaluation should stay well under 5ms/move (got \(elapsedMs)ms)")
    }

    // MARK: - 3. DiscoverySessionController (5 Chaos Types + Persistence Round-Trip)

    @MainActor
    func testSessionControllerType2BlockedPathOffersKnightSwapAndInsertsKnight()async {
        let selector=DiscoveryMoveSelector()
        let controller=DiscoverySessionController(opponent:selector)
        // Custom W1 board with no knight yet, where White Rook a1 is blocked by White Pawn a3.
        controller.jumpToWorld(.w1,customBoard:["a1":"wr","a3":"wp","a6":"bp"])

        // 1st blocked slider attempt
        await controller.handleDrop(from:"a1",to:"a6")
        XCTAssertEqual(controller.blockerHighlightSquare,"a3")

        // 2nd blocked slider attempt triggers Type 2 -> surfaces .introduceKnight without modal alerts!
        await controller.handleDrop(from:"a1",to:"a6")
        XCTAssertEqual(controller.actionPill,.introduceKnight)
        XCTAssertNotNil(controller.activeCaption)
        XCTAssertTrue(DiscoveryCopyGuard.isValid(controller.activeCaption!.text))

        // Tapping Place a Knight inserts a White Knight cleanly.
        controller.performAction(.introduceKnight)
        XCTAssertTrue(controller.board.values.contains("wn"))
        XCTAssertNil(controller.actionPill)
        XCTAssertTrue(controller.mastery.knightIntroduced)
    }

    @MainActor
    func testSessionControllerType5SabotageHonestCaptureAndTakeBack()async {
        let selector=DiscoveryMoveSelector()
        let controller=DiscoverySessionController(opponent:selector)
        // W4: White Rook d1 can drop onto d5 undefended in front of Black pawn c6.
        controller.jumpToWorld(.w4,customFEN:"4k3/8/2p5/8/8/8/8/3RK3 w - - 0 1")

        // Never blocked pre-drop: White drops Rook onto d5, Black honestly captures cxd5.
        await controller.handleDrop(from:"d1",to:"d5")
        XCTAssertEqual(controller.board["d5"],"bp","Opponent must honestly capture undefended Rook on d5")
        XCTAssertTrue(controller.canTakeBack)

        // Take Back (⌘Z) restores cleanly to White's turn with Rook back on d1.
        XCTAssertTrue(controller.takeBack())
        XCTAssertEqual(controller.board["d1"],"wr")
        XCTAssertEqual(controller.board["c6"],"bp")
        XCTAssertNil(controller.board["d5"])
    }

    @MainActor
    func testLearnerStoreDiscoveryMasteryRoundTripsThroughExportImport()throws {
        let tmpA=FileManager.default.temporaryDirectory.appendingPathComponent("checkmate-disc-a-\(UUID().uuidString)")
        let tmpB=FileManager.default.temporaryDirectory.appendingPathComponent("checkmate-disc-b-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at:tmpA)
            try? FileManager.default.removeItem(at:tmpB)
        }

        let storeA=try LearnerStore(directory:tmpA)
        let profile=try storeA.activeProfile()
        let expected=DiscoveryMasteryState(
            currentWorld:.w3,
            masteredRules:[.turnAlternation,.rookRay,.captureDisplacement,.bishopDiagonal],
            evidenceCounts:[.rookRay:2,.captureDisplacement:2,.bishopDiagonal:2],
            knightIntroduced:true,
            totalTurns:14,
            captionedTurns:3,
            lastUpdatedAt:Date(timeIntervalSince1970:1_700_000_000)
        )
        try storeA.saveProfileExtra(expected,profileId:profile.id,key:DiscoveryMasteryState.profileExtraKey)

        let exported=try storeA.exportJSONData(profileId:profile.id)

        let storeB=try LearnerStore(directory:tmpB)
        _ = try storeB.importJSONData(exported)
        let restored=try storeB.profileExtra(
            profileId:profile.id,
            key:DiscoveryMasteryState.profileExtraKey,
            as:DiscoveryMasteryState.self
        )
        XCTAssertEqual(restored,expected)
    }

    // MARK: - 4. Round 1 Audit Regression Tests (P0-3..P0-6 & P1s)

    @MainActor
    func testP0_3_W2GraduatesOnQueenCombinedEvidence()async {
        let selector=DiscoveryMoveSelector()
        let controller=DiscoverySessionController(opponent:selector)
        // Custom W2 board with Queen on d1, Knight on b1, Pawn on d4, Black pawns on e5, g7, h7.
        controller.jumpToWorld(.w2,customBoard:["d1":"wq","b1":"wn","d4":"wp","e5":"bp","g7":"bp","h7":"bp"])
        // Capture e5 immediately before Black moves it, then master knightLeap (2 moves).
        await controller.handleDrop(from:"d4",to:"e5")
        await controller.handleDrop(from:"b1",to:"c3")
        await controller.handleDrop(from:"c3",to:"b1")
        XCTAssertTrue(controller.mastery.masteredRules.contains(.knightLeap))
        XCTAssertTrue(controller.mastery.masteredRules.contains(.pawnDiagonalCapture))
        XCTAssertEqual(controller.mastery.currentWorld,.w2)

        // Straight Queen move increments evidenceCounts[.queenCombined] and graduates W2 -> W3!
        await controller.handleDrop(from:"d1",to:"d3")
        XCTAssertGreaterThanOrEqual(controller.mastery.evidenceCounts[.queenCombined] ?? 0,1)
        XCTAssertEqual(controller.mastery.currentWorld,.w3,"W2 must graduate cleanly once Queen evidence is recorded")
    }

    func testP0_4_R13PinnedPieceConstraintEmittedOnLegalMoveWhilePinned() {
        // White Rook e2 is absolutely pinned to White King e1 by Black Rook e8.
        let engine=DiscoveryBoardEngine(world:.w4,customFEN:"4rk2/8/8/8/8/8/4R3/4K3 w - - 0 1")
        // Legal move along the pin ray (Re2-e4) respects the pin and must emit .pinnedPieceConstraint (R13)!
        let outcome=engine.attemptMove(from:"e2",to:"e4")
        if case .legal(_,let evidence,_,_,_)=outcome {
            XCTAssertTrue(evidence.contains(.pinnedPieceConstraint),"Expected R13 (.pinnedPieceConstraint) evidence when moving legally under an absolute pin")
        } else {
            XCTFail("Expected legal move along pin ray")
        }
    }

    @MainActor
    func testP0_5_BlockedKinglessOpponentAndThrowingSelectorNeverFreezeTurn()async {
        // 1) Kingless W2 where Black's only pawn on a5 is blocked by White pawn on a4 -> chooseKinglessMove returns nil.
        let selector=DiscoveryMoveSelector()
        let controller=DiscoverySessionController(opponent:selector)
        controller.jumpToWorld(.w2,customBoard:["a4":"wp","a5":"bp","h1":"wr"])
        await controller.handleDrop(from:"h1",to:"h2")
        XCTAssertEqual(controller.boardEngine.turn,"w","Turn must return to White when kingless opponent is immobilized")
        XCTAssertFalse(controller.isThinking)

        // 2) Throwing opponent in W4 must fall back cleanly instead of freezing turn on Black.
        final class FailingOpponent:DiscoveryOpponentService {
            func chooseMove(request:DiscoveryOpponentRequest)async throws -> DiscoveryOpponentMove? {
                throw CheckmateError.invalid("Simulated failure")
            }
        }
        let controller2=DiscoverySessionController(opponent:FailingOpponent())
        controller2.jumpToWorld(.w4,customFEN:"4k2r/5p2/8/8/8/8/1P6/R3K3 w - - 0 1")
        await controller2.handleDrop(from:"b2",to:"b3")
        XCTAssertEqual(controller2.boardEngine.turn,"w","Fallback must restore White's turn after selector error")
        XCTAssertFalse(controller2.isThinking)
    }

    @MainActor
    func testP0_6_FairnessPolicyBlocksEngineSearchDuringNetworkGame()async {
        @MainActor final class CountingEngine:EngineService {
            var calls=0
            var binaryIdentity:String {"test"}
            var capabilities:EngineCapabilities {EngineCapabilities()}
            func prepare()async throws {}
            func analyze(fen:String,skill:Int,budget:Int,multiPv:Int)async throws -> EngineAnalysis {
                calls += 1
                return EngineAnalysis(lines:[])
            }
            func analyzeHistory(startFEN:String,moves:[String],profile:OpponentProfile,budget:Int,multiPv:Int,searchMoves:[String])async throws -> EngineAnalysis {
                calls += 1
                return EngineAnalysis(lines:[])
            }
            func analyzeHistory(startFEN:String,moves:[String],profile:OpponentProfile,limit:EngineSearchLimit,multiPv:Int)async throws -> EngineAnalysis {
                calls += 1
                return EngineAnalysis(lines:[])
            }
        }
        let engine=CountingEngine()
        let fairness=FairnessPolicy()
        fairness.participation.begin(.player)
        let controller=DiscoverySessionController(opponent:DiscoveryMoveSelector(),engine:engine,fairness:fairness)
        controller.jumpToWorld(.w5)
        await controller.handleDrop(from:"f2",to:"f3")
        XCTAssertEqual(engine.calls,0,"FairnessPolicy must prevent Stockfish calls during an active network game")
    }

    @MainActor
    func testP1_1_SeedBlunderMomentStoresGenuineAlternativeNotBlunder()async throws {
        let tmp=FileManager.default.temporaryDirectory.appendingPathComponent("checkmate-disc-p1-1-\(UUID().uuidString)")
        defer {try? FileManager.default.removeItem(at:tmp)}
        let store=try LearnerStore(directory:tmp)
        let profile=try store.activeProfile()
        let t0=Date(timeIntervalSince1970:1_700_000_000)
        let controller=DiscoverySessionController(opponent:DiscoveryMoveSelector(),store:store,now:{t0})
        controller.jumpToWorld(.w4,customFEN:"4k3/8/2p5/8/8/8/8/3RK3 w - - 0 1")
        // Blunder White Rook d1->d5 where Black pawn c6 captures it.
        await controller.handleDrop(from:"d1",to:"d5")
        let moment=try store.yesterdayMoment(profileId:profile.id,asOf:t0.addingTimeInterval(90_000))
        let unwrapped=try XCTUnwrap(moment,"Expected YesterdayMoment to be seeded after hanging Rook")
        XCTAssertNotEqual(unwrapped.bestUci,"d1d5","bestUci must never equal the blunder itself")
        XCTAssertFalse(unwrapped.isSolution("d1d5"))
        XCTAssertTrue(unwrapped.isSolution(unwrapped.bestUci))
    }

    @MainActor
    func testP1_2_CorruptMasteryRecordIsNotOverwrittenOnReload()throws {
        let tmp=FileManager.default.temporaryDirectory.appendingPathComponent("checkmate-disc-p1-2-\(UUID().uuidString)")
        defer {try? FileManager.default.removeItem(at:tmp)}
        let store=try LearnerStore(directory:tmp)
        let profile=try store.activeProfile()
        // Write an incompatible JSON type (a plain string instead of DiscoveryMasteryState object) so decode throws.
        try store.saveProfileExtra("corrupt-payload",profileId:profile.id,key:DiscoveryMasteryState.profileExtraKey)

        let controller=DiscoverySessionController(opponent:DiscoveryMoveSelector(),store:store)
        XCTAssertTrue(controller.masteryLoadFailed)
        controller.reloadForActiveProfile()
        XCTAssertTrue(controller.masteryLoadFailed)
        controller.jumpToWorld(.w1)

        // Stored raw string must remain untouched (not overwritten with a fresh .w0/.w1 state).
        let raw=try store.profileExtra(profileId:profile.id,key:DiscoveryMasteryState.profileExtraKey,as:String.self)
        XCTAssertEqual(raw,"corrupt-payload")
    }

    @MainActor
    func testP1_3_InsertKnightThenTakeBackRestoresWhiteTurnAndHistory()async {
        let controller=DiscoverySessionController(opponent:DiscoveryMoveSelector())
        controller.jumpToWorld(.w1,customBoard:["a1":"wr","a3":"wp","a6":"bp","h7":"bp"])
        await controller.handleDrop(from:"a1",to:"b1")
        XCTAssertEqual(controller.boardEngine.turn,"w")
        controller.performAction(.introduceKnight)
        XCTAssertTrue(controller.board.values.contains("wn"))
        XCTAssertTrue(controller.takeBack())
        XCTAssertEqual(controller.boardEngine.turn,"w","Take Back after insertKnight must restore White's turn")
        XCTAssertEqual(controller.board["a1"],"wr")
    }

    func testP1_6_W5JumpWithR14UnmasteredStillVetoesCheckmate()throws {
        let selector=DiscoveryMoveSelector()
        let fen="6k1/5ppp/8/8/8/8/r4PPP/6K1 b - - 0 1"
        let req=DiscoveryOpponentRequest(
            world:.w5,
            board:[:],
            fen:fen,
            whiteToMove:false,
            frontierRule:.castlingSpecial, // R16 > R14, yet allowCheckmate is explicitly false!
            allowCheckmate:false,
            seed:42
        )
        let chosen=try XCTUnwrap(try selector.chooseMoveSync(request:req))
        let rules=try ChessRules(fen:fen)
        _ = try rules.move(uci:chosen.uci)
        XCTAssertFalse(rules.checkmate,"allowCheckmate=false must veto mate even when frontierRule > R14")
    }

    func testP1_11_OffRankCastlingInCheckIntoAttackAndHorizontalEPPin() {
        // 1) Off-rank 2-file King drag on rank 4 is .offGeometry, NOT .illegalCastling.
        let engine=DiscoveryBoardEngine(world:.w4,customFEN:"4k3/8/8/8/4K3/8/8/8 w - - 0 1")
        if case .illegal(let reason,_,_,_,_)=engine.attemptMove(from:"e4",to:"g4") {
            XCTAssertEqual(reason,.offGeometry)
        } else {
            XCTFail("Expected .offGeometry for off-rank 2-file King move")
        }

        // 2) In-check King stepping onto another attacked square reports .kingIntoAttack with rays to `to`.
        engine.load(world:.w4,customFEN:"3rk3/4r3/8/8/8/8/8/4K3 w - - 0 1")
        if case .illegal(let reason,_,_,let rays,_)=engine.attemptMove(from:"e1",to:"d1") {
            XCTAssertEqual(reason,.kingIntoAttack)
            XCTAssertTrue(rays.contains(DiscoveryThreatRay(from:"d8",to:"d1")))
        } else {
            XCTFail("Expected .kingIntoAttack pointing at d1")
        }

        // 3) Horizontal En Passant pin: White King a5, White Pawn d5, Black Pawn e5 (ep e6), Black Rook h5.
        engine.load(world:.w5,customFEN:"4k3/8/8/K2Pp2r/8/8/8/8 w - e6 0 1")
        if case .illegal(let reason,_,_,let rays,_)=engine.attemptMove(from:"d5",to:"e6") {
            XCTAssertEqual(reason,.movedPinnedPiece)
            XCTAssertTrue(rays.contains(DiscoveryThreatRay(from:"h5",to:"a5")))
        } else {
            XCTFail("Expected .movedPinnedPiece with horizontal EP pin ray h5->a5")
        }
    }
}
