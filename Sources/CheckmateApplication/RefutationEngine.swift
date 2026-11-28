import CheckmateAssets
import CheckmateDomain
import CheckmateRules
import CheckmateSupport
import Foundation

/// Unified visual refutation generator across Stage 0–4 (F-08).
/// Given the board state immediately after a learner's mistake, produces a 100% legal
/// 1–2 move opponent punishment sequence (hanging piece capture, immediate checkmate,
/// or Stockfish 19 fixed-node refutation) for live board playback.
@MainActor public final class RefutationEngine:RefutationService {
    private let engine:EngineService?
    private let fairness:FairnessPolicy
    private static let pieceValue:[String:Int]=["p":1,"n":3,"b":3,"r":5,"q":9,"k":100]

    public init(engine:EngineService?,fairness:FairnessPolicy) {
        self.engine=engine
        self.fairness=fairness
    }

    /// Computes a 100% legal 1–2 move refutation from `fenAfterWrongMove` (with the opponent to move).
    public func refute(fenAfterWrongMove:String,movedTo:String?=nil)async throws -> RefutationResult? {
        let rules=try ChessRules(fen:fenAfterWrongMove)
        let outcomes=try rules.moveOutcomes()
        guard !outcomes.isEmpty else {return nil}

        // 1. Instant deterministic mate-in-1 refutation (<1 ms).
        if let mate=outcomes.first(where:{$0.checkmate}) {
            return RefutationResult(
                movesUci:[mate.uci],
                movesSan:[mate.san],
                threatSquare:mate.to,
                reason:String(localized:"That allows checkmate on the spot.",bundle:.checkmate)
            )
        }

        // 2. Instant deterministic capture of the piece the learner just dropped onto `movedTo`.
        if let movedTo {
            let capturesOnMoved=outcomes.filter {$0.to == movedTo && $0.captured != nil}
            if let cheapest=capturesOnMoved.min(by:{(Self.pieceValue[$0.piece] ?? 5) < (Self.pieceValue[$1.piece] ?? 5)}) {
                // Verify capture wins material or takes an undefended piece.
                let afterRules=try ChessRules(fen:cheapest.after)
                let recaps=try afterRules.legalMoves().filter {$0.to == movedTo}
                let victimVal=Self.pieceValue[cheapest.captured ?? "p"] ?? 1
                let attackerVal=Self.pieceValue[cheapest.piece] ?? 1
                if recaps.isEmpty || victimVal > attackerVal {
                    return RefutationResult(
                        movesUci:[cheapest.uci],
                        movesSan:[cheapest.san],
                        threatSquare:movedTo,
                        reason:String(localized:"The opponent captures that piece right away.",bundle:.checkmate)
                    )
                }
            }
        }

        // 3. Deterministic Stockfish 19 fixed-node search (strictly guarded by FairnessPolicy).
        if let engine {
            try fairness.requireEngineHelp()
            let analysis=try await engine.analyzeHistory(
                startFEN:fenAfterWrongMove,
                moves:[],
                profile:.skill(20),
                limit:.nodes(30_000),
                multiPv:1,
                searchMoves:[]
            )
            if let bestLine=analysis.lines.first,!bestLine.pv.isEmpty {
                let pvUci=Array(bestLine.pv.prefix(2))
                let pvSan=Array(bestLine.san.prefix(2))
                // Re-verify every returned refutation move is 100% legal on ChessRules (G-TRUTH-02).
                let verify=try ChessRules(fen:fenAfterWrongMove)
                var verifiedUci:[String]=[]
                var verifiedSan:[String]=[]
                for uci in pvUci {
                    let rec=try verify.move(uci:uci)
                    verifiedUci.append(rec.uci)
                    verifiedSan.append(rec.san)
                }
                if !verifiedUci.isEmpty {
                    let target=String(verifiedUci[0].dropFirst(2).prefix(2))
                    let reason:String
                    if bestLine.score.kind == "mate" {
                        reason=String(localized:"The opponent escapes or counter-attacks decisively.",bundle:.checkmate)
                    } else if verifiedSan.first?.contains("x") == true {
                        reason=String(localized:"The opponent wins material with that reply.",bundle:.checkmate)
                    } else {
                        reason=String(localized:"The opponent sidesteps the threat cleanly.",bundle:.checkmate)
                    }
                    return RefutationResult(movesUci:verifiedUci,movesSan:verifiedSan.isEmpty ? pvSan : verifiedSan,threatSquare:target,reason:reason)
                }
            }
        }

        // 4. Pure-rules fallback (when engine is offline/nil in isolated tests): pick highest-value capture or check, else first legal escape.
        if let bestCap=outcomes.filter({$0.captured != nil}).max(by:{(Self.pieceValue[$0.captured ?? "p"] ?? 0) < (Self.pieceValue[$1.captured ?? "p"] ?? 0)}) {
            return RefutationResult(
                movesUci:[bestCap.uci],
                movesSan:[bestCap.san],
                threatSquare:bestCap.to,
                reason:String(localized:"The opponent captures material in reply.",bundle:.checkmate)
            )
        }
        let escape=outcomes.first(where:{$0.check}) ?? outcomes[0]
        return RefutationResult(
            movesUci:[escape.uci],
            movesSan:[escape.san],
            threatSquare:escape.to,
            reason:String(localized:"The opponent escapes the attack.",bundle:.checkmate)
        )
    }
}
