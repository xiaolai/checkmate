import CheckmateAssets
import CheckmateDomain
import Foundation

/// Stage 1 Hanging-Piece Guardrail (F-10): warns a young learner once before committing
/// an obvious move that drops a piece onto an undefended or losing-exchange square.
public enum HangingPieceGuardrail {
    private static let pieceValue:[Character:Int]=["p":1,"n":3,"b":3,"r":5,"q":9,"k":100]

    /// Inspects a candidate legal move `(from, to, promotion)` on `fen`.
    /// Returns a `HangingPieceWarning` if the moved piece lands en prise (undefended and attacked,
    /// or attacked by a strictly cheaper piece) without delivering checkmate or capturing equal/greater value.
    public static func check(fen:String,from:String,to:String,promotion:String="q")throws -> HangingPieceWarning? {
        let rules=try ChessRules(fen:fen)
        let beforeBoard=try rules.currentBoard()
        guard let movingPiece=beforeBoard[from],movingPiece.first != nil else {return nil}
        let capturedValue=beforeBoard[to].flatMap {pieceValue[$0.last ?? "p"]} ?? 0

        let moved=try rules.move(from,to,promotion)
        if try rules.isCheckmate() {return nil}

        let afterBoard=try rules.currentBoard()
        let landedPiece=afterBoard[moved.to] ?? movingPiece
        let landedKind=landedPiece.last ?? "p"
        let landedVal=pieceValue[landedKind] ?? 1

        // Check enemy legal captures onto `moved.to` (respecting pins and king safety!).
        let enemyCaptures=try rules.legalMoves().filter {$0.to == moved.to}
        guard !enemyCaptures.isEmpty else {return nil}

        let attackers=enemyCaptures.map(\.from).sorted()
        let cheapestAttackerVal=enemyCaptures.compactMap {pieceValue[$0.piece.first ?? "p"]}.min() ?? 9
        let defenders=TrainingGeometry.defenders(of:moved.to,board:afterBoard)

        // Warn when:
        // 1) Completely undefended and captured value was strictly less than our piece's value, OR
        // 2) Defended, but a strictly lower-value enemy piece can capture it for a net material loss.
        let undefendedDrop = defenders.isEmpty && (landedVal > capturedValue)
        let badExchange = (cheapestAttackerVal < landedVal) && ((landedVal - capturedValue) >= 2)
        guard undefendedDrop || badExchange else {return nil}

        return HangingPieceWarning(fromSquare:from,toSquare:moved.to,pieceCode:landedPiece,attackerSquares:attackers)
    }
}
