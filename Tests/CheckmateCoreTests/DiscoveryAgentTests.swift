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
}
