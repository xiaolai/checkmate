import CheckmateAssets
import CheckmateDomain
import Foundation

/// A single legal move executed inside `DiscoveryBoardEngine` (kingless `W0–W3` or full-rule `W4–W6`).
public struct DiscoveryMoveRecord:Codable,Equatable,Sendable {
    public let from:String
    public let to:String
    public let piece:String // e.g. "wr", "bp"
    public let color:String // "w" or "b"
    public let captured:String?
    public let promotion:String?
    public let uci:String
    public let san:String
    public let isCheck:Bool
    public let isCheckmate:Bool
    public let isStalemate:Bool
    public let isCastle:Bool
    public let isEnPassant:Bool
    public let isInsufficientMaterial:Bool
    public let isThreefoldRepetition:Bool
    public let leapedOverBlocker:Bool
    public let distance:Int
    /// When escaping an active check: "king", "capture", or "block"; nil otherwise.
    public let checkEscapeMode:String?

    public init(
        from:String,
        to:String,
        piece:String,
        color:String,
        captured:String?=nil,
        promotion:String?=nil,
        uci:String,
        san:String,
        isCheck:Bool=false,
        isCheckmate:Bool=false,
        isStalemate:Bool=false,
        isCastle:Bool=false,
        isEnPassant:Bool=false,
        isInsufficientMaterial:Bool=false,
        isThreefoldRepetition:Bool=false,
        leapedOverBlocker:Bool=false,
        distance:Int=1,
        checkEscapeMode:String?=nil
    ) {
        self.from=from
        self.to=to
        self.piece=piece
        self.color=color
        self.captured=captured
        self.promotion=promotion
        self.uci=uci
        self.san=san
        self.isCheck=isCheck
        self.isCheckmate=isCheckmate
        self.isStalemate=isStalemate
        self.isCastle=isCastle
        self.isEnPassant=isEnPassant
        self.isInsufficientMaterial=isInsufficientMaterial
        self.isThreefoldRepetition=isThreefoldRepetition
        self.leapedOverBlocker=leapedOverBlocker
        self.distance=distance
        self.checkEscapeMode=checkEscapeMode
    }
}

/// Directed attack ray rendered on `BoardView.checkThreatRays` (from attacker square to King or attacked square).
public struct DiscoveryThreatRay:Codable,Equatable,Hashable,Sendable {
    public let from:String
    public let to:String
    public init(from:String,to:String) {self.from=from;self.to=to}
}

/// Result of attempting a move in `DiscoveryBoardEngine`.
public enum DiscoveryMoveOutcome:Equatable,Sendable {
    case illegal(
        reason:DiscoveryIllegalReason,
        pieceKind:Character?,
        legalDestinations:[String],
        threatRays:[DiscoveryThreatRay],
        blockerSquare:String?
    )
    case legal(
        move:DiscoveryMoveRecord,
        unlockedEvidence:[DiscoveryRuleID],
        hangingWarning:HangingPieceWarning?,
        hangingValueCp:Int,
        fenBefore:String?
    )
}

/// Unified Discovery board engine:
/// - Runs `W0–W3` (kingless micro-boards) purely in Swift via `TrainingGeometry` (never invoking `ChessRules` on kingless FENs).
/// - Hands off seamlessly to `ChessRules` at `W4–W6` once both Kings are present.
public final class DiscoveryBoardEngine {
    public private(set) var world:MicroWorldID
    public private(set) var board:Position
    public private(set) var turn:String // "w" or "b"
    public private(set) var history:[DiscoveryMoveRecord]=[]

    private struct KinglessSnapshot {
        let board:Position
        let turn:String
        let isMove:Bool
    }

    private var kinglessSnapshots:[KinglessSnapshot]=[]
    private var rules:ChessRules?

    private static let pieceValueCp:[Character:Int]=["p":100,"n":320,"b":330,"r":500,"q":900,"k":20_000]

    public init(world:MicroWorldID = .w0,customFEN:String?=nil,customBoard:Position?=nil,turn:String="w") {
        self.world=world
        self.turn=turn
        if let fen=customFEN,world.usesStandardRules,let r=try? ChessRules(fen:fen) {
            self.rules=r
            self.board=r.board
            self.turn=r.turn
        } else if world.usesStandardRules,let fen=world.seedFEN,let r=try? ChessRules(fen:fen) {
            self.rules=r
            self.board=r.board
            self.turn=r.turn
        } else {
            self.rules=nil
            self.board=customBoard ?? world.seedBoard
            self.turn=turn
        }
    }

    public var usesStandardRules:Bool {rules != nil}
    public var currentFEN:String? {rules?.fen}
    public var canUndo:Bool {
        if let rules {return !rules.history.isEmpty}
        return !kinglessSnapshots.isEmpty
    }
    public var isInCheck:Bool {rules?.check ?? false}
    public var isCheckmate:Bool {rules?.checkmate ?? false}
    public var isStalemate:Bool {rules?.stalemate ?? false}
    public var isInsufficientMaterial:Bool {rules?.insufficientMaterial ?? false}
    public var isThreefoldRepetition:Bool {rules?.threefoldRepetition ?? false}

    /// Loads a new micro-world (or resets the current one) cleanly.
    public func load(world:MicroWorldID,customFEN:String?=nil,customBoard:Position?=nil,turn:String="w") {
        self.world=world
        self.history.removeAll()
        self.kinglessSnapshots.removeAll()
        if let fen=customFEN,world.usesStandardRules,let r=try? ChessRules(fen:fen) {
            self.rules=r
            self.board=r.board
            self.turn=r.turn
        } else if world.usesStandardRules,let fen=world.seedFEN,let r=try? ChessRules(fen:fen) {
            self.rules=r
            self.board=r.board
            self.turn=r.turn
        } else {
            self.rules=nil
            self.board=customBoard ?? world.seedBoard
            self.turn=turn
        }
    }

    /// True if `color` ("w" or "b") has zero pieces remaining on the board.
    public func hasNoPieces(for color:String)->Bool {
        guard let ch=color.first else {return true}
        return !board.values.contains {$0.first == ch}
    }

    /// Legal destination squares for `square` (used for the 400ms legal-ray whisper).
    public func legalDestinations(from square:String)->[String] {
        guard ChessNotation.validSquare(square),let piece=board[square],piece.hasPrefix(turn) else {return []}
        if let rules {
            return Array(Set(rules.moves(square).map(\.to))).sorted()
        }
        return Self.kinglessLegalDestinations(from:square,board:board)
    }

    /// All legal moves for the side to move in kingless worlds (`W0–W3`).
    public func allKinglessLegalMoves()->[(from:String,to:String,promotion:String?)] {
        var result:[(from:String,to:String,promotion:String?)]=[]
        for (sq,piece) in board where piece.hasPrefix(turn) {
            for to in Self.kinglessLegalDestinations(from:sq,board:board) {
                if piece.last == "p",let (_,r)=TrainingGeometry.coordinates(to),(turn == "w" && r == 7) || (turn == "b" && r == 0) {
                    result.append((sq,to,"q"))
                } else {
                    result.append((sq,to,nil))
                }
            }
        }
        return result.sorted {($0.from,$0.to) < ($1.from,$1.to)}
    }

    /// "Yes, And..." curiosity swap: inserts a White Knight onto an open home/near-wall square in kingless worlds.
    @discardableResult
    public func insertKnight(for color:String="w")->String? {
        guard !usesStandardRules else {return nil}
        let candidates = color == "w" ? ["b1","g1","c3","f3","b3","g3"] : ["b8","g8","c6","f6"]
        guard let square=candidates.first(where:{board[$0] == nil}) else {return nil}
        kinglessSnapshots.append(KinglessSnapshot(board:board,turn:turn,isMove:false))
        board[square]=color + "n"
        return square
    }

    /// Passes turn in kingless worlds (`W0–W3`) when the opponent has no legal moves remaining.
    public func forceKinglessTurn(_ newTurn:String) {
        guard !usesStandardRules,(newTurn == "w" || newTurn == "b") else {return}
        turn=newTurn
    }

    /// True if `square` currently holds a piece with zero friendly defenders on the current board.
    public func isSquareUndefended(_ square:String)->Bool {
        TrainingGeometry.defenders(of:square,board:board).isEmpty
    }

    /// Attempts a move `(from, to, promotion)` without ever blocking legal blunders pre-drop.
    public func attemptMove(from:String,to:String,promotion:String?=nil)->DiscoveryMoveOutcome {
        guard ChessNotation.validSquare(from),ChessNotation.validSquare(to) else {
            return .illegal(reason:.offGeometry,pieceKind:nil,legalDestinations:[],threatRays:[],blockerSquare:nil)
        }
        guard let piece=board[from],piece.count == 2 else {
            return .illegal(reason:.noPiece,pieceKind:nil,legalDestinations:[],threatRays:[],blockerSquare:nil)
        }
        let pieceColor=String(piece.prefix(1))
        let pieceKind=piece.last!
        guard pieceColor == turn else {
            return .illegal(reason:.wrongTurn,pieceKind:pieceKind,legalDestinations:[],threatRays:[],blockerSquare:nil)
        }
        if let destPiece=board[to],destPiece.hasPrefix(turn) {
            return .illegal(
                reason:.friendlyOccupied,
                pieceKind:pieceKind,
                legalDestinations:legalDestinations(from:from),
                threatRays:[],
                blockerSquare:to
            )
        }

        if let rules {
            return attemptStandardMove(rules:rules,from:from,to:to,piece:piece,pieceKind:pieceKind,promotion:promotion)
        } else {
            return attemptKinglessMove(from:from,to:to,piece:piece,pieceKind:pieceKind,promotion:promotion)
        }
    }

    /// Undoes `plies` half-moves cleanly (for `Take Back (⌘Z)`).
    /// Non-move snapshots (such as `insertKnight`) are undone without corrupting `history` or leaving the wrong turn.
    @discardableResult
    public func undo(plies:Int=1)->Int {
        var undone=0
        var remaining=max(0,plies)
        while remaining > 0 {
            if let rules {
                guard !rules.history.isEmpty else {break}
                do {
                    try rules.undo()
                    board=rules.board
                    turn=rules.turn
                    if !history.isEmpty {history.removeLast()}
                    undone += 1
                    remaining -= 1
                } catch {
                    break
                }
            } else {
                guard let snap=kinglessSnapshots.popLast() else {break}
                board=snap.board
                turn=snap.turn
                if snap.isMove {
                    if !history.isEmpty {history.removeLast()}
                    undone += 1
                    remaining -= 1
                } else {
                    undone += 1
                }
            }
        }
        return undone
    }

    /// Undoes back to `targetTurn` (e.g. `"w"`) after taking back at least one learner move.
    @discardableResult
    public func undoLastLearnerTurn(learnerColor:String="w")->Int {
        let initialPlies = turn == learnerColor ? 2 : 1
        var undone=undo(plies:initialPlies)
        while turn != learnerColor && canUndo {
            let extra=undo(plies:1)
            if extra == 0 {break}
            undone += extra
        }
        return undone
    }

    // MARK: - Kingless Engine (W0–W3)

    private func attemptKinglessMove(from:String,to:String,piece:String,pieceKind:Character,promotion:String?)->DiscoveryMoveOutcome {
        let legalDests=Self.kinglessLegalDestinations(from:from,board:board)
        guard legalDests.contains(to) else {
            let (reason,blocker)=Self.classifyGeometryFailure(from:from,to:to,piece:piece,board:board)
            return .illegal(
                reason:reason,
                pieceKind:pieceKind,
                legalDestinations:legalDests,
                threatRays:[],
                blockerSquare:blocker
            )
        }

        let beforeBoard=board
        let captured=beforeBoard[to]
        let leapedOver = pieceKind == "n" && Self.knightLeapedOverBlocker(from:from,to:to,board:beforeBoard)
        let dist=Self.chebyshevDistance(from:from,to:to)

        kinglessSnapshots.append(KinglessSnapshot(board:beforeBoard,turn:turn,isMove:true))
        board.removeValue(forKey:from)
        let isPromo = pieceKind == "p" && Self.isPromotionRank(square:to,color:turn)
        let validPromos:Set<String>=["q","r","b","n"]
        let normalizedPromo = promotion.flatMap {validPromos.contains($0.lowercased()) ? $0.lowercased() : nil}
        let chosenPromo = isPromo ? (normalizedPromo ?? "q") : nil
        let finalPiece = chosenPromo.map {turn + $0} ?? piece
        board[to]=finalPiece

        let uci = from + to + (chosenPromo ?? "")
        let san = Self.simpleSAN(pieceKind:pieceKind,from:from,to:to,captured:captured != nil,promotion:chosenPromo)
        let move=DiscoveryMoveRecord(
            from:from,
            to:to,
            piece:piece,
            color:turn,
            captured:captured,
            promotion:chosenPromo,
            uci:uci,
            san:san,
            leapedOverBlocker:leapedOver,
            distance:dist
        )
        history.append(move)
        turn = (turn == "w") ? "b" : "w"

        // Post-move hanging check (never blocks pre-drop!)
        let (warning,hangingCp)=Self.evaluateKinglessHanging(
            afterBoard:board,
            from:from,
            to:to,
            movedPiece:finalPiece,
            capturedPiece:captured
        )
        let evidence=Self.extractEvidence(move:move,wasInCheck:false,hadPinnedPiece:false)
        return .legal(move:move,unlockedEvidence:evidence,hangingWarning:warning,hangingValueCp:hangingCp,fenBefore:nil)
    }

    // MARK: - Standard Rules Engine (W4–W6 via ChessRules)

    private func attemptStandardMove(
        rules:ChessRules,
        from:String,
        to:String,
        piece:String,
        pieceKind:Character,
        promotion:String?
    )->DiscoveryMoveOutcome {
        let wasInCheck=rules.check
        let beforeBoard=board
        let fenBefore=rules.fen
        let legalMoves=rules.moves(from)
        let matchingLegal=legalMoves.first {$0.to == to}

        guard matchingLegal != nil else {
            // Classify why this move was illegal in W4–W6!
            let allLegalDestsForPiece=Array(Set(legalMoves.map(\.to))).sorted()

            // Castling attempt (King on home square e1/e8 dragged 2 files horizontally)?
            let isKingHomeSquare = (turn == "w" && from == "e1") || (turn == "b" && from == "e8")
            if pieceKind == "k",isKingHomeSquare,
               let (ff,fr)=TrainingGeometry.coordinates(from),let (tf,tr)=TrainingGeometry.coordinates(to),
               fr == tr,abs(tf - ff) == 2 {
                let rays=Self.attackRaysToSquares(
                    squares:[from,to,TrainingGeometry.square((ff + tf) / 2,fr) ?? to],
                    enemyColor:turn == "w" ? "b" : "w",
                    board:beforeBoard
                )
                return .illegal(
                    reason:.illegalCastling,
                    pieceKind:pieceKind,
                    legalDestinations:allLegalDestsForPiece,
                    threatRays:rays,
                    blockerSquare:nil
                )
            }

            // Is the move geometrically pseudo-legal? If yes, it failed strictly due to King safety!
            let isPseudoEP=Self.isPseudoLegalEnPassant(from:from,to:to,piece:piece,enPassantTarget:rules.enPassantTarget)
            let pseudoLegal=Self.kinglessLegalDestinations(from:from,board:beforeBoard).contains(to) || isPseudoEP
            if pseudoLegal {
                let enemyColor:Character = turn == "w" ? "b" : "w"
                // Check kingIntoAttack FIRST for King moves (even if already in check) so threat rays point to `to`!
                if pieceKind == "k" {
                    var simulated=beforeBoard
                    simulated.removeValue(forKey:from)
                    simulated[to]=piece
                    let rays=Self.attackRaysToSquares(squares:[to],enemyColor:enemyColor,board:simulated)
                    if !rays.isEmpty || !wasInCheck {
                        return .illegal(
                            reason:.kingIntoAttack,
                            pieceKind:pieceKind,
                            legalDestinations:allLegalDestsForPiece,
                            threatRays:rays,
                            blockerSquare:nil
                        )
                    }
                }
                if wasInCheck {
                    let kingSq=TrainingGeometry.square(of:turn + "k",on:beforeBoard)
                    let rays=kingSq.map {Self.attackRaysToSquares(squares:[$0],enemyColor:enemyColor,board:beforeBoard)} ?? []
                    let evasionDests=Array(Set(rules.moves().map(\.to))).sorted()
                    return .illegal(
                        reason:.ignoredActiveCheck,
                        pieceKind:pieceKind,
                        legalDestinations:evasionDests,
                        threatRays:rays,
                        blockerSquare:nil
                    )
                }
                // Moved a pinned piece (including horizontal En Passant pin)!
                var simulated=beforeBoard
                simulated.removeValue(forKey:from)
                if isPseudoEP,let (_,fr)=TrainingGeometry.coordinates(from),let (tf,_)=TrainingGeometry.coordinates(to),
                   let capturedPawnSq=TrainingGeometry.square(tf,fr) {
                    simulated.removeValue(forKey:capturedPawnSq)
                }
                simulated[to]=piece
                let kingSq=TrainingGeometry.square(of:turn + "k",on:simulated)
                let rays=kingSq.map {Self.attackRaysToSquares(squares:[$0],enemyColor:enemyColor,board:simulated)} ?? []
                return .illegal(
                    reason:.movedPinnedPiece,
                    pieceKind:pieceKind,
                    legalDestinations:allLegalDestsForPiece,
                    threatRays:rays,
                    blockerSquare:nil
                )
            }

            let (reason,blocker)=Self.classifyGeometryFailure(from:from,to:to,piece:piece,board:beforeBoard)
            return .illegal(
                reason:reason,
                pieceKind:pieceKind,
                legalDestinations:allLegalDestsForPiece,
                threatRays:[],
                blockerSquare:blocker
            )
        }

        // Detect whether the moving side had an absolutely pinned piece prior to this legal move (for R13 evidence).
        let hadPinnedPiece = !wasInCheck && Self.hasAbsolutelyPinnedPiece(for:turn,board:beforeBoard)

        // Compute hanging warning from fenBefore without ever blocking the legal move.
        let validPromos:Set<String>=["q","r","b","n"]
        let promo = promotion.flatMap {validPromos.contains($0.lowercased()) ? $0.lowercased() : nil} ?? "q"
        let hangingWarning = (try? HangingPieceGuardrail.check(fen:fenBefore,from:from,to:to,promotion:promo)) ?? nil

        do {
            let rec=try rules.move(from,to,promo)
            board=rules.board
            turn=rules.turn
            let hangingCp:Int
            if hangingWarning != nil {
                let finalKind=rec.promotion?.first ?? pieceKind
                let movedVal = Self.pieceValueCp[finalKind] ?? 100
                let capVal = rec.captured.flatMap {Self.pieceValueCp[$0.last ?? "p"]} ?? 0
                hangingCp = max(0,movedVal - capVal)
            } else {
                hangingCp = 0
            }
            let leapedOver = pieceKind == "n" && Self.knightLeapedOverBlocker(from:from,to:to,board:beforeBoard)
            let dist=Self.chebyshevDistance(from:from,to:to)
            let isCastle = rec.flags.contains("k") || rec.flags.contains("q")
            let isEP = rec.flags.contains("e")
            let checkEscapeMode:String?
            if wasInCheck {
                if pieceKind == "k" {checkEscapeMode="king"}
                else if rec.captured != nil {checkEscapeMode="capture"}
                else {checkEscapeMode="block"}
            } else {
                checkEscapeMode=nil
            }
            let move=DiscoveryMoveRecord(
                from:rec.from,
                to:rec.to,
                piece:piece,
                color:rec.color,
                captured:rec.captured.map {(rec.color == "w" ? "b" : "w") + $0},
                promotion:rec.promotion,
                uci:rec.uci,
                san:rec.san,
                isCheck:rules.check,
                isCheckmate:rules.checkmate,
                isStalemate:rules.stalemate,
                isCastle:isCastle,
                isEnPassant:isEP,
                isInsufficientMaterial:rules.insufficientMaterial,
                isThreefoldRepetition:rules.threefoldRepetition,
                leapedOverBlocker:leapedOver,
                distance:dist,
                checkEscapeMode:checkEscapeMode
            )
            history.append(move)
            let evidence=Self.extractEvidence(move:move,wasInCheck:wasInCheck,hadPinnedPiece:hadPinnedPiece)
            return .legal(
                move:move,
                unlockedEvidence:evidence,
                hangingWarning:hangingWarning,
                hangingValueCp:hangingCp,
                fenBefore:fenBefore
            )
        } catch {
            return .illegal(
                reason:.offGeometry,
                pieceKind:pieceKind,
                legalDestinations:Array(Set(legalMoves.map(\.to))).sorted(),
                threatRays:[],
                blockerSquare:nil
            )
        }
    }

    // MARK: - Geometry & Evidence Helpers

    public static func kinglessLegalDestinations(from square:String,board:Position)->[String] {
        guard let piece=board[square],piece.count == 2,let (file,rank)=TrainingGeometry.coordinates(square) else {return []}
        let color=piece.first!,kind=piece.last!
        var dests:[String]=[]
        switch kind {
        case "p":
            let dir = color == "w" ? 1 : -1
            let startRank = color == "w" ? 1 : 6
            if let one=TrainingGeometry.square(file,rank + dir),board[one] == nil {
                dests.append(one)
                if rank == startRank,let two=TrainingGeometry.square(file,rank + 2 * dir),board[two] == nil {
                    dests.append(two)
                }
            }
            for df in [-1,1] {
                if let diag=TrainingGeometry.square(file + df,rank + dir),let occ=board[diag],occ.first != color {
                    dests.append(diag)
                }
            }
        default:
            for to in TrainingGeometry.attacks(from:square,board:board) {
                if let occ=board[to] {
                    if occ.first != color {dests.append(to)}
                } else {
                    dests.append(to)
                }
            }
        }
        return dests.sorted()
    }

    private static func classifyGeometryFailure(
        from:String,
        to:String,
        piece:String,
        board:Position
    )->(DiscoveryIllegalReason,String?) {
        guard let (ff,fr)=TrainingGeometry.coordinates(from),
              let (tf,tr)=TrainingGeometry.coordinates(to),
              let color=piece.first,
              let kind=piece.last else {
            return (.offGeometry,nil)
        }
        let df=tf - ff,dr=tr - fr
        switch kind {
        case "p":
            let forward = color == "w" ? 1 : -1
            if dr * forward < 0 {return (.backwardPawn,nil)}
            if df == 0 && dr == forward {
                if let occ=board[to] {
                    return occ.first == color ? (.pawnHeadOnBlocked,to) : (.pawnStraightCapture,to)
                }
            }
            if df == 0 && dr == 2 * forward {
                if let mid=TrainingGeometry.square(ff,fr + forward),board[mid] != nil {
                    return (.pawnHeadOnBlocked,mid)
                }
                if board[to] != nil {
                    return (.pawnStraightCapture,to)
                }
            }
            if abs(df) == 1 && dr == forward && board[to] == nil {
                return (.pawnEmptyDiagonal,nil)
            }
            return (.offGeometry,nil)
        case "r","b","q":
            let straight = (df == 0 && dr != 0) || (dr == 0 && df != 0)
            let diagonal = abs(df) == abs(dr) && df != 0
            let validDir = (kind == "r" && straight) || (kind == "b" && diagonal) || (kind == "q" && (straight || diagonal))
            if validDir {
                let stepF = df == 0 ? 0 : (df > 0 ? 1 : -1)
                let stepR = dr == 0 ? 0 : (dr > 0 ? 1 : -1)
                var f=ff + stepF,r=fr + stepR
                while f != tf || r != tr {
                    if let sq=TrainingGeometry.square(f,r),board[sq] != nil {
                        return (.blockedSlider,sq)
                    }
                    f += stepF;r += stepR
                }
            }
            return (.offGeometry,nil)
        default:
            return (.offGeometry,nil)
        }
    }

    private static func attackRaysToSquares(squares:[String],enemyColor:Character,board:Position)->[DiscoveryThreatRay] {
        var rays:[DiscoveryThreatRay]=[]
        for target in squares {
            for attacker in TrainingGeometry.attackers(of:target,color:enemyColor,board:board).sorted() {
                rays.append(DiscoveryThreatRay(from:attacker,to:target))
            }
        }
        return rays
    }

    private static func isPseudoLegalEnPassant(from:String,to:String,piece:String,enPassantTarget:String?)->Bool {
        guard piece.last == "p",let ep=enPassantTarget,ep == to,
              let (ff,fr)=TrainingGeometry.coordinates(from),
              let (tf,tr)=TrainingGeometry.coordinates(to) else {return false}
        let dir = piece.first == "w" ? 1 : -1
        return abs(tf - ff) == 1 && (tr - fr) == dir
    }

    private static func knightLeapedOverBlocker(from:String,to:String,board:Position)->Bool {
        guard let (ff,fr)=TrainingGeometry.coordinates(from),
              let (tf,tr)=TrainingGeometry.coordinates(to) else {return false}
        let minF=min(ff,tf),maxF=max(ff,tf),minR=min(fr,tr),maxR=max(fr,tr)
        for f in minF...maxF {
            for r in minR...maxR {
                if (f == ff && r == fr) || (f == tf && r == tr) {continue}
                if let sq=TrainingGeometry.square(f,r),board[sq] != nil {
                    return true
                }
            }
        }
        return false
    }

    private static func chebyshevDistance(from:String,to:String)->Int {
        guard let (ff,fr)=TrainingGeometry.coordinates(from),
              let (tf,tr)=TrainingGeometry.coordinates(to) else {return 0}
        return max(abs(tf - ff),abs(tr - fr))
    }

    private static func isPromotionRank(square:String,color:String)->Bool {
        guard let (_,r)=TrainingGeometry.coordinates(square) else {return false}
        return (color == "w" && r == 7) || (color == "b" && r == 0)
    }

    private static func simpleSAN(pieceKind:Character,from:String,to:String,captured:Bool,promotion:String?)->String {
        let cap = captured ? "x" : ""
        let promo = promotion.map {"=" + $0.uppercased()} ?? ""
        if pieceKind == "p" {
            return (captured ? String(from.prefix(1)) + "x" : "") + to + promo
        }
        return String(pieceKind).uppercased() + cap + to + promo
    }

    private static func evaluateKinglessHanging(
        afterBoard:Position,
        from:String,
        to:String,
        movedPiece:String,
        capturedPiece:String?
    )->(HangingPieceWarning?,Int) {
        guard let color=movedPiece.first,let kind=movedPiece.last else {return (nil,0)}
        let enemyColor:Character = color == "w" ? "b" : "w"
        let attackers=TrainingGeometry.attackers(of:to,color:enemyColor,board:afterBoard).sorted()
        guard !attackers.isEmpty else {return (nil,0)}
        let defenders=TrainingGeometry.defenders(of:to,board:afterBoard)
        let movedVal=pieceValueCp[kind] ?? 100
        let capturedVal=capturedPiece.flatMap {pieceValueCp[$0.last ?? "p"]} ?? 0
        let cheapestAttacker=attackers.compactMap {afterBoard[$0]?.last.flatMap {pieceValueCp[$0]}}.min() ?? 900
        let undefendedDrop = defenders.isEmpty && movedVal > capturedVal
        let badExchange = cheapestAttacker < movedVal && (movedVal - capturedVal) >= 200
        guard undefendedDrop || badExchange else {return (nil,0)}
        let warning=HangingPieceWarning(fromSquare:from,toSquare:to,pieceCode:movedPiece,attackerSquares:attackers)
        return (warning,max(0,movedVal - capturedVal))
    }

    /// True if `color` has at least one non-king piece that is absolutely pinned to its King on `board`.
    private static func hasAbsolutelyPinnedPiece(for color:String,board:Position)->Bool {
        guard let kingSq=TrainingGeometry.square(of:color + "k",on:board),
              let (kf,kr)=TrainingGeometry.coordinates(kingSq),
              let ownChar=color.first else {return false}
        let enemyColor:Character = ownChar == "w" ? "b" : "w"
        let dirs:[(Int,Int,Bool)]=[
            (1,0,true),(-1,0,true),(0,1,true),(0,-1,true),
            (1,1,false),(1,-1,false),(-1,1,false),(-1,-1,false)
        ]
        for (df,dr,orthogonal) in dirs {
            var f=kf + df,r=kr + dr
            var firstFriendly:String?=nil
            while let sq=TrainingGeometry.square(f,r) {
                if let p=board[sq],p.count == 2 {
                    if p.first == ownChar {
                        if firstFriendly == nil {
                            firstFriendly=sq
                        } else {
                            break // Two friendly pieces shield the king; no absolute pin on this ray.
                        }
                    } else if p.first == enemyColor {
                        let k=p.last!
                        let matchesRay = orthogonal ? (k == "r" || k == "q") : (k == "b" || k == "q")
                        if firstFriendly != nil && matchesRay {
                            return true
                        }
                        break
                    }
                }
                f += df;r += dr
            }
        }
        return false
    }

    private static func extractEvidence(move:DiscoveryMoveRecord,wasInCheck:Bool,hadPinnedPiece:Bool)->[DiscoveryRuleID] {
        var evidence:[DiscoveryRuleID]=[.turnAlternation]
        guard let kind=move.piece.last else {return evidence}
        if move.captured != nil {evidence.append(.captureDisplacement)}
        switch kind {
        case "r":
            if move.distance >= 2 {evidence.append(.rookRay)}
        case "b":
            if move.distance >= 2 || move.captured != nil {evidence.append(.bishopDiagonal)}
        case "q":
            evidence.append(.queenCombined)
        case "p":
            if move.captured != nil {evidence.append(.pawnDiagonalCapture)}
            else {evidence.append(.pawnForward)}
            if move.promotion != nil {evidence.append(.pawnPromotion)}
            if move.isEnPassant {evidence.append(.enPassantSpecial)}
        case "n":
            evidence.append(.knightLeap)
        case "k":
            if move.isCastle {evidence.append(.castlingSpecial)}
            else {evidence.append(.kingStepAndForbiddenSquare)}
        default:
            break
        }
        if move.isCheck {evidence.append(.checkConcept)}
        if wasInCheck {evidence.append(.checkResolutionTriad)}
        if hadPinnedPiece {evidence.append(.pinnedPieceConstraint)}
        if move.isCheckmate {evidence.append(.checkmateWin)}
        if move.isStalemate {evidence.append(.stalemateDraw)}
        if move.isInsufficientMaterial || move.isThreefoldRepetition {evidence.append(.drawConditions)}
        return evidence
    }
}
