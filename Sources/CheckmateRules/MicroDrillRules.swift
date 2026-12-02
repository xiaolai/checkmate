import CheckmateAssets
import CheckmateDomain
import Foundation

/// Exact pure-Swift rules evaluator for Stage 0 zero-reading micro-drills (F-05)
/// and lava/check visual ray generation (F-04).
public enum MicroDrillRules {
    public struct LavaRay:Equatable,Hashable,Sendable {
        public let from:String
        public let to:String
        public init(from:String,to:String){self.from=from;self.to=to}
    }

    public static func loadBundledPack(url:URL?=nil)throws -> MicroDrillPack {
        let resolved=url ?? NativeResources.url("micro_drills.json")
        let data=try Data(contentsOf:resolved)
        return try JSONDecoder().decode(MicroDrillPack.self,from:data)
    }

    /// Computes all squares currently attacked by pieces opposing `friendlyColor`.
    public static func lavaZones(board:Position,friendlyColor:Character)->Set<String> {
        let enemy:Character = friendlyColor == "w" ? "b" : "w"
        var attacked=Set<String>()
        for (sq,piece) in board where piece.first == enemy {
            attacked.formUnion(TrainingGeometry.attacks(from:sq,board:board))
        }
        return attacked
    }

    /// Computes enemy attack laser beams for visual lava rendering on `BoardView`.
    public static func lavaRays(board:Position,friendlyColor:Character)->[LavaRay] {
        let enemy:Character = friendlyColor == "w" ? "b" : "w"
        var rays:[LavaRay]=[]
        for (sq,piece) in board.sorted(by:{$0.key < $1.key}) where piece.first == enemy {
            let targets=TrainingGeometry.attacks(from:sq,board:board).sorted()
            for target in targets {
                rays.append(LavaRay(from:sq,to:target))
            }
        }
        return rays
    }

    /// Finds the enemy piece square that swoops in to capture the learner piece when it lands on a lava square.
    public static func lavaCapturer(on square:String,board:Position,friendlyColor:Character)->String? {
        let enemy:Character = friendlyColor == "w" ? "b" : "w"
        let attackers=TrainingGeometry.attackers(of:square,color:enemy,board:board).sorted()
        return attackers.first
    }

    /// Computes pulsing check threat rays from every checking enemy piece to the side-to-move's king.
    public static func checkThreatRays(fen:String)throws -> (kingSquare:String?,rays:[LavaRay]) {
        let rules=try ChessRules(fen:fen)
        guard try rules.isCheck() else {return (nil,[])}
        let board=try rules.currentBoard()
        let turn=try rules.currentTurn()
        let enemy=turn == "w" ? "b" : "w"
        guard let kingSq=TrainingGeometry.square(of:turn+"k",on:board) else {return (nil,[])}
        let checkers=try rules.attackersOf(kingSq,color:enemy)
        return (kingSq,checkers.map {LavaRay(from:$0,to:kingSq)})
    }

    /// Legal destination squares for the active learner piece in a single-piece discovery drill (`starCapture` / `dangerAvoidance`).
    /// Note: in `dangerAvoidance`, landing on a lava square is physically allowed so the child experiences the swoop-capture refutation!
    public static func singlePieceDestinations(piece:String,from square:String,board:Position,remainingStars:Set<String>)->[String] {
        guard piece.count == 2,let color=piece.first,let kind=piece.last,let (fx,fy)=TrainingGeometry.coordinates(square) else {return []}
        let enemy:Character = color == "w" ? "b" : "w"
        var out:[String]=[]
        if kind == "p" {
            let dy = color == "w" ? 1 : -1
            let home = color == "w" ? 1 : 6
            if let one=TrainingGeometry.square(fx,fy+dy),board[one] == nil {
                out.append(one)
                if fy == home,let two=TrainingGeometry.square(fx,fy+2*dy),board[two] == nil {
                    out.append(two)
                }
            }
            for dx in [-1,1] {
                if let diag=TrainingGeometry.square(fx+dx,fy+dy) {
                    let occ=board[diag]
                    let canCaptureEnemy = occ.map {$0.first == enemy && $0.last != "k"} ?? false
                    let canCaptureStar = occ == nil && remainingStars.contains(diag)
                    if canCaptureEnemy || canCaptureStar {
                        out.append(diag)
                    }
                }
            }
            return out.sorted()
        }
        for dst in TrainingGeometry.attacks(from:square,board:board).sorted() {
            if let occ=board[dst],occ.first == color || occ.last == "k" {continue}
            out.append(dst)
        }
        return out
    }

    /// Exact BFS shortest move count for a `starCapture` or `dangerAvoidance` drill, matching `Tools/audit-micro-drills.py`.
    public static func shortestMoves(for drill:MicroDrillDefinition)->Int? {
        guard drill.kind == .starCapture || drill.kind == .dangerAvoidance,
              let piece=drill.piece,let start=drill.start,let color=piece.first,let kind=piece.last else {return nil}
        let enemy:Character = color == "w" ? "b" : "w"
        let avoidLava = (drill.kind == .dangerAvoidance) || (kind == "k")
        let stars=drill.stars
        let starIndex=Dictionary(uniqueKeysWithValues:stars.enumerated().map {($1,$0)})
        let fullMask=(1 << stars.count) - 1
        let capturables=drill.pieces.filter {$0.value.first == enemy && $0.value.last != "k"}.keys.sorted()

        struct BFSState:Hashable {
            let sq:String
            let starMask:Int
            let capMask:Int
        }

        func makeBoard(_ sq:String,_ capMask:Int)->Position {
            var b:[String:String]=[:]
            for (k,v) in drill.pieces {
                if let idx=capturables.firstIndex(of:k),(capMask & (1 << idx)) != 0 {continue}
                b[k]=v
            }
            b[sq]=piece
            return b
        }

        let startStars=starIndex[start].map {1 << $0} ?? 0
        if startStars == fullMask {return 0}

        let initial=BFSState(sq:start,starMask:startStars,capMask:0)
        var queue:[(BFSState,Int)]=[(initial,0)]
        var head=0
        var seen:Set<BFSState>=[initial]

        while head < queue.count {
            let (cur,dist)=queue[head];head += 1
            if dist >= drill.maxMoves {continue}
            let board=makeBoard(cur.sq,cur.capMask)
            let remStars=Set(stars.enumerated().compactMap {(cur.starMask & (1 << $0.offset)) == 0 ? $0.element : nil})
            let dests=singlePieceDestinations(piece:piece,from:cur.sq,board:board,remainingStars:remStars)
            for dst in dests {
                var newCap=cur.capMask
                if let idx=capturables.firstIndex(of:dst) {newCap |= (1 << idx)}
                if avoidLava {
                    let after=makeBoard(dst,newCap)
                    if lavaZones(board:after,friendlyColor:color).contains(dst) {continue}
                }
                var newStar=cur.starMask
                if let sIdx=starIndex[dst] {newStar |= (1 << sIdx)}
                if newStar == fullMask {return dist + 1}
                let nextState=BFSState(sq:dst,starMask:newStar,capMask:newCap)
                if seen.insert(nextState).inserted {
                    queue.append((nextState,dist + 1))
                }
            }
        }
        return nil
    }
}
