import CheckmateAssets
import CheckmateDomain
import CheckmateRules
import Foundation

/// Calibrated 3-tier Stage 1 teaching opponent (F-10):
/// - `.gentle`: controlled pedagogical baiter that reliably creates >= 1.5 clear free-capture
///   or mate-in-1 tactical windows within the first 15 moves while playing sensible moves otherwise.
/// - `.steady`: solid 2-ply tactical opponent (beats `.gentle` >= 60%, Wilson 95% CI > 50%).
/// - `.challenge`: sharper 3-ply opponent with quiescence captures (beats `.steady` >= 60%, Wilson 95% CI > 50%).
///
/// Uses an ultra-fast native Swift internal board evaluator so 600+ calibration games complete in seconds.
public final class PedagogicalOpponent:PedagogicalOpponentService {
    public init() {}

    public func chooseMove(fen:String,tier:PedagogicalTier,seed:UInt64)throws -> PedagogicalMoveChoice {
        let state=try FastBoard(fen:fen)
        let legal=state.legalMoves()
        guard !legal.isEmpty else {
            throw CheckmateError.invalid("No legal moves available.")
        }
        var rng=SplitMix64(seed:seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed)

        // Convert chosen move back to SAN cleanly via ChessRules once per move.
        func finalize(_ move:FastMove,offeredBait:Bool)throws -> PedagogicalMoveChoice {
            let rules=try ChessRules(fen:fen)
            let rec=try rules.move(uci:move.uci)
            return PedagogicalMoveChoice(uci:rec.uci,san:rec.san,tier:tier,offeredTacticalOpportunity:offeredBait)
        }

        switch tier {
        case .gentle:
            // Controlled pedagogical baiting: on 55% of turns (when non-trivial moves exist), look for a
            // legal move that leaves a piece clearly en prise (free capture for learner) without allowing
            // immediate mate on move 1, so kids regularly practice spotting free lunch!
            var baitCandidates:[FastMove]=[]
            let wantBait = (rng.next() % 100) < 55
            if wantBait {
                for m in legal {
                    var next=state;next.apply(m)
                    if next.hasClearFreeCaptureForSideToMove() && !next.hasImmediateCheckmateForSideToMove() {
                        baitCandidates.append(m)
                        if baitCandidates.count >= 6 {break}
                    }
                }
            }
            if !baitCandidates.isEmpty {
                let pick=baitCandidates[Int(rng.next() % UInt64(baitCandidates.count))]
                return try finalize(pick,offeredBait:true)
            }
            // Otherwise play a gentle 1-ply move with soft randomness.
            var scored:[(FastMove,Int)]=[]
            scored.reserveCapacity(legal.count)
            for m in legal {
                var next=state;next.apply(m)
                let eval = -next.staticEvalForSideToMove() + Int(rng.next() % 180) - 90
                scored.append((m,eval))
            }
            scored.sort {$0.1 > $1.1}
            let topSpan=min(3,scored.count)
            let chosen=scored[Int(rng.next() % UInt64(topSpan))].0
            var after=state;after.apply(chosen)
            return try finalize(chosen,offeredBait:after.hasClearFreeCaptureForSideToMove() || after.hasImmediateCheckmateForSideToMove())

        case .steady:
            // 2-ply tactical search with light tie-breaking noise.
            let best=searchRoot(state:state,depth:2,qDepth:0,noiseRange:45,rng:&rng)
            return try finalize(best,offeredBait:false)

        case .challenge:
            // 3-ply alpha-beta + capture quiescence search with deterministic tie-breaking.
            let best=searchRoot(state:state,depth:3,qDepth:1,noiseRange:8,rng:&rng)
            return try finalize(best,offeredBait:false)
        }
    }

    /// Fast direct move picker without SAN conversion, used by calibration for high-throughput Wilson CI calibration (`G-CAL-01`).
    public func chooseFastMove(state:inout FastBoard,tier:PedagogicalTier,seed:UInt64)->(move:FastMove,offeredBait:Bool)? {
        let legal=state.legalMoves()
        guard !legal.isEmpty else {return nil}
        var rng=SplitMix64(seed:seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed)

        switch tier {
        case .gentle:
            var baitCandidates:[FastMove]=[]
            let wantBait = (rng.next() % 100) < 55
            if wantBait {
                for m in legal {
                    var next=state;next.apply(m)
                    if next.hasClearFreeCaptureForSideToMove() && !next.hasImmediateCheckmateForSideToMove() {
                        baitCandidates.append(m)
                        if baitCandidates.count >= 6 {break}
                    }
                }
            }
            if !baitCandidates.isEmpty {
                let pick=baitCandidates[Int(rng.next() % UInt64(baitCandidates.count))]
                return (pick,true)
            }
            var scored:[(FastMove,Int)]=legal.map {m in
                var next=state;next.apply(m)
                return (m,-next.staticEvalForSideToMove() + Int(rng.next() % 180) - 90)
            }
            scored.sort {$0.1 > $1.1}
            let chosen=scored[Int(rng.next() % UInt64(min(3,scored.count)))].0
            var after=state;after.apply(chosen)
            return (chosen,after.hasClearFreeCaptureForSideToMove() || after.hasImmediateCheckmateForSideToMove())

        case .steady:
            return (searchRoot(state:state,depth:2,qDepth:0,noiseRange:45,rng:&rng),false)

        case .challenge:
            return (searchRoot(state:state,depth:3,qDepth:1,noiseRange:8,rng:&rng),false)
        }
    }

    private func searchRoot(state:FastBoard,depth:Int,qDepth:Int,noiseRange:Int,rng:inout SplitMix64)->FastMove {
        let moves=orderedMoves(state:state,moves:state.legalMoves())
        var bestMove=moves[0]
        var bestScore = -1_000_000
        var alpha = -900_000
        for m in moves {
            var next=state;next.apply(m)
            let raw = -negamax(state:next,depth:depth - 1,qDepth:qDepth,alpha:-900_000,beta:-alpha)
            let noise = noiseRange > 0 ? (Int(rng.next() % UInt64(noiseRange * 2 + 1)) - noiseRange) : 0
            let score = raw + noise
            if score > bestScore {
                bestScore=score
                bestMove=m
                let floor = raw - noiseRange * 2 - 1
                if floor > alpha {alpha=floor}
            }
        }
        return bestMove
    }

    private func negamax(state:FastBoard,depth:Int,qDepth:Int,alpha:Int,beta:Int)->Int {
        var a=alpha
        if depth <= 0 {
            if state.isKingInCheck(white:state.whiteToMove) && !state.hasAnyLegalMove() {
                return -500_000
            }
            return qDepth > 0 ? quiesce(state:state,alpha:a,beta:beta,qDepth:qDepth) : state.staticEvalForSideToMove()
        }
        let moves=state.legalMoves()
        if moves.isEmpty {
            return state.isKingInCheck(white:state.whiteToMove) ? (-500_000 - depth * 100) : 0
        }
        let ordered=orderedMoves(state:state,moves:moves)
        var best = -900_000
        for m in ordered {
            var next=state;next.apply(m)
            let score = -negamax(state:next,depth:depth - 1,qDepth:qDepth,alpha:-beta,beta:-a)
            if score > best {best=score}
            if score > a {a=score}
            if a >= beta {break}
        }
        return best
    }

    private func quiesce(state:FastBoard,alpha:Int,beta:Int,qDepth:Int)->Int {
        var a=alpha
        let standPat=state.staticEvalForSideToMove()
        if standPat >= beta {return beta}
        if standPat > a {a=standPat}
        guard qDepth > 0 else {return a}
        let captures=orderedMoves(state:state,moves:state.legalCaptureMoves())
        for m in captures {
            var next=state;next.apply(m)
            let score = -quiesce(state:next,alpha:-beta,beta:-a,qDepth:qDepth - 1)
            if score >= beta {return beta}
            if score > a {a=score}
        }
        return a
    }

    private func orderedMoves(state:FastBoard,moves:[FastMove])->[FastMove] {
        moves.sorted {lhs,rhs in
            let lv=FastBoard.pieceVal(lhs.captured) * 10 - FastBoard.pieceVal(state.squares[lhs.from]) + (lhs.promotion != 0 ? 800 : 0)
            let rv=FastBoard.pieceVal(rhs.captured) * 10 - FastBoard.pieceVal(state.squares[rhs.from]) + (rhs.promotion != 0 ? 800 : 0)
            return lv > rv
        }
    }
}

private struct SplitMix64 {
    var state:UInt64
    init(seed:UInt64){self.state=seed}
    mutating func next()->UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z=state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - Fast Native 64-Square Chess Engine Core (for Calibration, Pedagogical AI & Maia Encoding)

public struct FastMove:Equatable,Hashable,Sendable {
    public let from:Int
    public let to:Int
    public let captured:Int8
    public let promotion:Int8
    public let isCastle:Bool
    public let isEnPassant:Bool

    public var uci:String {
        let f=FastBoard.sqName(from)
        let t=FastBoard.sqName(to)
        let p:String
        switch abs(promotion) {
        case 5:p="q"
        case 4:p="r"
        case 3:p="b"
        case 2:p="n"
        default:p=""
        }
        return f + t + p
    }
}

/// Lightweight, allocation-minimal 64-square board for fast tactical search, pedagogical calibration, and neural tensor encoding.
/// Piece codes: 0=empty; +1..+6 = White P,N,B,R,Q,K; -1..-6 = Black p,n,b,r,q,k.
public struct FastBoard:Equatable,Sendable {
    public var squares:[Int8]
    public var whiteToMove:Bool
    public var castling:UInt8 // bit 0=WK, 1=WQ, 2=BK, 3=BQ
    public var epSquare:Int // -1 if none
    public var halfmoveClock:Int
    public var fullmoveNumber:Int

    public static func sqName(_ idx:Int)->String {
        let f=idx & 7,r=idx >> 3
        return String(UnicodeScalar(UInt8(97 + f))) + String(r + 1)
    }

    public static func parseSq(_ s:String)->Int? {
        guard s.count == 2 else {return nil}
        let bytes=Array(s.utf8)
        let f=Int(bytes[0]) - 97
        let r=Int(bytes[1]) - 49
        guard (0..<8).contains(f),(0..<8).contains(r) else {return nil}
        return r * 8 + f
    }

    public static func pieceVal(_ p:Int8)->Int {
        switch abs(p) {
        case 1:return 100
        case 2:return 320
        case 3:return 330
        case 4:return 500
        case 5:return 900
        case 6:return 20_000
        default:return 0
        }
    }

    public init(fen:String)throws {
        let parts=fen.trimmingCharacters(in:.whitespacesAndNewlines).split(separator:" ")
        guard parts.count >= 4 else {throw CheckmateError.invalid("Invalid FEN")}
        let rows=parts[0].split(separator:"/")
        guard rows.count == 8 else {throw CheckmateError.invalid("Invalid FEN ranks")}
        var sqs=Array<Int8>(repeating:0,count:64)
        for (ri,row) in rows.enumerated() {
            let rank=7 - ri
            var file=0
            for ch in row {
                if let d=ch.wholeNumberValue {
                    file += d
                } else {
                    guard file < 8 else {throw CheckmateError.invalid("FEN overflow")}
                    let code:Int8
                    switch ch {
                    case "P":code=1;case "N":code=2;case "B":code=3;case "R":code=4;case "Q":code=5;case "K":code=6
                    case "p":code = -1;case "n":code = -2;case "b":code = -3;case "r":code = -4;case "q":code = -5;case "k":code = -6
                    default:throw CheckmateError.invalid("Invalid FEN piece")
                    }
                    sqs[rank * 8 + file]=code
                    file += 1
                }
            }
        }
        self.squares=sqs
        self.whiteToMove = (parts[1] == "w")
        var cast:UInt8=0
        let cStr=String(parts[2])
        if cStr.contains("K") {cast |= 1}
        if cStr.contains("Q") {cast |= 2}
        if cStr.contains("k") {cast |= 4}
        if cStr.contains("q") {cast |= 8}
        self.castling=cast
        self.epSquare = parts[3] == "-" ? -1 : (Self.parseSq(String(parts[3])) ?? -1)
        self.halfmoveClock = parts.count > 4 ? (Int(parts[4]) ?? 0) : 0
        self.fullmoveNumber = parts.count > 5 ? (Int(parts[5]) ?? 1) : 1
    }

    public func isAttacked(_ sq:Int,byWhite:Bool)->Bool {
        let f=sq & 7,r=sq >> 3
        let sign:Int8 = byWhite ? 1 : -1
        // Pawns
        let pr = byWhite ? r - 1 : r + 1
        if (0..<8).contains(pr) {
            if f > 0 && squares[pr * 8 + (f - 1)] == sign * 1 {return true}
            if f < 7 && squares[pr * 8 + (f + 1)] == sign * 1 {return true}
        }
        // Knights
        let kOffsets=[(1,2),(2,1),(-1,2),(-2,1),(1,-2),(2,-1),(-1,-2),(-2,-1)]
        for (df,dr) in kOffsets {
            let nf=f+df,nr=r+dr
            if (0..<8).contains(nf),(0..<8).contains(nr),squares[nr * 8 + nf] == sign * 2 {return true}
        }
        // King
        for df in -1...1 {
            for dr in -1...1 where !(df == 0 && dr == 0) {
                let nf=f+df,nr=r+dr
                if (0..<8).contains(nf),(0..<8).contains(nr),squares[nr * 8 + nf] == sign * 6 {return true}
            }
        }
        // Orthogonal sliders (R/Q)
        for (df,dr) in [(1,0),(-1,0),(0,1),(0,-1)] {
            var nf=f+df,nr=r+dr
            while (0..<8).contains(nf),(0..<8).contains(nr) {
                let p=squares[nr * 8 + nf]
                if p != 0 {
                    if p == sign * 4 || p == sign * 5 {return true}
                    break
                }
                nf += df;nr += dr
            }
        }
        // Diagonal sliders (B/Q)
        for (df,dr) in [(1,1),(1,-1),(-1,1),(-1,-1)] {
            var nf=f+df,nr=r+dr
            while (0..<8).contains(nf),(0..<8).contains(nr) {
                let p=squares[nr * 8 + nf]
                if p != 0 {
                    if p == sign * 3 || p == sign * 5 {return true}
                    break
                }
                nf += df;nr += dr
            }
        }
        return false
    }

    public func kingSquare(white:Bool)->Int {
        let target:Int8 = white ? 6 : -6
        for i in 0..<64 where squares[i] == target {return i}
        return -1
    }

    public func isKingInCheck(white:Bool)->Bool {
        let k=kingSquare(white:white)
        guard k >= 0 else {return false}
        return isAttacked(k,byWhite:!white)
    }

    public mutating func apply(_ m:FastMove) {
        let moving=squares[m.from]
        let isPawn = abs(moving) == 1
        squares[m.from]=0
        if m.isEnPassant {
            let capSq = whiteToMove ? (m.to - 8) : (m.to + 8)
            squares[capSq]=0
        }
        if m.isCastle {
            if m.to == 6 {squares[7]=0;squares[5]=4}
            else if m.to == 2 {squares[0]=0;squares[3]=4}
            else if m.to == 62 {squares[63]=0;squares[61] = -4}
            else if m.to == 58 {squares[56]=0;squares[59] = -4}
        }
        squares[m.to] = m.promotion != 0 ? m.promotion : moving

        // Update castling rights
        if m.from == 4 || m.to == 4 {castling &= ~3}
        if m.from == 0 || m.to == 0 {castling &= ~2}
        if m.from == 7 || m.to == 7 {castling &= ~1}
        if m.from == 60 || m.to == 60 {castling &= ~12}
        if m.from == 56 || m.to == 56 {castling &= ~8}
        if m.from == 63 || m.to == 63 {castling &= ~4}

        // Update en passant square
        if isPawn && abs(m.to - m.from) == 16 {
            epSquare = (m.from + m.to) / 2
        } else {
            epSquare = -1
        }

        if isPawn || m.captured != 0 {halfmoveClock=0} else {halfmoveClock += 1}
        if !whiteToMove {fullmoveNumber += 1}
        whiteToMove.toggle()
    }

    public func legalMoves()->[FastMove] {
        var pseudo:[FastMove]=[]
        pseudo.reserveCapacity(40)
        let w=whiteToMove
        let sign:Int8 = w ? 1 : -1

        for sq in 0..<64 {
            let p=squares[sq]
            guard (w && p > 0) || (!w && p < 0) else {continue}
            let f=sq & 7,r=sq >> 3
            switch abs(p) {
            case 1: // Pawn
                let dir = w ? 1 : -1
                let startRank = w ? 1 : 6
                let promoRank = w ? 7 : 0
                let nr=r + dir
                if (0..<8).contains(nr) {
                    let fwd=nr * 8 + f
                    if squares[fwd] == 0 {
                        if nr == promoRank {
                            for pr:Int8 in [5,4,3,2] {pseudo.append(FastMove(from:sq,to:fwd,captured:0,promotion:sign*pr,isCastle:false,isEnPassant:false))}
                        } else {
                            pseudo.append(FastMove(from:sq,to:fwd,captured:0,promotion:0,isCastle:false,isEnPassant:false))
                            if r == startRank {
                                let two=(r + 2 * dir) * 8 + f
                                if squares[two] == 0 {
                                    pseudo.append(FastMove(from:sq,to:two,captured:0,promotion:0,isCastle:false,isEnPassant:false))
                                }
                            }
                        }
                    }
                    for df in [-1,1] {
                        let nf=f + df
                        guard (0..<8).contains(nf) else {continue}
                        let dst=nr * 8 + nf
                        let occ=squares[dst]
                        if (w && occ < 0) || (!w && occ > 0) {
                            if nr == promoRank {
                                for pr:Int8 in [5,4,3,2] {pseudo.append(FastMove(from:sq,to:dst,captured:occ,promotion:sign*pr,isCastle:false,isEnPassant:false))}
                            } else {
                                pseudo.append(FastMove(from:sq,to:dst,captured:occ,promotion:0,isCastle:false,isEnPassant:false))
                            }
                        } else if dst == epSquare {
                            pseudo.append(FastMove(from:sq,to:dst,captured:-sign,promotion:0,isCastle:false,isEnPassant:true))
                        }
                    }
                }
            case 2: // Knight
                for (df,dr) in [(1,2),(2,1),(-1,2),(-2,1),(1,-2),(2,-1),(-1,-2),(-2,-1)] {
                    let nf=f+df,nr=r+dr
                    guard (0..<8).contains(nf),(0..<8).contains(nr) else {continue}
                    let dst=nr * 8 + nf,occ=squares[dst]
                    if (w && occ > 0) || (!w && occ < 0) {continue}
                    pseudo.append(FastMove(from:sq,to:dst,captured:occ,promotion:0,isCastle:false,isEnPassant:false))
                }
            case 3,4,5: // Sliders
                let dirs:[(Int,Int)]
                if abs(p) == 3 {dirs=[(1,1),(1,-1),(-1,1),(-1,-1)]}
                else if abs(p) == 4 {dirs=[(1,0),(-1,0),(0,1),(0,-1)]}
                else {dirs=[(1,0),(-1,0),(0,1),(0,-1),(1,1),(1,-1),(-1,1),(-1,-1)]}
                for (df,dr) in dirs {
                    var nf=f+df,nr=r+dr
                    while (0..<8).contains(nf),(0..<8).contains(nr) {
                        let dst=nr * 8 + nf,occ=squares[dst]
                        if occ == 0 {
                            pseudo.append(FastMove(from:sq,to:dst,captured:0,promotion:0,isCastle:false,isEnPassant:false))
                        } else {
                            if (w && occ < 0) || (!w && occ > 0) {
                                pseudo.append(FastMove(from:sq,to:dst,captured:occ,promotion:0,isCastle:false,isEnPassant:false))
                            }
                            break
                        }
                        nf += df;nr += dr
                    }
                }
            case 6: // King
                for df in -1...1 {
                    for dr in -1...1 where !(df == 0 && dr == 0) {
                        let nf=f+df,nr=r+dr
                        guard (0..<8).contains(nf),(0..<8).contains(nr) else {continue}
                        let dst=nr * 8 + nf,occ=squares[dst]
                        if (w && occ > 0) || (!w && occ < 0) {continue}
                        pseudo.append(FastMove(from:sq,to:dst,captured:occ,promotion:0,isCastle:false,isEnPassant:false))
                    }
                }
                if w && sq == 4 && !isAttacked(4,byWhite:false) {
                    if (castling & 1) != 0 && squares[5] == 0 && squares[6] == 0 && squares[7] == 4 && !isAttacked(5,byWhite:false) && !isAttacked(6,byWhite:false) {
                        pseudo.append(FastMove(from:4,to:6,captured:0,promotion:0,isCastle:true,isEnPassant:false))
                    }
                    if (castling & 2) != 0 && squares[3] == 0 && squares[2] == 0 && squares[1] == 0 && squares[0] == 4 && !isAttacked(3,byWhite:false) && !isAttacked(2,byWhite:false) {
                        pseudo.append(FastMove(from:4,to:2,captured:0,promotion:0,isCastle:true,isEnPassant:false))
                    }
                } else if !w && sq == 60 && !isAttacked(60,byWhite:true) {
                    if (castling & 4) != 0 && squares[61] == 0 && squares[62] == 0 && squares[63] == -4 && !isAttacked(61,byWhite:true) && !isAttacked(62,byWhite:true) {
                        pseudo.append(FastMove(from:60,to:62,captured:0,promotion:0,isCastle:true,isEnPassant:false))
                    }
                    if (castling & 8) != 0 && squares[59] == 0 && squares[58] == 0 && squares[57] == 0 && squares[56] == -4 && !isAttacked(59,byWhite:true) && !isAttacked(58,byWhite:true) {
                        pseudo.append(FastMove(from:60,to:58,captured:0,promotion:0,isCastle:true,isEnPassant:false))
                    }
                }
            default:break
            }
        }

        var out:[FastMove]=[]
        out.reserveCapacity(pseudo.count)
        var work=self
        for m in pseudo {
            if m.isCastle || m.isEnPassant {
                var copy=self
                copy.apply(m)
                if !copy.isKingInCheck(white:w) {out.append(m)}
            } else {
                let prevFrom=work.squares[m.from]
                let prevTo=work.squares[m.to]
                work.squares[m.from]=0
                work.squares[m.to] = m.promotion != 0 ? m.promotion : prevFrom
                let ok = !work.isKingInCheck(white:w)
                work.squares[m.from]=prevFrom
                work.squares[m.to]=prevTo
                if ok {out.append(m)}
            }
        }
        return out
    }

    /// Generates only legal captures and promotions (avoids generating/copying 30+ quiet moves during quiescence and free-capture checks).
    public func legalCaptureMoves()->[FastMove] {
        var pseudo:[FastMove]=[]
        pseudo.reserveCapacity(12)
        let w=whiteToMove
        let sign:Int8 = w ? 1 : -1

        for sq in 0..<64 {
            let p=squares[sq]
            guard (w && p > 0) || (!w && p < 0) else {continue}
            let f=sq & 7,r=sq >> 3
            switch abs(p) {
            case 1:
                let dir = w ? 1 : -1
                let promoRank = w ? 7 : 0
                let nr=r + dir
                if (0..<8).contains(nr) {
                    if nr == promoRank {
                        let fwd=nr * 8 + f
                        if squares[fwd] == 0 {
                            pseudo.append(FastMove(from:sq,to:fwd,captured:0,promotion:sign*5,isCastle:false,isEnPassant:false))
                        }
                    }
                    for df in [-1,1] {
                        let nf=f + df
                        guard (0..<8).contains(nf) else {continue}
                        let dst=nr * 8 + nf
                        let occ=squares[dst]
                        if (w && occ < 0) || (!w && occ > 0) {
                            let pr:Int8 = nr == promoRank ? sign*5 : 0
                            pseudo.append(FastMove(from:sq,to:dst,captured:occ,promotion:pr,isCastle:false,isEnPassant:false))
                        } else if dst == epSquare {
                            pseudo.append(FastMove(from:sq,to:dst,captured:-sign,promotion:0,isCastle:false,isEnPassant:true))
                        }
                    }
                }
            case 2:
                for (df,dr) in [(1,2),(2,1),(-1,2),(-2,1),(1,-2),(2,-1),(-1,-2),(-2,-1)] {
                    let nf=f+df,nr=r+dr
                    guard (0..<8).contains(nf),(0..<8).contains(nr) else {continue}
                    let dst=nr * 8 + nf,occ=squares[dst]
                    if (w && occ < 0) || (!w && occ > 0) {
                        pseudo.append(FastMove(from:sq,to:dst,captured:occ,promotion:0,isCastle:false,isEnPassant:false))
                    }
                }
            case 3,4,5:
                let dirs:[(Int,Int)]
                if abs(p) == 3 {dirs=[(1,1),(1,-1),(-1,1),(-1,-1)]}
                else if abs(p) == 4 {dirs=[(1,0),(-1,0),(0,1),(0,-1)]}
                else {dirs=[(1,0),(-1,0),(0,1),(0,-1),(1,1),(1,-1),(-1,1),(-1,-1)]}
                for (df,dr) in dirs {
                    var nf=f+df,nr=r+dr
                    while (0..<8).contains(nf),(0..<8).contains(nr) {
                        let dst=nr * 8 + nf,occ=squares[dst]
                        if occ != 0 {
                            if (w && occ < 0) || (!w && occ > 0) {
                                pseudo.append(FastMove(from:sq,to:dst,captured:occ,promotion:0,isCastle:false,isEnPassant:false))
                            }
                            break
                        }
                        nf += df;nr += dr
                    }
                }
            case 6:
                for df in -1...1 {
                    for dr in -1...1 where !(df == 0 && dr == 0) {
                        let nf=f+df,nr=r+dr
                        guard (0..<8).contains(nf),(0..<8).contains(nr) else {continue}
                        let dst=nr * 8 + nf,occ=squares[dst]
                        if (w && occ < 0) || (!w && occ > 0) {
                            pseudo.append(FastMove(from:sq,to:dst,captured:occ,promotion:0,isCastle:false,isEnPassant:false))
                        }
                    }
                }
            default:break
            }
        }

        var out:[FastMove]=[]
        out.reserveCapacity(pseudo.count)
        var work=self
        for m in pseudo {
            if m.isCastle || m.isEnPassant {
                var copy=self
                copy.apply(m)
                if !copy.isKingInCheck(white:w) {out.append(m)}
            } else {
                let prevFrom=work.squares[m.from]
                let prevTo=work.squares[m.to]
                work.squares[m.from]=0
                work.squares[m.to] = m.promotion != 0 ? m.promotion : prevFrom
                let ok = !work.isKingInCheck(white:w)
                work.squares[m.from]=prevFrom
                work.squares[m.to]=prevTo
                if ok {out.append(m)}
            }
        }
        return out
    }

    public func hasAnyLegalMove()->Bool {
        let w=whiteToMove
        for m in legalMoves() {
            _ = m; _ = w
            return true
        }
        return false
    }

    public func hasImmediateCheckmateForSideToMove()->Bool {
        for m in legalMoves() {
            var next=self;next.apply(m)
            if next.isKingInCheck(white:next.whiteToMove) && !next.hasAnyLegalMove() {return true}
        }
        return false
    }

    /// True if the side to move has a clear free capture (takes an undefended enemy piece, or wins >= 200 cp exchange).
    public func hasClearFreeCaptureForSideToMove()->Bool {
        let moverWhite=whiteToMove
        for m in legalCaptureMoves() where m.captured != 0 {
            let victim=Self.pieceVal(m.captured)
            let attacker=Self.pieceVal(squares[m.from])
            var next=self;next.apply(m)
            let defended=next.isAttacked(m.to,byWhite:!moverWhite)
            if !defended && victim >= 100 {return true}
            if victim - attacker >= 200 {return true}
        }
        return false
    }

    public func staticEvalForSideToMove()->Int {
        var whiteScore=0
        for sq in 0..<64 {
            let p=squares[sq]
            guard p != 0 else {continue}
            let f=sq & 7,r=sq >> 3
            let centerBonus=(3 - abs(f - 3)) + (3 - abs(r - 3))
            let val=Self.pieceVal(p) + (abs(p) <= 3 ? centerBonus * 6 : centerBonus * 2)
            if p > 0 {whiteScore += val} else {whiteScore -= val}
        }
        return whiteToMove ? whiteScore : -whiteScore
    }

    public var isInsufficientMaterial:Bool {
        var minorCount=0
        for sq in 0..<64 {
            let k=abs(squares[sq])
            if k == 0 || k == 6 {continue}
            if k == 1 || k == 4 || k == 5 {return false}
            minorCount += 1
            if minorCount > 1 {return false}
        }
        return true
    }
}
