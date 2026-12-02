import CheckmateAssets
import Foundation

/// A visual 1-2 move punishment sequence played on the board after a mistake (F-08).
public struct RefutationResult:Codable,Equatable,Sendable {
    public let movesUci:[String]
    public let movesSan:[String]
    public let threatSquare:String?
    public let reason:String

    public init(movesUci:[String],movesSan:[String],threatSquare:String?=nil,reason:String) {
        self.movesUci=movesUci
        self.movesSan=movesSan
        self.threatSquare=threatSquare
        self.reason=reason
    }
}

/// Service contract implemented in `CheckmateApplication` to produce 100% legal refutation animations across Stage 0-4.
@MainActor public protocol RefutationService:AnyObject {
    func refute(fenAfterWrongMove:String,movedTo:String?)async throws -> RefutationResult?
}

/// Service contract implemented in `CheckmateEngine` for the 3-tier calibrated Stage 1 pedagogical opponent.
public protocol PedagogicalOpponentService:AnyObject {
    func chooseMove(fen:String,tier:PedagogicalTier,seed:UInt64)throws -> PedagogicalMoveChoice
}

/// Warning produced by the Stage 1 hanging-piece guardrail before a kid commits an obvious blunder (F-10).
public struct HangingPieceWarning:Codable,Equatable,Sendable {
    public let fromSquare:String
    public let toSquare:String
    public let pieceCode:String
    public let attackerSquares:[String]

    public init(fromSquare:String,toSquare:String,pieceCode:String,attackerSquares:[String]) {
        self.fromSquare=fromSquare
        self.toSquare=toSquare
        self.pieceCode=pieceCode
        self.attackerSquares=attackerSquares
    }
}

/// One move chosen by the calibrated 3-tier pedagogical opponent (F-10).
public struct PedagogicalMoveChoice:Codable,Equatable,Sendable {
    public let uci:String
    public let san:String
    public let tier:PedagogicalTier
    /// True when the Gentle tier intentionally offered a clear tactical bait (hanging piece or mate-in-1 window).
    public let offeredTacticalOpportunity:Bool

    public init(uci:String,san:String,tier:PedagogicalTier,offeredTacticalOpportunity:Bool) {
        self.uci=uci
        self.san=san
        self.tier=tier
        self.offeredTacticalOpportunity=offeredTacticalOpportunity
    }
}
