import CheckmateAssets
import Foundation

/// The six-stage Polgar progression ladder from zero-reading discovery to 2000+ expert mastery.
public enum SkillStage:Int,Codable,CaseIterable,Comparable,Sendable {
    case zeroReading=0
    case miniGames=1
    case visualDictionary=2
    case deepCalculation=3
    case masterySystems=4
    case humanSparring=5

    public static func < (lhs:SkillStage,rhs:SkillStage)->Bool {lhs.rawValue < rhs.rawValue}

    public var title:String {
        switch self {
        case .zeroReading:return String(localized:"Stage 0 · Discovery Islands",bundle:.checkmate)
        case .miniGames:return String(localized:"Stage 1 · Mini-Games",bundle:.checkmate)
        case .visualDictionary:return String(localized:"Stage 2 · 5334 Vision & Speed",bundle:.checkmate)
        case .deepCalculation:return String(localized:"Stage 3 · Deep Calculation & Endgames",bundle:.checkmate)
        case .masterySystems:return String(localized:"Stage 4 · Master Games & Openings",bundle:.checkmate)
        case .humanSparring:return String(localized:"Stage 5 · Maia Sparring & Error Cabinet",bundle:.checkmate)
        }
    }

    public var shortLabel:String {
        switch self {
        case .zeroReading:return String(localized:"Islands",bundle:.checkmate)
        case .miniGames:return String(localized:"Mini-Games",bundle:.checkmate)
        case .visualDictionary:return String(localized:"5334 Vision",bundle:.checkmate)
        case .deepCalculation:return String(localized:"Calculation",bundle:.checkmate)
        case .masterySystems:return String(localized:"Mastery",bundle:.checkmate)
        case .humanSparring:return String(localized:"Sparring",bundle:.checkmate)
        }
    }

    public var eloRange:ClosedRange<Int> {
        switch self {
        case .zeroReading:return 0...400
        case .miniGames:return 400...800
        case .visualDictionary:return 800...1400
        case .deepCalculation:return 1400...1750
        case .masterySystems:return 1750...1950
        case .humanSparring:return 1950...2400
        }
    }

    public var symbolName:String {
        switch self {
        case .zeroReading:return "sparkles"
        case .miniGames:return "gamecontroller.fill"
        case .visualDictionary:return "eye.fill"
        case .deepCalculation:return "brain.head.profile"
        case .masterySystems:return "book.closed.fill"
        case .humanSparring:return "crown.fill"
        }
    }

    /// Maps an estimated Elo rating to the recommended primary training stage.
    public static func recommended(forElo elo:Int)->SkillStage {
        switch elo {
        case ..<400:return .zeroReading
        case 400..<800:return .miniGames
        case 800..<1400:return .visualDictionary
        case 1400..<1750:return .deepCalculation
        case 1750..<1950:return .masterySystems
        default:return .humanSparring
        }
    }
}

/// Summary progress metrics across the six stages for a single learner profile.
public struct SkillLadderSummary:Codable,Equatable,Sendable {
    public var currentStage:SkillStage
    public var stage0StarsEarned:Int
    public var stage0StarsTotal:Int
    public var stage1GamesWon:Int
    public var stage2SolvedCount:Int
    public var stage3SolvedCount:Int
    public var stage4MiniaturesSolved:Int
    public var stage5SparringGames:Int
    public var dueReviewCount:Int
    public var errorCabinetOpenCount:Int

    public init(
        currentStage:SkillStage = .zeroReading,
        stage0StarsEarned:Int=0,
        stage0StarsTotal:Int=288,
        stage1GamesWon:Int=0,
        stage2SolvedCount:Int=0,
        stage3SolvedCount:Int=0,
        stage4MiniaturesSolved:Int=0,
        stage5SparringGames:Int=0,
        dueReviewCount:Int=0,
        errorCabinetOpenCount:Int=0
    ) {
        self.currentStage=currentStage
        self.stage0StarsEarned=stage0StarsEarned
        self.stage0StarsTotal=stage0StarsTotal
        self.stage1GamesWon=stage1GamesWon
        self.stage2SolvedCount=stage2SolvedCount
        self.stage3SolvedCount=stage3SolvedCount
        self.stage4MiniaturesSolved=stage4MiniaturesSolved
        self.stage5SparringGames=stage5SparringGames
        self.dueReviewCount=dueReviewCount
        self.errorCabinetOpenCount=errorCabinetOpenCount
    }
}
