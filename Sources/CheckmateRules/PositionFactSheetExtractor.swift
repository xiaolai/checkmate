import CheckmateAssets
import CheckmateDomain
import Foundation

/// Deterministic tactical & structural board fact extractor (F-25, G-TRUTH-08).
/// Pure Swift computation over `ChessRules` + `TrainingGeometry` — zero LLM guessing.
/// Computes material balance, hanging pieces, per-square attack/defense counts,
/// pins, forks, skewers, removing-the-defender, back-rank weakness, king escape squares, and passed pawns.
public enum PositionFactSheetExtractor {
    private static let pieceValue:[Character:Int]=["p":1,"n":3,"b":3,"r":5,"q":9,"k":100]

    public static func extract(
        fen:String,
        engineTopLines:[EngineCandidateFact]=[],
        maiaTopMoves:[MaiaMoveProbability]=[]
    )throws -> PositionFactSheet {
        let rules=try ChessRules(fen:fen)
        let board=try rules.currentBoard()
        let sideToMove=try rules.currentTurn()
        let inCheck=try rules.isCheck()
        let legal=try rules.legalMoves()
        let legalSan=legal.map(\.san)
        let legalUci=legal.map(\.uci)

        // 1. Material balance (White - Black in pawns)
        var materialWhite=0
        for (_,piece) in board where piece.count == 2 {
            let kind=piece.last!
            guard kind != "k" else {continue}
            let val=pieceValue[kind] ?? 0
            materialWhite += (piece.first == "w") ? val : -val
        }

        // 2. Per-square attack/defense counts & hanging pieces
        var pressures:[SquarePressureFact]=[]
        var hanging:[SquarePressureFact]=[]
        for sq in board.keys.sorted() {
            guard let piece=board[sq],piece.count == 2 else {continue}
            let color=piece.first!
            let kind=piece.last!
            let wAtk=TrainingGeometry.attackers(of:sq,color:"w",board:board).count
            let bAtk=TrainingGeometry.attackers(of:sq,color:"b",board:board).count
            let enemyAtk = (color == "w") ? bAtk : wAtk
            let ownDef = (color == "w") ? wAtk : bAtk
            let isHanging = (kind != "k") && enemyAtk > 0 && ownDef == 0
            let fact=SquarePressureFact(square:sq,piece:piece,whiteAttackers:wAtk,blackAttackers:bAtk,isHanging:isHanging)
            pressures.append(fact)
            if isHanging {hanging.append(fact)}
        }

        // 3. King escape squares & Back-rank weakness
        let whiteKingEsc=kingEscapeSquares(color:"w",board:board)
        let blackKingEsc=kingEscapeSquares(color:"b",board:board)
        let backRankWeakW=isBackRankWeak(color:"w",board:board)
        let backRankWeakB=isBackRankWeak(color:"b",board:board)

        // 4. Passed pawns
        let passedW=passedPawns(color:"w",board:board)
        let passedB=passedPawns(color:"b",board:board)

        // 5. Geometric tactical motifs: pins, skewers, forks, removing-the-defender, back-rank weakness, hanging pieces
        var motifs:[TacticalMotifFact]=[]
        motifs += detectPinsAndSkewers(board:board)
        motifs += detectForks(board:board)
        motifs += detectRemovingDefender(board:board)
        for h in hanging {
            let enemySide = h.piece.first == "w" ? "b" : "w"
            motifs.append(TacticalMotifFact(
                kind:"hanging",
                side:enemySide,
                attackerSquare:nil,
                targetSquares:[h.square],
                summary:String(localized:"Undefended piece on \(h.square).",bundle:.checkmate)
            ))
        }
        if backRankWeakW {
            motifs.append(TacticalMotifFact(kind:"back_rank",side:"b",attackerSquare:nil,targetSquares:TrainingGeometry.square(of:"wk",on:board).map {[$0]} ?? [],summary:String(localized:"White's back rank is vulnerable.",bundle:.checkmate)))
        }
        if backRankWeakB {
            motifs.append(TacticalMotifFact(kind:"back_rank",side:"w",attackerSquare:nil,targetSquares:TrainingGeometry.square(of:"bk",on:board).map {[$0]} ?? [],summary:String(localized:"Black's back rank is vulnerable.",bundle:.checkmate)))
        }

        return PositionFactSheet(
            schemaVersion:1,
            fen:try rules.currentFEN(),
            sideToMove:sideToMove,
            inCheck:inCheck,
            legalMoveCount:legal.count,
            legalMovesSan:legalSan,
            legalMovesUci:legalUci,
            occupiedSquares:board,
            materialBalanceWhite:materialWhite,
            hangingPieces:hanging,
            squarePressures:pressures,
            motifs:motifs,
            whiteKingEscapeSquares:whiteKingEsc,
            blackKingEscapeSquares:blackKingEsc,
            passedPawnsWhite:passedW,
            passedPawnsBlack:passedB,
            backRankWeakWhite:backRankWeakW,
            backRankWeakBlack:backRankWeakB,
            engineTopLines:engineTopLines,
            maiaTopMoves:maiaTopMoves
        )
    }

    // MARK: - Geometric Motif Detectors

    private static func kingEscapeSquares(color:Character,board:Position)->[String] {
        guard let kingSq=TrainingGeometry.square(of:String(color)+"k",on:board) else {return []}
        let enemy:Character = color == "w" ? "b" : "w"
        var withoutKing=board
        withoutKing.removeValue(forKey:kingSq)
        var escapes:[String]=[]
        for dst in TrainingGeometry.attacks(from:kingSq,board:board).sorted() {
            if let occ=board[dst],occ.first == color {continue}
            var after=withoutKing
            after[dst]=String(color) + "k"
            if TrainingGeometry.attackers(of:dst,color:enemy,board:after).isEmpty {
                escapes.append(dst)
            }
        }
        return escapes
    }

    private static func isBackRankWeak(color:Character,board:Position)->Bool {
        guard let kingSq=TrainingGeometry.square(of:String(color)+"k",on:board),
              let (kf,kr)=TrainingGeometry.coordinates(kingSq) else {return false}
        let backRank = (color == "w") ? 0 : 7
        guard kr == backRank else {return false}
        let secondRank = (color == "w") ? 1 : 6
        // King is trapped on the back rank if every forward-adjacent square is blocked by own pieces or attacked by enemy.
        let enemy:Character = color == "w" ? "b" : "w"
        var forwardFlight=false
        for df in -1...1 {
            guard let sq=TrainingGeometry.square(kf + df,secondRank) else {continue}
            let blockedByOwn = board[sq]?.first == color
            let attackedByEnemy = !TrainingGeometry.attackers(of:sq,color:enemy,board:board).isEmpty
            if !blockedByOwn && !attackedByEnemy {
                forwardFlight=true
            }
        }
        guard !forwardFlight else {return false}
        // A back-rank check requires lateral exposure on the back rank (at least one adjacent back-rank square
        // is empty or holds an enemy piece; a king boxed between its own Q and B on move 1 is not back-rank weak).
        var lateralExposure=false
        for df in [-1,1] {
            if let adj=TrainingGeometry.square(kf + df,backRank) {
                if board[adj]?.first != color {
                    lateralExposure=true
                    break
                }
            }
        }
        guard lateralExposure else {return false}
        // And enemy actually has a major sliding piece (rook or queen) capable of exploiting the back rank.
        return board.values.contains {$0.first == enemy && ($0.last == "r" || $0.last == "q")}
    }

    private static func passedPawns(color:Character,board:Position)->[String] {
        let enemyPawn = (color == "w") ? "bp" : "wp"
        let dir = (color == "w") ? 1 : -1
        var out:[String]=[]
        for (sq,piece) in board.sorted(by:{$0.key < $1.key}) where piece == String(color) + "p" {
            guard let (pf,pr)=TrainingGeometry.coordinates(sq) else {continue}
            var blocked=false
            var r=pr + dir
            while (0..<8).contains(r) {
                for df in -1...1 {
                    if let checkSq=TrainingGeometry.square(pf + df,r),board[checkSq] == enemyPawn {
                        blocked=true
                        break
                    }
                }
                if blocked {break}
                r += dir
            }
            if !blocked {out.append(sq)}
        }
        return out
    }

    /// Detects exact absolute & relative pins (lower-value piece in front of higher-value piece/king)
    /// and skewers (higher-value piece/king in front of valuable piece on the same slider ray).
    private static func detectPinsAndSkewers(board:Position)->[TacticalMotifFact] {
        var out:[TacticalMotifFact]=[]
        for (sq,piece) in board.sorted(by:{$0.key < $1.key}) where piece.count == 2 {
            let color=piece.first!,kind=piece.last!
            let dirs:[(Int,Int)]
            switch kind {
            case "b":dirs=TrainingGeometry.diagonal
            case "r":dirs=TrainingGeometry.straight
            case "q":dirs=TrainingGeometry.straight + TrainingGeometry.diagonal
            default:continue
            }
            guard let (fx,fy)=TrainingGeometry.coordinates(sq) else {continue}
            let enemy:Character = color == "w" ? "b" : "w"

            for (dx,dy) in dirs {
                var x=fx + dx,y=fy + dy
                var firstHit:(sq:String,piece:String)?
                var secondHit:(sq:String,piece:String)?
                while let cur=TrainingGeometry.square(x,y) {
                    if let occ=board[cur] {
                        if firstHit == nil {
                            if occ.first != enemy {break}
                            firstHit=(cur,occ)
                        } else {
                            if occ.first == enemy {secondHit=(cur,occ)}
                            break
                        }
                    }
                    x += dx;y += dy
                }
                guard let first=firstHit,let second=secondHit else {continue}
                let v1=pieceValue[first.piece.last ?? "p"] ?? 1
                let v2=pieceValue[second.piece.last ?? "p"] ?? 1
                let attackerVal=pieceValue[kind] ?? 3

                if second.piece.last == "k" || (v2 > v1 && v2 >= 5 && v1 < v2) {
                    // Pin: front enemy piece shields the king, a strictly higher-value piece than the pinner,
                    // or an undefended rook/queen behind it.
                    let secondDefended = !TrainingGeometry.attackers(of:second.sq,color:enemy,board:board).isEmpty
                    if second.piece.last == "k" || attackerVal < v2 || (attackerVal == v2 && !secondDefended) {
                        out.append(TacticalMotifFact(
                            kind:"pin",
                            side:String(color),
                            attackerSquare:sq,
                            targetSquares:[first.sq,second.sq],
                            summary:String(localized:"Piece on \(first.sq) is pinned to \(second.sq) by \(sq).",bundle:.checkmate)
                        ))
                    }
                } else if first.piece.last == "k" || (v1 > v2 && v2 >= 3) {
                    // Skewer: high-value front piece (or king) is attacked and exposes a valuable piece behind it.
                    out.append(TacticalMotifFact(
                        kind:"skewer",
                        side:String(color),
                        attackerSquare:sq,
                        targetSquares:[first.sq,second.sq],
                        summary:String(localized:"Piece on \(sq) skewers \(first.sq) and \(second.sq).",bundle:.checkmate)
                    ))
                }
            }
        }
        return out
    }

    /// Detects active forks: a single piece simultaneously attacking >= 2 high-value or undefended enemy pieces.
    private static func detectForks(board:Position)->[TacticalMotifFact] {
        var out:[TacticalMotifFact]=[]
        for (sq,piece) in board.sorted(by:{$0.key < $1.key}) where piece.count == 2 {
            let color=piece.first!,kind=piece.last!
            guard kind != "k" else {continue}
            let enemy:Character = color == "w" ? "b" : "w"
            let attackerVal=pieceValue[kind] ?? 3
            var valuableTargets:[String]=[]
            for dst in TrainingGeometry.attacks(from:sq,board:board).sorted() {
                guard let occ=board[dst],occ.first == enemy else {continue}
                let targetVal=pieceValue[occ.last ?? "p"] ?? 1
                let defended = !TrainingGeometry.attackers(of:dst,color:enemy,board:board).isEmpty
                // Target is fork-worthy if it is the king, strictly higher value than attacker, or undefended non-pawn.
                if occ.last == "k" || targetVal > attackerVal || (!defended && targetVal >= 3) {
                    valuableTargets.append(dst)
                }
            }
            if valuableTargets.count >= 2 {
                out.append(TacticalMotifFact(
                    kind:"fork",
                    side:String(color),
                    attackerSquare:sq,
                    targetSquares:valuableTargets,
                    summary:String(localized:"Piece on \(sq) forks \(valuableTargets.joined(separator:", ")).",bundle:.checkmate)
                ))
            }
        }
        return out
    }

    /// Detects overworked/sole defenders that are themselves under attack ("removing the defender").
    private static func detectRemovingDefender(board:Position)->[TacticalMotifFact] {
        var out:[TacticalMotifFact]=[]
        for (sq,piece) in board.sorted(by:{$0.key < $1.key}) where piece.count == 2 {
            let color=piece.first!,kind=piece.last!
            guard kind != "k" else {continue}
            let enemy:Character = color == "w" ? "b" : "w"
            let attackers=TrainingGeometry.attackers(of:sq,color:enemy,board:board)
            guard !attackers.isEmpty else {continue}
            let defenders=TrainingGeometry.attackers(of:sq,color:color,board:board)
            // Sole defender of an attacked piece that is itself attacked by the enemy!
            if defenders.count == 1,let soleDef=defenders.first,board[soleDef]?.last != "k" {
                let defAttackers=TrainingGeometry.attackers(of:soleDef,color:enemy,board:board)
                if !defAttackers.isEmpty {
                    out.append(TacticalMotifFact(
                        kind:"removing_defender",
                        side:String(enemy),
                        attackerSquare:defAttackers.sorted().first,
                        targetSquares:[soleDef,sq],
                        summary:String(localized:"Defender on \(soleDef) protects \(sq) while under attack.",bundle:.checkmate)
                    ))
                }
            }
        }
        return out
    }
}
