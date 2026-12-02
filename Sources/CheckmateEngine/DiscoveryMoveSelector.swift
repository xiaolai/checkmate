import CheckmateAssets
import CheckmateDomain
import CheckmateRules
import Foundation

/// Pedagogical Move Selector for the Discovery Agent (`W0–W6`).
/// - `W0–W3` (kingless): pure-Swift micro-board evaluator (`< 0.5 ms`).
/// - `W4` (4–7 pieces, Kings present): pure-Swift `FastBoard` 1–2 ply pedagogical scoring (`< 0.5 ms`).
/// - `W5–W6` (10–32 pieces): optional Stockfish `multiPv: 6` (`.nodes(12_000)`) candidate generation re-ranked by `U(m)`,
///   falling back cleanly to pure-Swift `FastBoard` when offline or in unit tests.
public final class DiscoveryMoveSelector:DiscoveryOpponentService,@unchecked Sendable {
    private static let pieceValueCp:[Character:Int]=["p":100,"n":320,"b":330,"r":500,"q":900,"k":20_000]

    public init() {}

    public func chooseMove(request:DiscoveryOpponentRequest)async throws -> DiscoveryOpponentMove? {
        try Task.checkCancellation()
        if !request.world.usesStandardRules || request.fen == nil {
            return chooseKinglessMove(request:request)
        }
        guard let fen=request.fen else {return nil}
        let preferred=request.preferredUCIs.flatMap {$0.isEmpty ? nil : Set($0)}
        return try chooseStandardMove(request:request,fen:fen,preferredUCIs:preferred)
    }

    /// Synchronous pure-Swift selector for `W0–W4` and calibration harnesses (`< 1 ms`).
    public func chooseMoveSync(request:DiscoveryOpponentRequest)throws -> DiscoveryOpponentMove? {
        if !request.world.usesStandardRules || request.fen == nil {
            return chooseKinglessMove(request:request)
        }
        guard let fen=request.fen else {return nil}
        let preferred=request.preferredUCIs.flatMap {$0.isEmpty ? nil : Set($0)}
        return try chooseStandardMove(request:request,fen:fen,preferredUCIs:preferred)
    }

    /// Computes a stronger legal alternative move from `fen` excluding `excludingUci` for `YesterdayMoment` seeding (P1-1).
    public func bestAlternativeMove(fen:String,excludingUci:String)->(uci:String,san:String)? {
        guard let state=try? FastBoard(fen:fen),let rules=try? ChessRules(fen:fen) else {return nil}
        let allLegal=state.legalMoves().filter {$0.uci != excludingUci}
        guard !allLegal.isEmpty else {return nil}

        var bestMove:FastMove?=nil
        var bestScore=Int.min
        for m in allLegal {
            var after=state;after.apply(m)
            // 1-ply minimax (opponent best static reply) so we never recommend another immediate blunder.
            let replies=after.legalMoves()
            let score:Int
            if replies.isEmpty {
                score = after.isKingInCheck(white:after.whiteToMove) ? 50_000 : 0
            } else {
                var worstForMover=Int.max
                for r in replies {
                    var afterReply=after;afterReply.apply(r)
                    let eval=afterReply.staticEvalForSideToMove()
                    if eval < worstForMover {worstForMover=eval}
                }
                score=worstForMover
            }
            if score > bestScore {
                bestScore=score
                bestMove=m
            }
        }
        guard let chosen=bestMove,chosen.uci != excludingUci else {return nil}
        let matching=rules.moves().first {$0.uci == chosen.uci}
        guard let rec=matching else {return nil}
        return (rec.uci,rec.san)
    }

    // MARK: - Kingless Micro-World Selector (W0–W3)

    private func chooseKinglessMove(request:DiscoveryOpponentRequest)->DiscoveryOpponentMove? {
        let board=request.board
        let side:Character = request.whiteToMove ? "w" : "b"
        let learnerSide:Character = side == "w" ? "b" : "w"

        var candidates:[(from:String,to:String,promotion:String?)]=[]
        for (sq,piece) in board where piece.first == side {
            for to in DiscoveryBoardEngine.kinglessLegalDestinations(from:sq,board:board) {
                if piece.last == "p",let (_,r)=TrainingGeometry.coordinates(to),
                   (side == "w" && r == 7) || (side == "b" && r == 0) {
                    candidates.append((sq,to,"q"))
                } else {
                    candidates.append((sq,to,nil))
                }
            }
        }
        guard !candidates.isEmpty else {return nil}

        let learnerPieceCount=board.values.filter {$0.first == learnerSide}.count
        var rng=DiscoveryRNG(seed:request.seed == 0 ? 0xD15C_07E5_1337 : request.seed)
        var best:(move:(from:String,to:String,promotion:String?),score:Int,staged:DiscoveryRuleID?,capturedHanging:Bool)?

        for cand in candidates {
            var next=board
            let movingPiece=board[cand.from] ?? "\(side)p"
            let captured=board[cand.to]
            next.removeValue(forKey:cand.from)
            next[cand.to]=cand.promotion.map {"\(side)\($0)"} ?? movingPiece

            var score=0
            var staged:DiscoveryRuleID?=nil
            var capturedHanging=false

            // 1. Consequence (Type 5 / undefended >=300cp piece on lastLearnerMoveTo): honest capture!
            if let lastTo=request.lastLearnerMoveTo,cand.to == lastTo,
               let target=captured,target.first == learnerSide {
                let targetVal=Self.pieceValueCp[target.last ?? "p"] ?? 100
                let defenders=TrainingGeometry.defenders(of:lastTo,board:board)
                let wouldWipeOut = learnerPieceCount <= 1
                if targetVal >= 300 && defenders.isEmpty && !wouldWipeOut {
                    score += 1000
                    capturedHanging=true
                } else if request.chaosKind == .deliberateSabotage && !wouldWipeOut {
                    score += 900
                    capturedHanging=true
                }
            }

            // Avoid wiping out the learner's sole piece in W0–W3 unless forced.
            if captured != nil && learnerPieceCount <= 1 {
                score -= 700
            }

            // 2. RuleStage(m, frontierRule)
            let ruleBonus=kinglessRuleStageBonus(
                after:next,
                movedTo:cand.to,
                movingPiece:movingPiece,
                learnerSide:learnerSide,
                frontierRule:request.frontierRule
            )
            if ruleBonus > 0 {
                score += ruleBonus
                staged=request.frontierRule
            }

            // 3. Counter-Chaos (Type 4: Aimless Shuffling) -> force clean contact / en prise target.
            if request.chaosKind == .aimlessShuffling {
                let learnerAttackers=TrainingGeometry.attackers(of:cand.to,color:learnerSide,board:next)
                let oppDefenders=TrainingGeometry.defenders(of:cand.to,board:next)
                if !learnerAttackers.isEmpty && oppDefenders.isEmpty {
                    score += 400
                } else if !learnerAttackers.isEmpty {
                    score += 220
                }
            }

            // 4. Naturalness + deterministic tie-break
            if let (_,r)=TrainingGeometry.coordinates(cand.to) {
                score += (side == "b" ? (7 - r) : r) * 6
            }
            score += Int(rng.next() % 17)

            if best == nil || score > best!.score {
                best=(cand,score,staged,capturedHanging)
            }
        }

        guard let chosen=best else {return nil}
        let uci=chosen.move.from + chosen.move.to + (chosen.move.promotion ?? "")
        return DiscoveryOpponentMove(
            from:chosen.move.from,
            to:chosen.move.to,
            promotion:chosen.move.promotion,
            uci:uci,
            san:nil,
            stagedRule:chosen.staged,
            capturedHanging:chosen.capturedHanging,
            isCheck:false
        )
    }

    private func kinglessRuleStageBonus(
        after:Position,
        movedTo:String,
        movingPiece:String,
        learnerSide:Character,
        frontierRule:DiscoveryRuleID
    )->Int {
        guard let (tf,tr)=TrainingGeometry.coordinates(movedTo) else {return 0}
        let learnerSquares=after.filter {$0.value.first == learnerSide}
        switch frontierRule {
        case .turnAlternation,.rookRay,.captureDisplacement:
            // Place target on open orthogonal rank/file 2–4 squares from learner's Rook.
            for (sq,p) in learnerSquares where p.last == "r" {
                guard let (rf,rr)=TrainingGeometry.coordinates(sq) else {continue}
                let dist=max(abs(tf - rf),abs(tr - rr))
                if (rf == tf || rr == tr) && (2...4).contains(dist) && TrainingGeometry.attacks(from:sq,board:after).contains(movedTo) {
                    return 350
                }
            }
            return 0
        case .bishopDiagonal:
            // Prefer landing on the exact square color of learner's Bishop, 2–4 diagonals away.
            for (sq,p) in learnerSquares where p.last == "b" {
                guard let (bf,br)=TrainingGeometry.coordinates(sq) else {continue}
                let sameColor = ((bf + br) & 1) == ((tf + tr) & 1)
                let dist=max(abs(tf - bf),abs(tr - br))
                if abs(tf - bf) == abs(tr - br) && (2...4).contains(dist) && TrainingGeometry.attacks(from:sq,board:after).contains(movedTo) {
                    return 380
                }
                if sameColor {return 140}
            }
            return 0
        case .pawnForward,.pawnDiagonalCapture:
            // Place enemy pawn diagonally adjacent ahead of a learner pawn.
            let dir = learnerSide == "w" ? 1 : -1
            for (sq,p) in learnerSquares where p.last == "p" {
                guard let (pf,pr)=TrainingGeometry.coordinates(sq) else {continue}
                if abs(tf - pf) == 1 && tr == pr + dir {
                    return 360
                }
            }
            return 0
        case .knightLeap:
            // Encourage stepping a pawn to create a wall or leaving two enemy pieces in a Knight fork geometry.
            var bonus=0
            if movingPiece.last == "p" {
                for (sq,p) in learnerSquares where p.last == "n" || p.last == "p" {
                    guard let (lf,lr)=TrainingGeometry.coordinates(sq) else {continue}
                    if lf == tf && abs(tr - lr) == 1 {bonus += 200}
                }
            }
            // Check if learner's Knight has a 2-target fork landing square.
            if let (nSq,_)=learnerSquares.first(where:{$0.value.last == "n"}) {
                for land in DiscoveryBoardEngine.kinglessLegalDestinations(from:nSq,board:after) {
                    var hyp=after
                    hyp.removeValue(forKey:nSq)
                    hyp[land]="\(learnerSide)n"
                    let targets=TrainingGeometry.attacks(from:land,board:hyp).filter {hyp[$0]?.first != nil && hyp[$0]?.first != learnerSide}
                    if targets.count >= 2 {
                        bonus += 320
                        break
                    }
                }
            }
            return bonus
        case .pawnPromotion:
            // Keep at least one learner pawn file semi-open.
            for (sq,p) in learnerSquares where p.last == "p" {
                guard let (pf,pr)=TrainingGeometry.coordinates(sq) else {continue}
                if tf != pf || tr <= pr {return 180}
            }
            return 0
        default:
            return 0
        }
    }

    // MARK: - Full-Rule Selector (W4–W6 via FastBoard + optional Stockfish multiPv re-ranking)

    private func chooseStandardMove(
        request:DiscoveryOpponentRequest,
        fen:String,
        preferredUCIs:Set<String>?
    )throws -> DiscoveryOpponentMove? {
        let state=try FastBoard(fen:fen)
        let allLegal=state.legalMoves()
        guard !allLegal.isEmpty else {return nil}

        // Score across allLegal so R11/R12/R13/R15/R17 staging moves are never discarded when outside Stockfish multiPv;
        // moves in `preferredUCIs` receive a naturalness bonus below (P1-7).
        let epTargetFileSet=learnerFifthRankPawnFiles(state:state)
        let lastToIdx=request.lastLearnerMoveTo.flatMap {FastBoard.parseSq($0)}
        let pool=allLegal

        // Hard SafetyGate #1: Veto premature checkmate and forced mate-in-1 whenever R14 is unmastered (P1-6).
        let vetoMate = !request.allowCheckmate
        let safePool:[FastMove]
        if vetoMate {
            let nonMating=pool.filter {m in
                var next=state;next.apply(m)
                let isImmediateMate = next.isKingInCheck(white:next.whiteToMove) && !next.hasAnyLegalMove()
                return !isImmediateMate
            }
            if !nonMating.isEmpty {
                // Also avoid moves that force mate-in-1 (every learner reply allows an immediate opponent checkmate).
                let nonForcedMate=nonMating.filter {m in
                    var next=state;next.apply(m)
                    return !isForcedMateInOne(afterOpponentMove:next)
                }
                safePool = nonForcedMate.isEmpty ? nonMating : nonForcedMate
            } else {
                safePool=pool
            }
        } else {
            safePool=pool
        }

        var rng=DiscoveryRNG(seed:request.seed == 0 ? 0xD15C_07E5_BEEF : request.seed)
        var best:(move:FastMove,score:Int,staged:DiscoveryRuleID?,capturedHanging:Bool,isCheck:Bool)?

        for m in safePool {
            var next=state;next.apply(m)
            let givesCheck=next.isKingInCheck(white:next.whiteToMove)
            let isStalemate = !givesCheck && !next.hasAnyLegalMove()

            var score=0
            var staged:DiscoveryRuleID?=nil
            var capturedHanging=false

            // Avoid accidental stalemate unless staging R15.
            if isStalemate && request.frontierRule != .stalemateDraw {
                score -= 500
            }

            // Hard SafetyGate #2 / Consequence: 100% honest capture on >= 300cp undefended lastLearnerMoveTo.
            if let targetIdx=lastToIdx,m.to == targetIdx {
                let targetPiece=state.squares[targetIdx]
                let targetVal=FastBoard.pieceVal(targetPiece)
                let isUndefended = !state.isAttacked(targetIdx,byWhite:!state.whiteToMove)
                if targetVal >= 300 && (isUndefended || request.chaosKind == .deliberateSabotage) {
                    score += 1200
                    capturedHanging=true
                } else if request.chaosKind == .deliberateSabotage && targetVal >= 100 {
                    score += 1000
                    capturedHanging=true
                }
            }

            // RuleStage(m, frontierRule)
            let ruleBonus=standardRuleStageBonus(
                before:state,
                move:m,
                after:next,
                givesCheck:givesCheck,
                frontierRule:request.frontierRule,
                learnerFifthRankFiles:epTargetFileSet
            )
            if ruleBonus > 0 {
                score += ruleBonus
                staged=request.frontierRule
            }

            // Counter-Chaos (Type 4: Aimless Shuffling)
            if request.chaosKind == .aimlessShuffling {
                let attackedByLearner=next.isAttacked(m.to,byWhite:next.whiteToMove)
                let defendedByOpp=next.isAttacked(m.to,byWhite:!next.whiteToMove)
                if attackedByLearner && !defendedByOpp {
                    score += 400
                } else if givesCheck {
                    score += 250
                }
            }

            // Naturalness: mild static eval + bonus for Stockfish multiPv candidates so moves look like real chess.
            if let preferred=preferredUCIs,preferred.contains(m.uci) {
                score += 120
            }
            let eval = -next.staticEvalForSideToMove()
            score += max(-150,min(150,eval / 4))
            score += Int(rng.next() % 13)

            if best == nil || score > best!.score {
                best=(m,score,staged,capturedHanging,givesCheck)
            }
        }

        guard let chosen=best else {return nil}
        let uci=chosen.move.uci
        let from=FastBoard.sqName(chosen.move.from)
        let to=FastBoard.sqName(chosen.move.to)
        let promo:String? = uci.count == 5 ? String(uci.suffix(1)) : nil
        return DiscoveryOpponentMove(
            from:from,
            to:to,
            promotion:promo,
            uci:uci,
            san:nil,
            stagedRule:chosen.staged,
            capturedHanging:chosen.capturedHanging,
            isCheck:chosen.isCheck
        )
    }

    private func standardRuleStageBonus(
        before:FastBoard,
        move:FastMove,
        after:FastBoard,
        givesCheck:Bool,
        frontierRule:DiscoveryRuleID,
        learnerFifthRankFiles:Set<Int>
    )->Int {
        switch frontierRule {
        case .checkConcept,.checkResolutionTriad:
            guard givesCheck else {return 0}
            let evasions=after.legalMoves()
            guard evasions.count >= 2 else {return -200}
            var bonus=450
            let hasNonKingEvasion=evasions.contains {abs(after.squares[$0.from]) != 6}
            let hasKingEvasion=evasions.contains {abs(after.squares[$0.from]) == 6}
            if hasNonKingEvasion && hasKingEvasion {bonus += 180}
            return bonus

        case .pinnedPieceConstraint:
            guard !givesCheck else {return 0}
            return createsCleanPin(after:after,movedTo:move.to) ? 420 : 0

        case .castlingSpecial:
            // Preserve White's kingside castling path (f1=5, g1=6) when still castling-eligible.
            if (before.castling & 1) != 0 {
                let attacksPath = after.isAttacked(5,byWhite:false) || after.isAttacked(6,byWhite:false)
                return attacksPath ? -250 : 120
            }
            return 0

        case .enPassantSpecial:
            if isEnPassantStagingPush(move:move,state:before,learnerFifthRankFiles:learnerFifthRankFiles) {
                return 600
            }
            return 0

        case .stalemateDraw:
            let evasions=after.legalMoves()
            if !givesCheck && evasions.count <= 2 {return 300}
            return 0

        default:
            return 0
        }
    }

    /// Files where the learner (opponent of side-to-move) holds a pawn on the 5th rank (rank 4 for White, rank 3 for Black).
    private func learnerFifthRankPawnFiles(state:FastBoard)->Set<Int> {
        let learnerWhite = !state.whiteToMove
        let targetRank = learnerWhite ? 4 : 3
        let targetPiece:Int8 = learnerWhite ? 1 : -1
        var files:Set<Int>=[]
        for f in 0..<8 {
            if state.squares[targetRank * 8 + f] == targetPiece {
                files.insert(f)
            }
        }
        return files
    }

    /// True if `move` is a 2-square pawn push landing directly beside a learner pawn on the 5th rank!
    private func isEnPassantStagingPush(move:FastMove,state:FastBoard,learnerFifthRankFiles:Set<Int>)->Bool {
        guard !learnerFifthRankFiles.isEmpty else {return false}
        let piece=state.squares[move.from]
        guard abs(piece) == 1,abs(move.to - move.from) == 16 else {return false}
        let file=move.to & 7
        return learnerFifthRankFiles.contains(file - 1) || learnerFifthRankFiles.contains(file + 1)
    }

    /// Checks whether the piece just moved to `movedTo` aligns with the learner's King with exactly 1 learner piece in between.
    private func createsCleanPin(after:FastBoard,movedTo:Int)->Bool {
        let piece=after.squares[movedTo]
        let kind=abs(piece)
        guard kind == 3 || kind == 4 || kind == 5 else {return false}
        let learnerWhite=after.whiteToMove
        let kingSq=after.kingSquare(white:learnerWhite)
        guard kingSq >= 0 else {return false}
        let mf=movedTo & 7,mr=movedTo >> 3
        let kf=kingSq & 7,kr=kingSq >> 3
        let df=kf - mf,dr=kr - mr
        let straight = (df == 0 && dr != 0) || (dr == 0 && df != 0)
        let diagonal = abs(df) == abs(dr) && df != 0
        if kind == 4 && !straight {return false}
        if kind == 3 && !diagonal {return false}
        if kind == 5 && !straight && !diagonal {return false}

        let stepF = df == 0 ? 0 : (df > 0 ? 1 : -1)
        let stepR = dr == 0 ? 0 : (dr > 0 ? 1 : -1)
        var f=mf + stepF,r=mr + stepR
        var betweenLearner=0,betweenOpp=0
        while f != kf || r != kr {
            let p=after.squares[r * 8 + f]
            if p != 0 {
                if (learnerWhite && p > 0) || (!learnerWhite && p < 0) {betweenLearner += 1}
                else {betweenOpp += 1}
            }
            f += stepF;r += stepR
        }
        return betweenLearner == 1 && betweenOpp == 0
    }

    /// True if every legal learner reply from `afterOpponentMove` allows the opponent an immediate checkmate on the next move.
    private func isForcedMateInOne(afterOpponentMove state:FastBoard)->Bool {
        let learnerReplies=state.legalMoves()
        // Bounded check so latency stays < 2ms; forced mate-in-1 typically occurs with few legal evasions.
        guard !learnerReplies.isEmpty,learnerReplies.count <= 8 else {return false}
        for reply in learnerReplies {
            var afterReply=state;afterReply.apply(reply)
            let oppResponses=afterReply.legalMoves()
            let hasImmediateMate=oppResponses.contains {opp in
                var afterOpp=afterReply;afterOpp.apply(opp)
                return afterOpp.isKingInCheck(white:afterOpp.whiteToMove) && !afterOpp.hasAnyLegalMove()
            }
            if !hasImmediateMate {return false}
        }
        return true
    }
}

private struct DiscoveryRNG {
    var state:UInt64
    init(seed:UInt64) {self.state=seed}
    mutating func next()->UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z=state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
