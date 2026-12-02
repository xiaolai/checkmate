import CheckmateAssets
import Foundation

// MARK: - 18-Rule Discovery DAG (R01–R18)

/// The 18 atomic chess rules discovered organically through board interaction (`W0`–`W6`).
public enum DiscoveryRuleID:String,CaseIterable,Codable,Hashable,Comparable,Sendable {
    case turnAlternation="R01"
    case rookRay="R02"
    case captureDisplacement="R03"
    case bishopDiagonal="R04"
    case queenCombined="R05"
    case pawnForward="R06"
    case pawnDiagonalCapture="R07"
    case knightLeap="R08"
    case pawnPromotion="R09"
    case kingStepAndForbiddenSquare="R10"
    case checkConcept="R11"
    case checkResolutionTriad="R12"
    case pinnedPieceConstraint="R13"
    case checkmateWin="R14"
    case stalemateDraw="R15"
    case castlingSpecial="R16"
    case enPassantSpecial="R17"
    case drawConditions="R18"

    public var ordinal:Int {
        Int(rawValue.dropFirst()) ?? 0
    }

    public static func < (lhs:DiscoveryRuleID,rhs:DiscoveryRuleID)->Bool {
        lhs.ordinal < rhs.ordinal
    }

    public var slug:String {
        switch self {
        case .turnAlternation:return "turn_alternation"
        case .rookRay:return "rook_ray"
        case .captureDisplacement:return "capture_displacement"
        case .bishopDiagonal:return "bishop_diagonal"
        case .queenCombined:return "queen_combined"
        case .pawnForward:return "pawn_forward"
        case .pawnDiagonalCapture:return "pawn_diagonal_capture"
        case .knightLeap:return "knight_leap"
        case .pawnPromotion:return "pawn_promotion"
        case .kingStepAndForbiddenSquare:return "king_step_and_forbidden_square"
        case .checkConcept:return "check_concept"
        case .checkResolutionTriad:return "check_resolution_triad"
        case .pinnedPieceConstraint:return "pinned_piece_constraint"
        case .checkmateWin:return "checkmate_win"
        case .stalemateDraw:return "stalemate_draw"
        case .castlingSpecial:return "castling_special"
        case .enPassantSpecial:return "en_passant_special"
        case .drawConditions:return "draw_conditions"
        }
    }

    public var prerequisites:[DiscoveryRuleID] {
        switch self {
        case .turnAlternation:return []
        case .rookRay:return [.turnAlternation]
        case .captureDisplacement:return [.rookRay]
        case .bishopDiagonal:return [.captureDisplacement]
        case .queenCombined:return [.rookRay,.bishopDiagonal]
        case .pawnForward:return [.turnAlternation]
        case .pawnDiagonalCapture:return [.pawnForward]
        case .knightLeap:return [.pawnForward]
        case .pawnPromotion:return [.pawnForward,.queenCombined]
        case .kingStepAndForbiddenSquare:return [.captureDisplacement,.bishopDiagonal]
        case .checkConcept:return [.kingStepAndForbiddenSquare]
        case .checkResolutionTriad:return [.checkConcept]
        case .pinnedPieceConstraint:return [.checkResolutionTriad,.rookRay,.bishopDiagonal]
        case .checkmateWin:return [.checkResolutionTriad]
        case .stalemateDraw:return [.checkmateWin]
        case .castlingSpecial:return [.kingStepAndForbiddenSquare,.rookRay,.checkConcept]
        case .enPassantSpecial:return [.pawnDiagonalCapture,.turnAlternation]
        case .drawConditions:return [.checkmateWin,.stalemateDraw]
        }
    }

    public var world:MicroWorldID {
        switch self {
        case .turnAlternation,.rookRay,.captureDisplacement:return .w0
        case .bishopDiagonal:return .w1
        case .queenCombined,.pawnForward,.pawnDiagonalCapture,.knightLeap:return .w2
        case .pawnPromotion:return .w3
        case .kingStepAndForbiddenSquare,.checkConcept,.checkResolutionTriad,.pinnedPieceConstraint,.checkmateWin:return .w4
        case .stalemateDraw,.castlingSpecial,.enPassantSpecial,.drawConditions:return .w5
        }
    }

    /// Number of clean demonstrations required to consider this rule mastered.
    public var masteryThreshold:Int {
        switch self {
        case .turnAlternation,.rookRay,.captureDisplacement,.bishopDiagonal,.pawnForward,.knightLeap,.checkResolutionTriad:
            return 2
        case .kingStepAndForbiddenSquare:
            return 3
        case .queenCombined:
            return 2
        default:
            return 1
        }
    }

    /// Unified FSRS card reference for this rule node (`isPosition == false`).
    public var progressRef:UnifiedProgressRef {
        .discoveryRule(rawValue)
    }
}

/// Deterministic topological queries over the 18-rule Discovery DAG.
public enum DiscoveryRuleGraph {
    public static let allRules:[DiscoveryRuleID]=DiscoveryRuleID.allCases

    /// Kahn's topological sort; returns nil if a cycle exists.
    public static func topologicalOrder()->[DiscoveryRuleID]? {
        var inDegree:[DiscoveryRuleID:Int]=[:]
        var dependents:[DiscoveryRuleID:[DiscoveryRuleID]]=[:]
        for rule in allRules {
            inDegree[rule]=rule.prerequisites.count
            for prereq in rule.prerequisites {
                dependents[prereq,default:[]].append(rule)
            }
        }
        var queue=allRules.filter {(inDegree[$0] ?? 0) == 0}.sorted()
        var order:[DiscoveryRuleID]=[]
        while !queue.isEmpty {
            let current=queue.removeFirst()
            order.append(current)
            for next in (dependents[current] ?? []).sorted() {
                let remaining=(inDegree[next] ?? 1) - 1
                inDegree[next]=remaining
                if remaining == 0 {
                    queue.append(next)
                    queue.sort()
                }
            }
        }
        return order.count == allRules.count ? order : nil
    }

    public static func isAcyclic()->Bool {
        topologicalOrder() != nil
    }

    /// Every rule reachable from `R01` following prerequisite -> dependent edges.
    public static func reachableFromRoot()->Set<DiscoveryRuleID> {
        var dependents:[DiscoveryRuleID:[DiscoveryRuleID]]=[:]
        for rule in allRules {
            for prereq in rule.prerequisites {
                dependents[prereq,default:[]].append(rule)
            }
        }
        var visited:Set<DiscoveryRuleID>=[.turnAlternation]
        var stack:[DiscoveryRuleID]=[.turnAlternation]
        while let current=stack.popLast() {
            for next in dependents[current] ?? [] where visited.insert(next).inserted {
                stack.append(next)
            }
        }
        return visited
    }

    public static func rules(in world:MicroWorldID)->[DiscoveryRuleID] {
        allRules.filter {$0.world == world}
    }

    /// Returns the single active frontier rule (`activeRuleBudget == 1`) for the current board world.
    /// Prefers an unmastered rule in `world` whose prerequisites are satisfied; falls back to the earliest
    /// unmastered rule in the DAG whose prerequisites are satisfied, or `.drawConditions` once all 18 are mastered.
    public static func frontierRule(mastered:Set<DiscoveryRuleID>,world:MicroWorldID)->DiscoveryRuleID {
        let ready=allRules.filter {rule in
            !mastered.contains(rule) && rule.prerequisites.allSatisfy {mastered.contains($0)}
        }
        if let inWorld=ready.first(where:{$0.world == world}) {
            return inWorld
        }
        if let earliestReady=ready.first {
            return earliestReady
        }
        if let nextUnmastered=allRules.first(where:{!mastered.contains($0)}) {
            return nextUnmastered
        }
        return .drawConditions
    }
}

// MARK: - Micro-Worlds (W0–W6)

/// Progressive 8x8 Studio board worlds from 3–4 kingless pieces (`W0`) to full 32-piece chess (`W6`).
public enum MicroWorldID:String,CaseIterable,Codable,Hashable,Comparable,Sendable {
    case w0="W0"
    case w1="W1"
    case w2="W2"
    case w3="W3"
    case w4="W4"
    case w5="W5"
    case w6="W6"

    public var index:Int {
        Int(rawValue.dropFirst()) ?? 0
    }

    public static func < (lhs:MicroWorldID,rhs:MicroWorldID)->Bool {
        lhs.index < rhs.index
    }

    /// `W0–W3` run on the pure-Swift kingless engine; `W4–W6` hand off seamlessly to `ChessRules`.
    public var usesStandardRules:Bool {
        index >= 4
    }

    public var title:String {
        switch self {
        case .w0:return String(localized:"Discovery · Open Line",bundle:.checkmate)
        case .w1:return String(localized:"Discovery · Crossed Paths",bundle:.checkmate)
        case .w2:return String(localized:"Discovery · Obstacles & Leaps",bundle:.checkmate)
        case .w3:return String(localized:"Discovery · The Far Rank",bundle:.checkmate)
        case .w4:return String(localized:"Discovery · The Royal Piece",bundle:.checkmate)
        case .w5:return String(localized:"Discovery · Special Laws",bundle:.checkmate)
        case .w6:return String(localized:"Discovery · Full Board",bundle:.checkmate)
        }
    }

    public var next:MicroWorldID? {
        let all=Self.allCases
        guard let i=all.firstIndex(of:self),i + 1 < all.count else {return nil}
        return all[i + 1]
    }

    public var entryInvitation:String {
        DiscoveryCaptionCatalog.worldInvitation(for:self).text
    }

    /// Initial 8x8 board layout for kingless worlds (`W0–W3`) and matching piece map for `W4–W6`.
    public var seedBoard:Position {
        switch self {
        case .w0:
            // White Rook vs 3 Black Pawns on open files/ranks, 2–4 squares away.
            return ["d1":"wr","d5":"bp","a6":"bp","g5":"bp"]
        case .w1:
            // White Bishop + Rook vs 3 Black Pawns + 1 Black Bishop.
            return ["c1":"wb","a1":"wr","f4":"bp","b5":"bp","e6":"bp","f8":"bb"]
        case .w2:
            // Pawn front creating a blockade + Knight + Queen vs Black Pawns + Knight.
            return ["d4":"wp","e4":"wp","b1":"wn","d1":"wq","d5":"bp","e5":"bp","c6":"bp","g8":"bn"]
        case .w3:
            // 3 White Pawns (one advanced on 6th rank) + Rook vs 3 Black Pawns + Rook.
            return ["d6":"wp","b5":"wp","f4":"wp","a1":"wr","b7":"bp","f7":"bp","h6":"bp","h8":"br"]
        case .w4:
            // Kings enter: minimal K+R+P vs K+R+P so Black can naturally stage checks (R12) and pins (R13).
            return ["e1":"wk","a1":"wr","b2":"wp","e8":"bk","h8":"br","f7":"bp"]
        case .w5:
            // Open e1-h1 for castling, 5th-rank white pawn vs 7th-rank black pawns for En Passant & Stalemate.
            return [
                "e1":"wk","h1":"wr","a1":"wr","d1":"wq","d5":"wp","f2":"wp","g2":"wp","h2":"wp",
                "e8":"bk","a8":"br","h8":"br","c7":"bp","e7":"bp","f7":"bp","g7":"bp"
            ]
        case .w6:
            return Onboarding.FirstMove.startingPieces
        }
    }

    /// Standard FEN for `W4–W6` (`ChessRules` active); nil for kingless `W0–W3`.
    public var seedFEN:String? {
        switch self {
        case .w0,.w1,.w2,.w3:
            return nil
        case .w4:
            return "4k2r/5p2/8/8/8/8/1P6/R3K3 w - - 0 1"
        case .w5:
            return "r3k2r/2p1ppp1/8/3P4/8/8/5PPP/R2QK2R w KQkq - 0 1"
        case .w6:
            return "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        }
    }
}

// MARK: - Chaos Classifier & Illegal Reasons

/// The 5 deterministic chaos archetypes observed when a learner pokes around unstructured.
public enum DiscoveryChaosKind:String,CaseIterable,Codable,Hashable,Sendable {
    /// Type 1: Dragging a piece off its legal geometry or onto own piece.
    case illegalGeometry
    /// Type 2: Repeatedly slamming a slider or pawn into a blocked path.
    case blockedPathFrustration
    /// Type 3: Stepping into check, ignoring active check, or moving a pinned piece.
    case kingSafetyViolation
    /// Type 4: Aimless back-and-forth shuffling or 4+ quiet non-contact plies.
    case aimlessShuffling
    /// Type 5: Deliberate piece-throwing / self-sabotage (>=300cp free drops).
    case deliberateSabotage
}

/// Fine-grained illegal move reason returned by `DiscoveryBoardEngine`.
public enum DiscoveryIllegalReason:String,CaseIterable,Codable,Hashable,Sendable {
    case offGeometry
    case friendlyOccupied
    case backwardPawn
    case pawnStraightCapture
    case pawnEmptyDiagonal
    case blockedSlider
    case pawnHeadOnBlocked
    case kingIntoAttack
    case ignoredActiveCheck
    case movedPinnedPiece
    case illegalCastling
    case wrongTurn
    case noPiece

    public var chaosKind:DiscoveryChaosKind? {
        switch self {
        case .offGeometry,.friendlyOccupied,.backwardPawn,.pawnStraightCapture,.pawnEmptyDiagonal:
            return .illegalGeometry
        case .blockedSlider,.pawnHeadOnBlocked:
            return .blockedPathFrustration
        case .kingIntoAttack,.ignoredActiveCheck,.movedPinnedPiece,.illegalCastling:
            return .kingSafetyViolation
        case .wrongTurn,.noPiece:
            return nil
        }
    }
}

/// Optional contextual "Yes, And..." action surfaced in the Control Bar (keeping <= 5 items).
public enum DiscoveryAction:String,Codable,Equatable,Sendable {
    case introduceKnight
    case advanceFullBoard
    case resetBoard
}

/// A single calm, <=15-word Cedar caption anchored to the board or status bar.
public struct DiscoveryCaption:Codable,Equatable,Sendable {
    public let key:String
    public let text:String
    public let anchorSquare:String?
    public let ruleID:DiscoveryRuleID?
    public let chaosKind:DiscoveryChaosKind?

    public init(key:String,text:String,anchorSquare:String?=nil,ruleID:DiscoveryRuleID?=nil,chaosKind:DiscoveryChaosKind?=nil) {
        self.key=key
        self.text=text
        self.anchorSquare=anchorSquare
        self.ruleID=ruleID
        self.chaosKind=chaosKind
    }
}

// MARK: - Persistence State (profile_extras["discovery_mastery_v1"])

/// Per-profile Discovery Agent state persisted losslessly in `LearnerStore` `profile_extras`.
public struct DiscoveryMasteryState:Codable,Equatable,Sendable {
    public static let profileExtraKey="discovery_mastery_v1"
    public static let currentSchemaVersion=1

    public var schemaVersion:Int
    public var currentWorld:MicroWorldID
    public var masteredRules:Set<DiscoveryRuleID>
    public var evidenceCounts:[DiscoveryRuleID:Int]
    public var checkEscapeModes:Set<String>
    public var queenStraightSeen:Bool
    public var queenDiagonalSeen:Bool
    public var knightIntroduced:Bool
    public var totalTurns:Int
    public var captionedTurns:Int
    public var lastUpdatedAt:Date

    public init(
        schemaVersion:Int=DiscoveryMasteryState.currentSchemaVersion,
        currentWorld:MicroWorldID = .w0,
        masteredRules:Set<DiscoveryRuleID> = [],
        evidenceCounts:[DiscoveryRuleID:Int] = [:],
        checkEscapeModes:Set<String> = [],
        queenStraightSeen:Bool = false,
        queenDiagonalSeen:Bool = false,
        knightIntroduced:Bool = false,
        totalTurns:Int = 0,
        captionedTurns:Int = 0,
        lastUpdatedAt:Date = Date()
    ) {
        self.schemaVersion=schemaVersion
        self.currentWorld=currentWorld
        self.masteredRules=masteredRules
        self.evidenceCounts=evidenceCounts
        self.checkEscapeModes=checkEscapeModes
        self.queenStraightSeen=queenStraightSeen
        self.queenDiagonalSeen=queenDiagonalSeen
        self.knightIntroduced=knightIntroduced
        self.totalTurns=totalTurns
        self.captionedTurns=captionedTurns
        self.lastUpdatedAt=lastUpdatedAt
    }

    private enum CodingKeys:String,CodingKey {
        case schemaVersion,currentWorld,masteredRules,evidenceCounts,checkEscapeModes
        case queenStraightSeen,queenDiagonalSeen,knightIntroduced,totalTurns,captionedTurns,lastUpdatedAt
    }

    public init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        self.schemaVersion=try c.decodeIfPresent(Int.self,forKey:.schemaVersion) ?? Self.currentSchemaVersion
        self.currentWorld=try c.decodeIfPresent(MicroWorldID.self,forKey:.currentWorld) ?? .w0
        self.masteredRules=try c.decodeIfPresent(Set<DiscoveryRuleID>.self,forKey:.masteredRules) ?? []
        self.evidenceCounts=try c.decodeIfPresent([DiscoveryRuleID:Int].self,forKey:.evidenceCounts) ?? [:]
        self.checkEscapeModes=try c.decodeIfPresent(Set<String>.self,forKey:.checkEscapeModes) ?? []
        self.queenStraightSeen=try c.decodeIfPresent(Bool.self,forKey:.queenStraightSeen) ?? false
        self.queenDiagonalSeen=try c.decodeIfPresent(Bool.self,forKey:.queenDiagonalSeen) ?? false
        self.knightIntroduced=try c.decodeIfPresent(Bool.self,forKey:.knightIntroduced) ?? false
        self.totalTurns=try c.decodeIfPresent(Int.self,forKey:.totalTurns) ?? 0
        self.captionedTurns=try c.decodeIfPresent(Int.self,forKey:.captionedTurns) ?? 0
        self.lastUpdatedAt=try c.decodeIfPresent(Date.self,forKey:.lastUpdatedAt) ?? Date()
    }

    /// The single active frontier rule (`activeRuleBudget == 1`).
    public var frontierRule:DiscoveryRuleID {
        DiscoveryRuleGraph.frontierRule(mastered:masteredRules,world:currentWorld)
    }

    /// Fraction of turns that stayed completely silent (target >= 0.65).
    public var silenceRatio:Double {
        guard totalTurns > 0 else {return 1.0}
        return Double(max(0,totalTurns - captionedTurns)) / Double(totalTurns)
    }

    /// Records one piece of action-proven evidence for `rule`. Returns true if this crossed mastery for the first time.
    @discardableResult
    public mutating func recordEvidence(for rule:DiscoveryRuleID,at now:Date=Date())->Bool {
        lastUpdatedAt=now
        let next=(evidenceCounts[rule] ?? 0) + 1
        evidenceCounts[rule]=next
        if !masteredRules.contains(rule),next >= rule.masteryThreshold {
            masteredRules.insert(rule)
            return true
        }
        return false
    }
}

// MARK: - Authored Cedar Caption Catalog (All <= 15 words, 1 sentence, Principle #0 clean)

public enum DiscoveryCaptionCatalog {
    public struct Entry:Equatable,Sendable {
        public let key:String
        public let text:String
        public let ruleID:DiscoveryRuleID?
        public let chaosKind:DiscoveryChaosKind?
        public init(key:String,text:String,ruleID:DiscoveryRuleID?=nil,chaosKind:DiscoveryChaosKind?=nil) {
            self.key=key
            self.text=text
            self.ruleID=ruleID
            self.chaosKind=chaosKind
        }
    }

    public static let allEntries:[Entry]=[
        // World invitations
        Entry(key:"world_w0",text:String(localized:"Try sliding the rook across an open line.",bundle:.checkmate),ruleID:.rookRay),
        Entry(key:"world_w1",text:String(localized:"A bishop joins the board on its diagonal.",bundle:.checkmate),ruleID:.bishopDiagonal),
        Entry(key:"world_w2",text:String(localized:"Pawns and a knight are on the board now.",bundle:.checkmate),ruleID:.pawnForward),
        Entry(key:"world_w3",text:String(localized:"Guide a pawn forward until it reaches the far edge.",bundle:.checkmate),ruleID:.pawnPromotion),
        Entry(key:"world_w4",text:String(localized:"Both kings enter the board now.",bundle:.checkmate),ruleID:.kingStepAndForbiddenSquare),
        Entry(key:"world_w5",text:String(localized:"Notice the open king side and the opposing pawns.",bundle:.checkmate),ruleID:.castlingSpecial),
        Entry(key:"world_w6",text:String(localized:"All thirty-two pieces are set for a full game.",bundle:.checkmate),ruleID:.drawConditions),

        // Type 1: Illegal geometry
        Entry(key:"geom_rook",text:String(localized:"Rooks slide straight across ranks or up and down files.",bundle:.checkmate),ruleID:.rookRay,chaosKind:.illegalGeometry),
        Entry(key:"geom_bishop",text:String(localized:"Bishops stay on diagonals of their own square color.",bundle:.checkmate),ruleID:.bishopDiagonal,chaosKind:.illegalGeometry),
        Entry(key:"geom_queen",text:String(localized:"The queen slides straight or diagonally, never in an L-shape.",bundle:.checkmate),ruleID:.queenCombined,chaosKind:.illegalGeometry),
        Entry(key:"geom_knight",text:String(localized:"Knights leap in an L-shape, two squares then one aside.",bundle:.checkmate),ruleID:.knightLeap,chaosKind:.illegalGeometry),
        Entry(key:"geom_king",text:String(localized:"The king moves one square in any safe direction.",bundle:.checkmate),ruleID:.kingStepAndForbiddenSquare,chaosKind:.illegalGeometry),
        Entry(key:"geom_pawn_backward",text:String(localized:"Pawns only move forward and never step backward.",bundle:.checkmate),ruleID:.pawnForward,chaosKind:.illegalGeometry),
        Entry(key:"geom_pawn_capture",text:String(localized:"Pawns step straight ahead, but capture one square diagonally.",bundle:.checkmate),ruleID:.pawnDiagonalCapture,chaosKind:.illegalGeometry),
        Entry(key:"geom_pawn_empty_diag",text:String(localized:"A pawn steps diagonally only when capturing an enemy piece.",bundle:.checkmate),ruleID:.pawnDiagonalCapture,chaosKind:.illegalGeometry),
        Entry(key:"geom_friendly",text:String(localized:"Two pieces of the same color cannot share a square.",bundle:.checkmate),ruleID:.captureDisplacement,chaosKind:.illegalGeometry),
        Entry(key:"geom_generic",text:String(localized:"Follow the highlighted squares to see where that piece reaches.",bundle:.checkmate),chaosKind:.illegalGeometry),

        // Type 2: Blocked-path frustration
        Entry(key:"blocked_w2",text:String(localized:"That path is blocked—try the only piece that jumps over blockers.",bundle:.checkmate),ruleID:.knightLeap,chaosKind:.blockedPathFrustration),
        Entry(key:"blocked_early",text:String(localized:"Sliding pieces stop at blockers; only the knight can jump over.",bundle:.checkmate),ruleID:.knightLeap,chaosKind:.blockedPathFrustration),

        // Type 3: King safety & check
        Entry(key:"king_into_attack",text:String(localized:"An enemy piece guards that square, so your king cannot step there.",bundle:.checkmate),ruleID:.kingStepAndForbiddenSquare,chaosKind:.kingSafetyViolation),
        Entry(key:"ignored_check",text:String(localized:"Your king is in check—move the king, block, or capture.",bundle:.checkmate),ruleID:.checkResolutionTriad,chaosKind:.kingSafetyViolation),
        Entry(key:"moved_pinned",text:String(localized:"Moving that piece exposes your king to the attacker behind it.",bundle:.checkmate),ruleID:.pinnedPieceConstraint,chaosKind:.kingSafetyViolation),
        Entry(key:"illegal_castling",text:String(localized:"Castling requires a clear path, unmoved pieces, and no squares in check.",bundle:.checkmate),ruleID:.castlingSpecial,chaosKind:.kingSafetyViolation),

        // Type 4: Aimless shuffling & repetition
        Entry(key:"shuffle_nudge",text:String(localized:"Look for a piece you can attack, or advance a pawn.",bundle:.checkmate),chaosKind:.aimlessShuffling),
        Entry(key:"threefold_draw",text:String(localized:"Repeating the same position three times lets either player claim a draw.",bundle:.checkmate),ruleID:.drawConditions,chaosKind:.aimlessShuffling),

        // Type 5: Deliberate piece-throwing
        Entry(key:"sabotage_first",text:String(localized:"That piece had no defender, so the opponent captured it.",bundle:.checkmate),chaosKind:.deliberateSabotage),
        Entry(key:"sabotage_repeat",text:String(localized:"Leaving pieces undefended hands them over, and you can take back anytime.",bundle:.checkmate),chaosKind:.deliberateSabotage),
        Entry(key:"sabotage_exchange",text:String(localized:"That trade favors your opponent, and you can take back anytime.",bundle:.checkmate),chaosKind:.deliberateSabotage),

        // Milestones (first-ever discoveries)
        Entry(key:"milestone_knight",text:String(localized:"The knight leaps cleanly over pieces in its path.",bundle:.checkmate),ruleID:.knightLeap),
        Entry(key:"milestone_promotion",text:String(localized:"A pawn reaching the far rank promotes into a stronger piece.",bundle:.checkmate),ruleID:.pawnPromotion),
        Entry(key:"milestone_check",text:String(localized:"That puts the enemy king in check.",bundle:.checkmate),ruleID:.checkConcept),
        Entry(key:"milestone_checkmate",text:String(localized:"Checkmate—the enemy king has no safe escape.",bundle:.checkmate),ruleID:.checkmateWin),
        Entry(key:"milestone_castling",text:String(localized:"Castling tucks the king aside and brings the rook into play.",bundle:.checkmate),ruleID:.castlingSpecial),
        Entry(key:"milestone_en_passant",text:String(localized:"En passant captures a pawn that just stepped two squares past yours.",bundle:.checkmate),ruleID:.enPassantSpecial),

        // Edge cases
        Entry(key:"edge_no_pieces",text:String(localized:"No pieces remain to move, so the board resets cleanly.",bundle:.checkmate),ruleID:.captureDisplacement),
        Entry(key:"edge_opponent_blocked",text:String(localized:"The opponent has no legal move, so it is your turn again.",bundle:.checkmate),ruleID:.turnAlternation),
        Entry(key:"edge_stalemate",text:String(localized:"Stalemate—the king is not in check, yet has no legal move.",bundle:.checkmate),ruleID:.stalemateDraw),
        Entry(key:"edge_checkmate_loss",text:String(localized:"Checkmate—your king has no escape, and you can try again anytime.",bundle:.checkmate),ruleID:.checkmateWin),
        Entry(key:"edge_draw",text:String(localized:"The game ended in a draw—reset the board to play again.",bundle:.checkmate),ruleID:.drawConditions),
        Entry(key:"edge_knight_placed",text:String(localized:"A knight joined the board—try leaping over the pawn wall.",bundle:.checkmate),ruleID:.knightLeap)
    ]

    private static let byKey:[String:Entry]=Dictionary(uniqueKeysWithValues:allEntries.map {($0.key,$0)})

    public static func entry(_ key:String)->Entry? {
        byKey[key]
    }

    public static func worldInvitation(for world:MicroWorldID)->DiscoveryCaption {
        let key="world_\(world.rawValue.lowercased())"
        let item=byKey[key] ?? allEntries[0]
        return DiscoveryCaption(key:item.key,text:item.text,anchorSquare:nil,ruleID:item.ruleID,chaosKind:nil)
    }

    public static func caption(forKey key:String,anchorSquare:String?=nil)->DiscoveryCaption? {
        guard let item=byKey[key],let clean=DiscoveryCopyGuard.sanitize(item.text) else {return nil}
        return DiscoveryCaption(key:item.key,text:clean,anchorSquare:anchorSquare,ruleID:item.ruleID,chaosKind:item.chaosKind)
    }
}

// MARK: - Chaos Tracker (5-Type Classifier + Drag-Mash Debouncer)

/// Sliding-window classifier detecting Chaos Types 1–5 and rapid drag-mashing.
public struct DiscoveryChaosTracker:Equatable,Sendable {
    public struct IllegalEvent:Equatable,Sendable {
        public let reason:DiscoveryIllegalReason
        public let pieceKind:Character?
        public let square:String
        public let timestamp:Date
    }

    public struct LegalEvent:Equatable,Sendable {
        public let from:String
        public let to:String
        public let captured:Bool
        public let isCheck:Bool
        public let isPawnMove:Bool
        public let hangingValueCp:Int
        public let timestamp:Date
    }

    public let windowSize:Int
    public private(set) var illegalHistory:[IllegalEvent]=[]
    public private(set) var legalHistory:[LegalEvent]=[]
    public private(set) var consecutiveSamePieceError:[String:Int]=[:]
    public private(set) var quietNonContactPlies:Int=0

    public init(windowSize:Int=6) {
        self.windowSize=max(2,windowSize)
    }

    /// Records an illegal drop and returns the classified chaos kind plus debounce/count metadata.
    public mutating func recordIllegal(
        reason:DiscoveryIllegalReason,
        pieceKind:Character?,
        square:String,
        at now:Date=Date()
    )->(chaos:DiscoveryChaosKind?,consecutiveForPiece:Int,shouldSuppressAudio:Bool) {
        illegalHistory.append(IllegalEvent(reason:reason,pieceKind:pieceKind,square:square,timestamp:now))
        if illegalHistory.count > windowSize * 2 {
            illegalHistory.removeFirst(illegalHistory.count - windowSize * 2)
        }

        // Rapid drag-mashing debouncer: >= 3 illegal drops on the same square within 2.0s suppresses audio.
        let recentSameSquare=illegalHistory.filter {
            $0.square == square && now.timeIntervalSince($0.timestamp) <= 2.0
        }.count
        let shouldSuppressAudio = recentSameSquare >= 3

        let errorKey="\(pieceKind.map(String.init) ?? "x"):\(reason.rawValue)"
        let nextCount=(consecutiveSamePieceError[errorKey] ?? 0) + 1
        consecutiveSamePieceError[errorKey]=nextCount

        // Check Type 2: >= 2 blocked-slider or pawn-head-on-blocked drags in last 4 illegal attempts.
        let recentFour=illegalHistory.suffix(4)
        let blockedCount=recentFour.filter {$0.reason == .blockedSlider || $0.reason == .pawnHeadOnBlocked}.count
        if (reason == .blockedSlider || reason == .pawnHeadOnBlocked) && blockedCount >= 2 {
            return (.blockedPathFrustration,nextCount,shouldSuppressAudio)
        }

        return (reason.chaosKind,nextCount,shouldSuppressAudio)
    }

    /// Records a legal move and checks for Type 4 (Aimless Shuffling) or Type 5 (Deliberate Sabotage).
    public mutating func recordLegal(
        from:String,
        to:String,
        captured:Bool,
        isCheck:Bool,
        isPawnMove:Bool,
        hangingValueCp:Int,
        isThreefoldRepetition:Bool=false,
        at now:Date=Date()
    )->DiscoveryChaosKind? {
        consecutiveSamePieceError.removeAll()
        legalHistory.append(LegalEvent(
            from:from,
            to:to,
            captured:captured,
            isCheck:isCheck,
            isPawnMove:isPawnMove,
            hangingValueCp:hangingValueCp,
            timestamp:now
        ))
        if legalHistory.count > windowSize {
            legalHistory.removeFirst(legalHistory.count - windowSize)
        }

        if captured || isCheck || isPawnMove {
            quietNonContactPlies=0
        } else {
            quietNonContactPlies += 1
        }

        // Type 5: >= 300cp free piece drop twice within 4 moves, OR single >= 500cp (Rook/Queen) free drop.
        let recentFour=legalHistory.suffix(4)
        let severeDrops=recentFour.filter {$0.hangingValueCp >= 300 && !$0.captured}.count
        if (hangingValueCp >= 300 && !captured && severeDrops >= 2) || (hangingValueCp >= 500 && !captured) {
            return .deliberateSabotage
        }

        // Type 4: True threefold repetition, OR back-and-forth oscillation (A->B then B->A), OR 4+ quiet plies.
        if isThreefoldRepetition {
            return .aimlessShuffling
        }
        if legalHistory.count >= 2 {
            let prev=legalHistory[legalHistory.count - 2]
            if prev.from == to && prev.to == from && !captured && !isCheck {
                return .aimlessShuffling
            }
        }
        if quietNonContactPlies >= 4 {
            return .aimlessShuffling
        }

        return nil
    }

    public mutating func reset() {
        illegalHistory.removeAll()
        legalHistory.removeAll()
        consecutiveSamePieceError.removeAll()
        quietNonContactPlies=0
    }
}

// MARK: - Restraint Engine ("有计划有节制")

/// Enforces the 5 hard invariants in Swift:
/// 1. `activeRuleBudget == 1`
/// 2. Action-triggered only
/// 3. Hard silence ratio (`minSilentTurns`, `cooldownSeconds`, target >= 65% silent)
/// 4. Escalating physics-before-words (1st Type 1 slip is silent)
/// 5. `DiscoveryCopyGuard` (<= 15 words, 1 sentence, Principle #0 clean)
public struct DiscoveryRestraintEngine:Equatable,Sendable {
    public let minSilentTurns:Int
    public let cooldownSeconds:TimeInterval
    public private(set) var silentTurnsSinceCaption:Int
    public private(set) var lastCaptionAt:Date?
    public private(set) var lastCaptionKey:String?=nil
    public private(set) var sabotageCaptionCount:Int=0

    public init(minSilentTurns:Int=2,cooldownSeconds:TimeInterval=4.0) {
        self.minSilentTurns=max(1,minSilentTurns)
        self.cooldownSeconds=max(0,cooldownSeconds)
        self.silentTurnsSinceCaption=minSilentTurns
        self.lastCaptionAt=nil
    }

    /// Evaluates whether an illegal drop should emit a Cedar caption.
    /// Invariant #4: 1st Type 1 illegal geometry slip on a piece type ALWAYS returns `nil` (silent physics only).
    public mutating func captionForIllegal(
        chaos:DiscoveryChaosKind?,
        reason:DiscoveryIllegalReason,
        pieceKind:Character?,
        anchorSquare:String,
        consecutiveForPiece:Int,
        state:DiscoveryMasteryState,
        now:Date=Date()
    )->DiscoveryCaption? {
        guard let chaos else {return nil}

        // Invariant #4: Physics before words on 1st Type 1 geometry slip.
        if chaos == .illegalGeometry && consecutiveForPiece < 2 {
            return nil
        }

        // Invariant #1: Respect frontier rule budget (except urgent Type 3 King-safety in W4+).
        let key:String
        switch reason {
        case .blockedSlider,.pawnHeadOnBlocked:
            key = state.currentWorld >= .w2 ? "blocked_w2" : "blocked_early"
        case .kingIntoAttack:
            key="king_into_attack"
        case .ignoredActiveCheck:
            key="ignored_check"
        case .movedPinnedPiece:
            key="moved_pinned"
        case .illegalCastling:
            key="illegal_castling"
        case .backwardPawn:
            key="geom_pawn_backward"
        case .pawnStraightCapture:
            key="geom_pawn_capture"
        case .pawnEmptyDiagonal:
            key="geom_pawn_empty_diag"
        case .friendlyOccupied:
            key="geom_friendly"
        case .offGeometry:
            switch pieceKind {
            case "r":key="geom_rook"
            case "b":key="geom_bishop"
            case "q":key="geom_queen"
            case "n":key="geom_knight"
            case "k":key="geom_king"
            default:key="geom_generic"
            }
        case .wrongTurn,.noPiece:
            return nil
        }

        // Invariant #3: Enforce cooldown / silence restraint on illegal-move captions so drag-mashing never spams.
        let cooldownElapsed = lastCaptionAt.map {now.timeIntervalSince($0) >= cooldownSeconds} ?? true
        if chaos == .kingSafetyViolation {
            // Urgent King safety always explains a new reason, but suppresses rapid identical repeats inside cooldown.
            if !cooldownElapsed && lastCaptionKey == key && silentTurnsSinceCaption == 0 {
                return nil
            }
        } else if !cooldownElapsed && silentTurnsSinceCaption < minSilentTurns {
            return nil
        }

        guard let caption=DiscoveryCaptionCatalog.caption(forKey:key,anchorSquare:anchorSquare) else {return nil}
        markCaptionEmitted(key:key,at:now)
        return caption
    }

    /// Evaluates whether a legal move should emit a first-ever milestone caption or a legal-chaos caption (Type 4 / 5).
    /// Routine good moves return `nil` to maintain >= 65% silent wood-board turns.
    public mutating func captionForLegal(
        newlyMastered:[DiscoveryRuleID],
        chaos:DiscoveryChaosKind?,
        isThreefoldRepetition:Bool,
        anchorSquare:String?,
        state:DiscoveryMasteryState,
        now:Date=Date()
    )->DiscoveryCaption? {
        // Check cooldown & silence gate for positive milestones.
        let cooldownElapsed = lastCaptionAt.map {now.timeIntervalSince($0) >= cooldownSeconds} ?? true
        let canSpeakMilestone = silentTurnsSinceCaption >= minSilentTurns && cooldownElapsed

        // Active rule budget == 1: prioritize the frontier rule or major milestone.
        if canSpeakMilestone {
            let frontier=state.frontierRule
            let milestoneOrder:[DiscoveryRuleID]=newlyMastered.contains(frontier) ? [frontier] : newlyMastered
            for rule in milestoneOrder {
                if let key=Self.milestoneKey(for:rule),
                   let caption=DiscoveryCaptionCatalog.caption(forKey:key,anchorSquare:anchorSquare) {
                    markCaptionEmitted(at:now)
                    return caption
                }
            }
        }

        // Legal chaos (Type 4 or Type 5)
        if let chaos {
            switch chaos {
            case .aimlessShuffling:
                if isThreefoldRepetition {
                    if let caption=DiscoveryCaptionCatalog.caption(forKey:"threefold_draw",anchorSquare:anchorSquare) {
                        markCaptionEmitted(at:now)
                        return caption
                    }
                } else if silentTurnsSinceCaption >= minSilentTurns {
                    if let caption=DiscoveryCaptionCatalog.caption(forKey:"shuffle_nudge",anchorSquare:anchorSquare) {
                        markCaptionEmitted(at:now)
                        return caption
                    }
                }
            case .deliberateSabotage:
                // Sabotage caption is deferred until after opponent reply confirms capture (P1-10).
                break
            default:
                break
            }
        }

        // Routine quiet turn — stay silent!
        silentTurnsSinceCaption += 1
        return nil
    }

    /// Emits a calm Type 5 consequence caption after the opponent actually captures a hanging piece.
    public mutating func captionForSabotageConsequence(
        undefended:Bool,
        anchorSquare:String?,
        now:Date=Date()
    )->DiscoveryCaption? {
        guard silentTurnsSinceCaption >= 1 || sabotageCaptionCount == 0 else {return nil}
        let key:String
        if !undefended {
            key="sabotage_exchange"
        } else {
            key = sabotageCaptionCount == 0 ? "sabotage_first" : "sabotage_repeat"
        }
        sabotageCaptionCount += 1
        guard let caption=DiscoveryCaptionCatalog.caption(forKey:key,anchorSquare:anchorSquare) else {return nil}
        markCaptionEmitted(key:key,at:now)
        return caption
    }

    public mutating func recordSilentTurn() {
        silentTurnsSinceCaption += 1
    }

    public mutating func markCaptionEmitted(key:String?=nil,at now:Date=Date()) {
        silentTurnsSinceCaption=0
        lastCaptionAt=now
        if let key {lastCaptionKey=key}
    }

    private static func milestoneKey(for rule:DiscoveryRuleID)->String? {
        switch rule {
        case .knightLeap:return "milestone_knight"
        case .pawnPromotion:return "milestone_promotion"
        case .checkConcept:return "milestone_check"
        case .checkmateWin:return "milestone_checkmate"
        case .castlingSpecial:return "milestone_castling"
        case .enPassantSpecial:return "milestone_en_passant"
        default:return nil
        }
    }
}
