import CheckmateAssets
import CheckmateDomain
import Foundation

/// Exact retrograde KPK (White King + White Pawn vs Black King) theoretical oracle (F-18, G-TRUTH-05).
/// Computes the complete 393,216-state exact Win/Draw tablebase on first access in pure Swift (~60ms)
/// and caches it in memory for instant O(1) lookups and optimal move selection.
public final class KPKRetrogradeTable {
    public enum Outcome:UInt8,Equatable,Sendable {
        case unknown=0
        case win=1    // White wins (side to move wins if White, loses if Black)
        case draw=2   // Theoretical draw
    }

    /// Singleton exact tablebase (built lazily once per process).
    public static let shared=KPKRetrogradeTable()

    /// Indexed by `(turnBit * 196608) + (pawnIndex * 4096) + (wk * 64) + bk`
    /// where `turnBit = 0` (White to move) or `1` (Black to move),
    /// `pawnIndex = (pawnSq - 8)` in `0..<48` (ranks 2..7), `wk, bk` in `0..<64`.
    private let table:[UInt8]
    private static let pawnStates=48
    private static let totalStates=2 * 48 * 64 * 64

    private init() {
        var result=Array<UInt8>(repeating:0,count:Self.totalStates)
        // 0=unknown, 1=White wins, 2=Draw (resolved at end)
        func idx(_ turn:Int,_ pIdx:Int,_ wk:Int,_ bk:Int)->Int {
            ((turn * 48 + pIdx) * 64 + wk) * 64 + bk
        }
        @inline(__always) func kingsAdjacent(_ a:Int,_ b:Int)->Bool {
            abs((a & 7) - (b & 7)) <= 1 && abs((a >> 3) - (b >> 3)) <= 1
        }
        @inline(__always) func pawnAttacks(_ pSq:Int,_ sq:Int)->Bool {
            let pf=pSq & 7,pr=pSq >> 3
            let sf=sq & 7,sr=sq >> 3
            return sr == pr + 1 && abs(sf - pf) == 1
        }
        @inline(__always) func kingNeighbors(_ sq:Int)->[Int] {
            let f=sq & 7,r=sq >> 3
            var out:[Int]=[]
            out.reserveCapacity(8)
            for dr in -1...1 {
                let nr=r + dr
                guard (0..<8).contains(nr) else {continue}
                for df in -1...1 where !(df == 0 && dr == 0) {
                    let nf=f + df
                    if (0..<8).contains(nf) {out.append(nr * 8 + nf)}
                }
            }
            return out
        }

        let kMoves:[[Int]]=(0..<64).map {kingNeighbors($0)}

        // 1. Seed immediate terminal wins and draws (promotion on rank 8 or pawn capture).
        var changed=true
        // Pre-seed promotions (white to move, pawn on rank 7 -> pawnSq in 48..55, pIdx in 40..47)
        for pIdx in 40..<48 {
            let pSq=pIdx + 8
            let promoSq=pSq + 8
            for wk in 0..<64 where wk != pSq {
                for bk in 0..<64 where bk != pSq && bk != wk && !kingsAdjacent(wk,bk) {
                    // White to move: legal if BK not in check by pawn
                    if !pawnAttacks(pSq,bk) && wk != promoSq && bk != promoSq {
                        // Pawn promotes to Queen on promoSq! White wins unless BK can immediately capture undefended queen.
                        let bkCanCapture = kingsAdjacent(bk,promoSq) && !kingsAdjacent(wk,promoSq)
                        if !bkCanCapture {
                            result[idx(0,pIdx,wk,bk)]=1
                        }
                    }
                }
            }
        }

        // Pre-seed Black-to-move immediate pawn captures or stalemate -> Draw!
        for pIdx in 0..<48 {
            let pSq=pIdx + 8
            for wk in 0..<64 where wk != pSq {
                for bk in 0..<64 where bk != pSq && bk != wk && !kingsAdjacent(wk,bk) {
                    var hasLegal=false
                    var canCapturePawn=false
                    for nb in kMoves[bk] {
                        if kingsAdjacent(nb,wk) {continue}
                        if nb == pSq {
                            // BK can capture pawn if WK does not defend it.
                            canCapturePawn=true
                            hasLegal=true
                            break
                        }
                        if pawnAttacks(pSq,nb) {continue}
                        hasLegal=true
                    }
                    if canCapturePawn || !hasLegal {
                        // Draw by capturing pawn (insufficient material) or stalemate (unless in check, which cannot be checkmate with only K+P vs K).
                        result[idx(1,pIdx,wk,bk)]=2
                    }
                }
            }
        }

        // 2. Retrograde fixed-point propagation until convergence.
        var iterations=0
        while changed && iterations < 64 {
            changed=false
            iterations += 1

            // White to move (turn = 0): WIN if ANY legal move reaches a Black-to-move WIN (1).
            // DRAW if ALL legal moves reach a Black-to-move DRAW (2).
            for pIdx in 0..<48 {
                let pSq=pIdx + 8
                let pr=pSq >> 3
                for wk in 0..<64 where wk != pSq {
                    for bk in 0..<64 where bk != pSq && bk != wk && !kingsAdjacent(wk,bk) {
                        if pawnAttacks(pSq,bk) {continue} // illegal WTM position
                        let id=idx(0,pIdx,wk,bk)
                        if result[id] != 0 {continue}

                        var allDraw=true
                        var foundWin=false

                        // King moves
                        for nwk in kMoves[wk] {
                            if nwk == pSq || kingsAdjacent(nwk,bk) {continue}
                            let child=result[idx(1,pIdx,nwk,bk)]
                            if child == 1 {foundWin=true;break}
                            if child != 2 {allDraw=false}
                        }

                        // Pawn single step (and double step from rank 2)
                        if !foundWin {
                            let one=pSq + 8
                            if one != wk && one != bk {
                                if pr < 6 {
                                    let child=result[idx(1,pIdx + 8,wk,bk)]
                                    if child == 1 {foundWin=true}
                                    else if child != 2 {allDraw=false}
                                    if !foundWin && pr == 1 {
                                        let two=pSq + 16
                                        if two != wk && two != bk {
                                            let child2=result[idx(1,pIdx + 16,wk,bk)]
                                            if child2 == 1 {foundWin=true}
                                            else if child2 != 2 {allDraw=false}
                                        }
                                    }
                                } else {
                                    // Promotion already handled above; if not marked win, BK captures queen -> draw.
                                }
                            }
                        }

                        if foundWin {
                            result[id]=1;changed=true
                        } else if allDraw {
                            result[id]=2;changed=true
                        }
                    }
                }
            }

            // Black to move (turn = 1): DRAW if ANY legal move reaches a White-to-move DRAW (2).
            // WIN (for White) if ALL legal moves reach a White-to-move WIN (1).
            for pIdx in 0..<48 {
                let pSq=pIdx + 8
                for wk in 0..<64 where wk != pSq {
                    for bk in 0..<64 where bk != pSq && bk != wk && !kingsAdjacent(wk,bk) {
                        let id=idx(1,pIdx,wk,bk)
                        if result[id] != 0 {continue}

                        var allWin=true
                        var foundDraw=false
                        var legalCount=0
                        for nbk in kMoves[bk] {
                            if kingsAdjacent(nbk,wk) {continue}
                            if nbk == pSq {foundDraw=true;legalCount += 1;break}
                            if pawnAttacks(pSq,nbk) {continue}
                            legalCount += 1
                            let child=result[idx(0,pIdx,wk,nbk)]
                            if child == 2 {foundDraw=true;break}
                            if child != 1 {allWin=false}
                        }
                        if legalCount == 0 || foundDraw {
                            result[id]=2;changed=true
                        } else if allWin {
                            result[id]=1;changed=true
                        }
                    }
                }
            }
        }

        // Remaining unresolved states are theoretical draws (cycles / repetition).
        for i in 0..<Self.totalStates where result[i] == 0 {
            result[i]=2
        }
        self.table=result
    }

    /// Evaluates a standard KPK FEN (either White pawn or Black pawn, automatically mirrored).
    /// Returns `.win` if the pawn's side wins theoretically, `.draw` if it is a theoretical draw, or `nil` if not a KPK position.
    public func evaluate(fen:String)->Outcome? {
        guard let parsed=Self.extractKPK(fen:fen) else {return nil}
        let id=((parsed.turn * 48 + (parsed.pawnSq - 8)) * 64 + parsed.wk) * 64 + parsed.bk
        return Outcome(rawValue:table[id]) ?? .draw
    }

    /// Returns the optimal theoretical UCI move for either side in a KPK position (preserving Win for the pawn side, or preserving Draw for the defender).
    public func bestMove(fen:String)throws -> String? {
        guard evaluate(fen:fen) != nil else {return nil}
        let rules=try ChessRules(fen:fen)
        let legal=try rules.legalMoves()
        guard !legal.isEmpty else {return nil}

        // Determine if pawn belongs to White or Black.
        let board=try rules.currentBoard()
        let pawnIsWhite=board.values.contains("wp")
        let sideToMove=try rules.currentTurn()
        let sideWantsWin=(sideToMove == "w") == pawnIsWhite

        for move in legal {
            if move.promotion == "q" || move.promotion == "r" {
                let copy=try ChessRules(fen:move.after)
                if !(try copy.isStalemate()) {return move.uci}
            }
            if let childOutcome=evaluate(fen:move.after) {
                if sideWantsWin && childOutcome == .win {return move.uci}
                if !sideWantsWin && childOutcome == .draw {return move.uci}
            } else {
                // Pawn was captured -> draw!
                if !sideWantsWin {return move.uci}
            }
        }
        return legal.first?.uci
    }

    private static func extractKPK(fen:String)->(turn:Int,pawnSq:Int,wk:Int,bk:Int)? {
        let parts=fen.trimmingCharacters(in:.whitespacesAndNewlines).split(separator:" ")
        guard parts.count >= 2 else {return nil}
        let rows=parts[0].split(separator:"/")
        guard rows.count == 8 else {return nil}
        var wk = -1,bk = -1,wp = -1,bp = -1,other=0
        for (ri,row) in rows.enumerated() {
            let rank=7 - ri
            var file=0
            for ch in row {
                if let d=ch.wholeNumberValue {file += d}
                else {
                    let sq=rank * 8 + file
                    switch ch {
                    case "K":wk=sq
                    case "k":bk=sq
                    case "P":if wp >= 0 {return nil};wp=sq
                    case "p":if bp >= 0 {return nil};bp=sq
                    default:other += 1
                    }
                    file += 1
                }
            }
        }
        guard other == 0,wk >= 0,bk >= 0 else {return nil}
        let whiteToMove = (parts[1] == "w")
        if wp >= 8 && wp < 56 && bp < 0 {
            return (turn:whiteToMove ? 0 : 1,pawnSq:wp,wk:wk,bk:bk)
        }
        if bp >= 8 && bp < 56 && wp < 0 {
            // Mirror ranks vertically and swap colors so Black pawn becomes White pawn!
            func flip(_ sq:Int)->Int {(7 - (sq >> 3)) * 8 + (sq & 7)}
            return (turn:whiteToMove ? 1 : 0,pawnSq:flip(bp),wk:flip(bk),bk:flip(wk))
        }
        return nil
    }
}
