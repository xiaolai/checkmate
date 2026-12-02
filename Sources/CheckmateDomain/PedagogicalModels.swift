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

/// Request payload for `DiscoveryOpponentService` across kingless (`W0–W3`) and full-rule (`W4–W6`) worlds.
public struct DiscoveryOpponentRequest:Codable,Equatable,Sendable {
    public let world:MicroWorldID
    public let board:Position
    public let fen:String?
    public let whiteToMove:Bool
    public let frontierRule:DiscoveryRuleID
    public let allowCheckmate:Bool
    public let chaosKind:DiscoveryChaosKind?
    public let lastLearnerMoveFrom:String?
    public let lastLearnerMoveTo:String?
    public let preferredUCIs:[String]?
    public let seed:UInt64

    public init(
        world:MicroWorldID,
        board:Position,
        fen:String?=nil,
        whiteToMove:Bool=false,
        frontierRule:DiscoveryRuleID,
        allowCheckmate:Bool?=nil,
        chaosKind:DiscoveryChaosKind?=nil,
        lastLearnerMoveFrom:String?=nil,
        lastLearnerMoveTo:String?=nil,
        preferredUCIs:[String]?=nil,
        seed:UInt64=0
    ) {
        self.world=world
        self.board=board
        self.fen=fen
        self.whiteToMove=whiteToMove
        self.frontierRule=frontierRule
        self.allowCheckmate=allowCheckmate ?? (frontierRule >= .checkmateWin)
        self.chaosKind=chaosKind
        self.lastLearnerMoveFrom=lastLearnerMoveFrom
        self.lastLearnerMoveTo=lastLearnerMoveTo
        self.preferredUCIs=preferredUCIs
        self.seed=seed
    }
}

/// Move chosen by `DiscoveryOpponentService` with pedagogical provenance.
public struct DiscoveryOpponentMove:Codable,Equatable,Sendable {
    public let from:String
    public let to:String
    public let promotion:String?
    public let uci:String
    public let san:String?
    public let stagedRule:DiscoveryRuleID?
    public let capturedHanging:Bool
    public let isCheck:Bool

    public init(
        from:String,
        to:String,
        promotion:String?=nil,
        uci:String,
        san:String?=nil,
        stagedRule:DiscoveryRuleID?=nil,
        capturedHanging:Bool=false,
        isCheck:Bool=false
    ) {
        self.from=from
        self.to=to
        self.promotion=promotion
        self.uci=uci
        self.san=san
        self.stagedRule=stagedRule
        self.capturedHanging=capturedHanging
        self.isCheck=isCheck
    }
}

/// Service contract implemented in `CheckmateEngine` (`DiscoveryMoveSelector`) and consumed by `CheckmateApplication`.
public protocol DiscoveryOpponentService:AnyObject,Sendable {
    func chooseMove(request:DiscoveryOpponentRequest)async throws -> DiscoveryOpponentMove?
    func bestAlternativeMove(fen:String,excludingUci:String)->(uci:String,san:String)?
}

public extension DiscoveryOpponentService {
    func bestAlternativeMove(fen:String,excludingUci:String)->(uci:String,san:String)? {nil}
}
