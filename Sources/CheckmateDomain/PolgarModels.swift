import CheckmateAssets
import Foundation

// MARK: - Polgar 5334 Dataset Models

/// Top-level chapters in `polgar_5334.sqlite`.
public enum PolgarChapter:String,Codable,CaseIterable,Sendable {
    case mateIn1="mate_in_1"
    case mateIn2="mate_in_2"
    case mateIn3="mate_in_3"
    case miniatureGames="miniature_games"
    case simpleEndgames="simple_endgames"
    case polgarCombinations="polgar_combinations"

    public var title:String {
        switch self {
        case .mateIn1:return String(localized:"Mate in One (306)",bundle:.checkmate)
        case .mateIn2:return String(localized:"Mate in Two (3,412)",bundle:.checkmate)
        case .mateIn3:return String(localized:"Mate in Three (744)",bundle:.checkmate)
        case .miniatureGames:return String(localized:"600 Miniature Games",bundle:.checkmate)
        case .simpleEndgames:return String(localized:"144 Simple Endgames",bundle:.checkmate)
        case .polgarCombinations:return String(localized:"128 Polgár Combinations",bundle:.checkmate)
        }
    }

    public var stage:SkillStage {
        switch self {
        case .mateIn1,.mateIn2:return .visualDictionary
        case .mateIn3,.simpleEndgames:return .deepCalculation
        case .miniatureGames,.polgarCombinations:return .masterySystems
        }
    }

    public var idRange:ClosedRange<Int> {
        switch self {
        case .mateIn1:return 1...306
        case .mateIn2:return 307...3718
        case .mateIn3:return 3719...4462
        case .miniatureGames:return 4463...5062
        case .simpleEndgames:return 5063...5206
        case .polgarCombinations:return 5207...5334
        }
    }
}

/// Goal type stored for each record in `polgar_5334.sqlite`.
public enum PolgarGoal:String,Codable,CaseIterable,Sendable {
    case mateIn1="mate_in_1"
    case mateIn2="mate_in_2"
    case mateIn3="mate_in_3"
    case miniatureGame="miniature_game"
    case draw="draw"
    case win="win"

    public var title:String {
        switch self {
        case .mateIn1:return String(localized:"Mate in 1",bundle:.checkmate)
        case .mateIn2:return String(localized:"Mate in 2",bundle:.checkmate)
        case .mateIn3:return String(localized:"Mate in 3",bundle:.checkmate)
        case .miniatureGame:return String(localized:"Guess the Attack",bundle:.checkmate)
        case .draw:return String(localized:"Hold the Draw",bundle:.checkmate)
        case .win:return String(localized:"Find the Win",bundle:.checkmate)
        }
    }

    public var mateDepth:Int? {
        switch self {
        case .mateIn1:return 1
        case .mateIn2:return 2
        case .mateIn3:return 3
        default:return nil
        }
    }
}

/// Recursive representation of `solution_tree_json` for Mate in 1/2/3 (including all multi-solution roots and defender reply trees).
public indirect enum PolgarSolutionNode:Codable,Equatable,Sendable {
    /// Terminal checkmate reached immediately (`{}`).
    case terminal
    /// Immediate attacker checkmate move (`"Qb4#"`).
    case immediateMate(String)
    /// Map of legal moves (attacker key moves at root, or defender replies after an attacker move) to child nodes.
    case responses([String:PolgarSolutionNode])
    /// Mate-in-3 forced continuation (`{"move": "Nxc7+", "replies": {"Qxc7": "Qe4#"}}`).
    case forcedLine(move:String,replies:[String:PolgarSolutionNode])

    /// Parses raw `solution_tree_json` stored in `polgar_5334.sqlite`.
    public static func parse(jsonString:String?)->PolgarSolutionNode? {
        guard let raw=jsonString?.trimmingCharacters(in:.whitespacesAndNewlines),!raw.isEmpty,let data=raw.data(using:.utf8) else {return nil}
        guard let object=try? JSONSerialization.jsonObject(with:data,options:[.fragmentsAllowed]) else {return nil}
        return parse(any:object)
    }

    private static func parse(any:Any)->PolgarSolutionNode? {
        if let san=any as? String {
            return .immediateMate(san)
        }
        guard let dict=any as? [String:Any] else {return nil}
        if dict.isEmpty {return .terminal}
        if let move=dict["move"] as? String,let repliesRaw=dict["replies"] as? [String:Any] {
            var parsed:[String:PolgarSolutionNode]=[:]
            for (k,v) in repliesRaw {
                if let child=parse(any:v) {parsed[k]=child}
            }
            return .forcedLine(move:move,replies:parsed)
        }
        var map:[String:PolgarSolutionNode]=[:]
        for (k,v) in dict {
            if let child=parse(any:v) {map[k]=child}
        }
        return .responses(map)
    }

    /// Valid attacker moves at this node.
    public var attackerMoves:[String] {
        switch self {
        case .terminal:return []
        case .immediateMate(let san):return [san]
        case .responses(let map):return map.keys.sorted()
        case .forcedLine(let move,_):return [move]
        }
    }

    /// Child node after the attacker plays `san` (accepting exact or normalized SAN without check/mate decorations).
    public func afterAttackerMove(_ san:String)->PolgarSolutionNode? {
        let target=Self.normalizeSAN(san)
        switch self {
        case .terminal:return nil
        case .immediateMate(let expected):
            return Self.normalizeSAN(expected) == target ? .terminal : nil
        case .responses(let map):
            if let exact=map[san] {return exact}
            return map.first {Self.normalizeSAN($0.key) == target}?.value
        case .forcedLine(let move,let replies):
            guard Self.normalizeSAN(move) == target else {return nil}
            return replies.isEmpty ? .terminal : .responses(replies)
        }
    }

    /// All defender reply SANs mapped to their continuation nodes.
    public var defenderReplies:[String:PolgarSolutionNode] {
        switch self {
        case .responses(let map):return map
        default:return [:]
        }
    }

    /// Picks the most stubborn defender reply (preferring deepest subtree, then deterministic alphabetical order).
    public func stubbornDefenderReply()->(san:String,next:PolgarSolutionNode)? {
        let replies=defenderReplies
        guard !replies.isEmpty else {return nil}
        let sorted=replies.sorted {lhs,rhs in
            let ld=lhs.value.remainingDepth,rd=rhs.value.remainingDepth
            if ld != rd {return ld > rd}
            return lhs.key < rhs.key
        }
        return sorted.first.map {(san:$0.key,next:$0.value)}
    }

    /// Remaining attacker moves needed from this node (assuming attacker is to move at this node).
    public var remainingDepth:Int {
        depth(attackerTurn:true)
    }

    private func depth(attackerTurn:Bool)->Int {
        switch self {
        case .terminal:return 0
        case .immediateMate:return 1
        case .forcedLine(_,let replies):
            return 1 + (replies.values.map {$0.depth(attackerTurn:true)}.max() ?? 0)
        case .responses(let map):
            if attackerTurn {
                return map.isEmpty ? 0 : 1 + (map.values.map {$0.depth(attackerTurn:false)}.max() ?? 0)
            } else {
                return map.values.map {$0.depth(attackerTurn:true)}.max() ?? 0
            }
        }
    }

    public static func normalizeSAN(_ san:String)->String {
        san.trimmingCharacters(in:.whitespacesAndNewlines)
            .replacingOccurrences(of:"+",with:"")
            .replacingOccurrences(of:"#",with:"")
            .replacingOccurrences(of:"!",with:"")
            .replacingOccurrences(of:"?",with:"")
    }
}

/// A single verified entry (1...5334) from `polgar_5334.sqlite`.
public struct PolgarPuzzle:Identifiable,Codable,Equatable,Sendable {
    public let id:Int
    public let chapter:PolgarChapter
    public let chapterTitle:String
    public let subsection:String
    public let goal:PolgarGoal
    public let sideToMove:String
    public let fen:String
    public let startFen:String?
    public let verified:Bool
    public let status:String
    public let keyMoves:[String]
    public let moves:[String]
    public let openingMoves:[String]
    public let continuationMoves:[String]
    public let solutionTree:PolgarSolutionNode?
    public let evalSymbol:String?
    public let variationsRaw:String?
    public let author:String?
    public let eco:String?
    public let white:String?
    public let black:String?
    public let event:String?

    public init(
        id:Int,
        chapter:PolgarChapter,
        chapterTitle:String,
        subsection:String,
        goal:PolgarGoal,
        sideToMove:String,
        fen:String,
        startFen:String?=nil,
        verified:Bool=true,
        status:String="verified",
        keyMoves:[String],
        moves:[String]=[],
        openingMoves:[String]=[],
        continuationMoves:[String]=[],
        solutionTree:PolgarSolutionNode?=nil,
        evalSymbol:String?=nil,
        variationsRaw:String?=nil,
        author:String?=nil,
        eco:String?=nil,
        white:String?=nil,
        black:String?=nil,
        event:String?=nil
    ) {
        self.id=id
        self.chapter=chapter
        self.chapterTitle=chapterTitle
        self.subsection=subsection
        self.goal=goal
        self.sideToMove=sideToMove
        self.fen=fen
        self.startFen=startFen
        self.verified=verified
        self.status=status
        self.keyMoves=keyMoves
        self.moves=moves
        self.openingMoves=openingMoves
        self.continuationMoves=continuationMoves
        self.solutionTree=solutionTree
        self.evalSymbol=evalSymbol
        self.variationsRaw=variationsRaw
        self.author=author
        self.eco=eco
        self.white=white
        self.black=black
        self.event=event
    }

    /// True if this entry is a forced mate tree (Mate in 1, 2, or 3 — including #5334).
    public var isMateTree:Bool {goal.mateDepth != nil && solutionTree != nil}
}

/// Curated 25-40 puzzle study pack for blocked pattern acquisition and Woodpecker cycles.
public struct PolgarPack:Identifiable,Codable,Equatable,Sendable {
    public let id:String
    public let chapter:PolgarChapter
    public let subsection:String
    public let title:String
    public let startID:Int
    public let endID:Int
    public let count:Int

    public init(id:String,chapter:PolgarChapter,subsection:String,title:String,startID:Int,endID:Int,count:Int) {
        self.id=id
        self.chapter=chapter
        self.subsection=subsection
        self.title=title
        self.startID=startID
        self.endID=endID
        self.count=count
    }
}

// MARK: - Stage 0 Zero-Reading Micro-Drills

public enum MicroDrillKind:String,Codable,CaseIterable,Sendable {
    case starCapture
    case dangerAvoidance
    case checkEscape
    case checkmateVsStalemate
    case freeCapture
    case specialMove
}

public struct MicroDrillDefinition:Identifiable,Codable,Equatable,Sendable {
    public let id:String
    public let islandId:String
    public let order:Int
    public let kind:MicroDrillKind
    /// Short optional caption (hard limit <= 12 characters; zero reading required to solve).
    public let caption:String
    /// Piece code of the learner's active piece (e.g., "wr"), or nil for full chess FEN drills.
    public let piece:String?
    /// Starting square of the learner piece in single-piece drills.
    public let start:String?
    /// Standard FEN for full-chess drills (checkEscape, checkmateVsStalemate, freeCapture, specialMove).
    public let fen:String?
    /// Board map for partial-board discovery drills (starCapture, dangerAvoidance).
    public let pieces:[String:String]
    /// Target star squares to collect (in any order).
    public let stars:[String]
    /// Maximum moves allowed for 3-star mastery (verified by BFS shortest-path solver).
    public let optimalMoves:Int
    /// Generous move budget before reset.
    public let maxMoves:Int
    /// Whether enemy lava danger zones are explicitly rendered before the move (fades out in later Island 7 levels).
    public let showLavaZones:Bool
    /// Expected UCI moves for single-move special/tactic drills (e.g., promotion/castle/en-passant/free capture).
    public let expectedMoves:[String]
    /// For checkmateVsStalemate visual classification ("checkmate" or "stalemate").
    public let expectedStatus:String?
    /// Optional short kid voice cue key (<= 4s).
    public let voiceCueKey:String?

    public init(
        id:String,
        islandId:String,
        order:Int,
        kind:MicroDrillKind,
        caption:String,
        piece:String?=nil,
        start:String?=nil,
        fen:String?=nil,
        pieces:[String:String]=[:],
        stars:[String]=[],
        optimalMoves:Int=1,
        maxMoves:Int=3,
        showLavaZones:Bool=false,
        expectedMoves:[String]=[],
        expectedStatus:String?=nil,
        voiceCueKey:String?=nil
    ) {
        self.id=id
        self.islandId=islandId
        self.order=order
        self.kind=kind
        self.caption=caption
        self.piece=piece
        self.start=start
        self.fen=fen
        self.pieces=pieces
        self.stars=stars
        self.optimalMoves=optimalMoves
        self.maxMoves=maxMoves
        self.showLavaZones=showLavaZones
        self.expectedMoves=expectedMoves
        self.expectedStatus=expectedStatus
        self.voiceCueKey=voiceCueKey
    }
}

public struct MicroDrillIsland:Identifiable,Codable,Equatable,Sendable {
    public let id:String
    public let order:Int
    public let title:String
    public let pieceCode:String
    public let symbolName:String
    public let themeColor:String
    public let drills:[MicroDrillDefinition]

    public init(id:String,order:Int,title:String,pieceCode:String,symbolName:String,themeColor:String,drills:[MicroDrillDefinition]) {
        self.id=id
        self.order=order
        self.title=title
        self.pieceCode=pieceCode
        self.symbolName=symbolName
        self.themeColor=themeColor
        self.drills=drills
    }
}

public struct MicroDrillPack:Codable,Equatable,Sendable {
    public let schemaVersion:Int
    public let islands:[MicroDrillIsland]

    public init(schemaVersion:Int=1,islands:[MicroDrillIsland]) {
        self.schemaVersion=schemaVersion
        self.islands=islands
    }
}

public struct MicroDrillProgress:Codable,Equatable,Sendable {
    public var drillId:String
    public var stars:Int
    public var bestMoves:Int
    public var attempts:Int
    public var lastPlayedAt:Date

    public init(drillId:String,stars:Int,bestMoves:Int,attempts:Int,lastPlayedAt:Date=Date()) {
        self.drillId=drillId
        self.stars=max(0,min(3,stars))
        self.bestMoves=max(0,bestMoves)
        self.attempts=max(0,attempts)
        self.lastPlayedAt=lastPlayedAt
    }
}

// MARK: - FSRS-5 Spaced Repetition & Woodpecker Models

public enum FSRSRating:Int,Codable,CaseIterable,Sendable {
    case again=1
    case hard=2
    case good=3
    case easy=4
}

public enum FSRSState:Int,Codable,CaseIterable,Sendable {
    case new=0
    case learning=1
    case review=2
    case relearning=3
}

public enum FSRSCardSourceType:String,Codable,CaseIterable,Sendable {
    case polgar
    case errorCard
    case openingNode
    case microDrill
}

public struct FSRSCard:Identifiable,Codable,Equatable,Sendable {
    public var id:String
    public var profileId:String
    public var sourceType:FSRSCardSourceType
    public var sourceRef:String
    public var state:FSRSState
    public var stability:Double
    public var difficulty:Double
    public var elapsedDays:Double
    public var scheduledDays:Double
    public var reps:Int
    public var lapses:Int
    public var dueAt:Date
    public var lastReviewAt:Date?
    public var averageTimeMs:Int

    public init(
        id:String,
        profileId:String,
        sourceType:FSRSCardSourceType,
        sourceRef:String,
        state:FSRSState = .new,
        stability:Double=0,
        difficulty:Double=5.0,
        elapsedDays:Double=0,
        scheduledDays:Double=0,
        reps:Int=0,
        lapses:Int=0,
        dueAt:Date=Date(),
        lastReviewAt:Date?=nil,
        averageTimeMs:Int=0
    ) {
        self.id=id
        self.profileId=profileId
        self.sourceType=sourceType
        self.sourceRef=sourceRef
        self.state=state
        self.stability=stability
        self.difficulty=difficulty
        self.elapsedDays=elapsedDays
        self.scheduledDays=scheduledDays
        self.reps=reps
        self.lapses=lapses
        self.dueAt=dueAt
        self.lastReviewAt=lastReviewAt
        self.averageTimeMs=averageTimeMs
    }

    public static func cardID(sourceType:FSRSCardSourceType,sourceRef:String)->String {
        "\(sourceType.rawValue):\(sourceRef)"
    }
}

public struct WoodpeckerAttempt:Identifiable,Codable,Equatable,Sendable {
    public var id:String
    public var roundId:String
    public var puzzleId:Int
    public var elapsedMs:Int
    public var firstTry:Bool
    public var hintsUsed:Int
    public var completedAt:Date

    public init(id:String=UUID().uuidString,roundId:String,puzzleId:Int,elapsedMs:Int,firstTry:Bool,hintsUsed:Int,completedAt:Date=Date()) {
        self.id=id
        self.roundId=roundId
        self.puzzleId=puzzleId
        self.elapsedMs=max(0,elapsedMs)
        self.firstTry=firstTry
        self.hintsUsed=max(0,hintsUsed)
        self.completedAt=completedAt
    }
}

public struct WoodpeckerRoundRecord:Identifiable,Codable,Equatable,Sendable {
    public var id:String
    public var cycleId:String
    public var roundNumber:Int
    public var startedAt:Date
    public var completedAt:Date?
    public var activeMs:Int
    public var solvedFirstTry:Int
    public var totalCount:Int
    public var medianMs:Int

    public init(
        id:String=UUID().uuidString,
        cycleId:String,
        roundNumber:Int,
        startedAt:Date=Date(),
        completedAt:Date?=nil,
        activeMs:Int=0,
        solvedFirstTry:Int=0,
        totalCount:Int=0,
        medianMs:Int=0
    ) {
        self.id=id
        self.cycleId=cycleId
        self.roundNumber=roundNumber
        self.startedAt=startedAt
        self.completedAt=completedAt
        self.activeMs=max(0,activeMs)
        self.solvedFirstTry=max(0,solvedFirstTry)
        self.totalCount=max(0,totalCount)
        self.medianMs=max(0,medianMs)
    }

    public var firstTryRate:Double {
        guard totalCount > 0 else {return 0}
        return Double(solvedFirstTry) / Double(totalCount)
    }
}

public struct WoodpeckerCycle:Identifiable,Codable,Equatable,Sendable {
    public var id:String
    public var profileId:String
    public var packId:String
    public var title:String
    public var puzzleIds:[Int]
    public var targetSecondsPerPuzzle:Int
    public var createdAt:Date
    public var completedAt:Date?
    public var rounds:[WoodpeckerRoundRecord]

    public init(
        id:String=UUID().uuidString,
        profileId:String,
        packId:String,
        title:String,
        puzzleIds:[Int],
        targetSecondsPerPuzzle:Int=5,
        createdAt:Date=Date(),
        completedAt:Date?=nil,
        rounds:[WoodpeckerRoundRecord]=[]
    ) {
        self.id=id
        self.profileId=profileId
        self.packId=packId
        self.title=title
        self.puzzleIds=puzzleIds
        self.targetSecondsPerPuzzle=max(1,targetSecondsPerPuzzle)
        self.createdAt=createdAt
        self.completedAt=completedAt
        self.rounds=rounds
    }

    /// Ratio of Round 1 median time to the latest completed round median time (> 1.0 means faster).
    public var speedupRatio:Double? {
        let finished=rounds.filter {$0.completedAt != nil && $0.medianMs > 0}.sorted {$0.roundNumber < $1.roundNumber}
        guard finished.count >= 2,let first=finished.first,let last=finished.last else {return nil}
        return Double(first.medianMs) / Double(last.medianMs)
    }
}

// MARK: - Error Card Cabinet & Opening Repertoire & Sparring Records

public struct ErrorCard:Identifiable,Codable,Equatable,Sendable {
    public var id:String
    public var profileId:String
    public var sourceGameId:String
    public var fen:String
    public var sideToMove:String
    public var blunderUci:String
    public var blunderSan:String
    public var bestUci:String
    public var bestSan:String
    public var refutationUci:[String]
    public var wdlLoss:Double
    public var motifTags:[String]
    public var maiaHumanProbability:Double?
    public var createdAt:Date
    public var resolvedCount:Int

    public init(
        id:String=UUID().uuidString,
        profileId:String,
        sourceGameId:String,
        fen:String,
        sideToMove:String,
        blunderUci:String,
        blunderSan:String,
        bestUci:String,
        bestSan:String,
        refutationUci:[String],
        wdlLoss:Double,
        motifTags:[String],
        maiaHumanProbability:Double?=nil,
        createdAt:Date=Date(),
        resolvedCount:Int=0
    ) {
        self.id=id
        self.profileId=profileId
        self.sourceGameId=sourceGameId
        self.fen=fen
        self.sideToMove=sideToMove
        self.blunderUci=blunderUci
        self.blunderSan=blunderSan
        self.bestUci=bestUci
        self.bestSan=bestSan
        self.refutationUci=refutationUci
        self.wdlLoss=wdlLoss
        self.motifTags=motifTags
        self.maiaHumanProbability=maiaHumanProbability
        self.createdAt=createdAt
        self.resolvedCount=max(0,resolvedCount)
    }
}

public struct OpeningRepertoireNode:Identifiable,Codable,Equatable,Sendable {
    public var id:String
    public var profileId:String
    public var repertoireName:String
    public var side:String
    public var parentId:String?
    public var fen:String
    public var moveUci:String
    public var moveSan:String
    public var eco:String?
    public var openingName:String?
    public var note:String
    public var isMainline:Bool

    public init(
        id:String=UUID().uuidString,
        profileId:String,
        repertoireName:String,
        side:String,
        parentId:String?=nil,
        fen:String,
        moveUci:String,
        moveSan:String,
        eco:String?=nil,
        openingName:String?=nil,
        note:String="",
        isMainline:Bool=true
    ) {
        self.id=id
        self.profileId=profileId
        self.repertoireName=repertoireName
        self.side=side
        self.parentId=parentId
        self.fen=fen
        self.moveUci=moveUci
        self.moveSan=moveSan
        self.eco=eco
        self.openingName=openingName
        self.note=note
        self.isMainline=isMainline
    }
}

public struct SparringGameRecord:Identifiable,Codable,Equatable,Sendable {
    public var id:String
    public var profileId:String
    public var opponentKind:String
    public var opponentElo:Int
    public var timeControl:String
    public var thematicTag:String?
    public var result:String
    public var pgn:String
    public var movesCount:Int
    public var blundersCount:Int
    public var wdlAccuracy:Double
    public var playedAt:Date

    public init(
        id:String=UUID().uuidString,
        profileId:String,
        opponentKind:String,
        opponentElo:Int,
        timeControl:String,
        thematicTag:String?=nil,
        result:String,
        pgn:String,
        movesCount:Int,
        blundersCount:Int,
        wdlAccuracy:Double,
        playedAt:Date=Date()
    ) {
        self.id=id
        self.profileId=profileId
        self.opponentKind=opponentKind
        self.opponentElo=opponentElo
        self.timeControl=timeControl
        self.thematicTag=thematicTag
        self.result=result
        self.pgn=pgn
        self.movesCount=max(0,movesCount)
        self.blundersCount=max(0,blundersCount)
        self.wdlAccuracy=max(0,min(1,wdlAccuracy))
        self.playedAt=playedAt
    }
}

// MARK: - Maia & Pedagogical Opponent Service Protocols

public struct MaiaMoveProbability:Codable,Equatable,Sendable {
    public let uci:String
    public let san:String
    public let probability:Double

    public init(uci:String,san:String,probability:Double) {
        self.uci=uci
        self.san=san
        self.probability=probability
    }
}

public struct MaiaPrediction:Codable,Equatable,Sendable {
    public let targetElo:Int
    public let chosenMove:String
    public let topMoves:[MaiaMoveProbability]
    public let valueWinProbability:Double
    public let latencyMs:Int
    public let backendName:String

    public init(targetElo:Int,chosenMove:String,topMoves:[MaiaMoveProbability],valueWinProbability:Double,latencyMs:Int,backendName:String) {
        self.targetElo=targetElo
        self.chosenMove=chosenMove
        self.topMoves=topMoves
        self.valueWinProbability=valueWinProbability
        self.latencyMs=latencyMs
        self.backendName=backendName
    }
}

/// Platform-neutral offline Maia neural inference contract implemented in `CheckmateEngine`.
@MainActor public protocol MaiaService:AnyObject {
    var availableElos:[Int] {get}
    var isReady:Bool {get}
    func prepare()async throws
    func predict(fen:String,targetElo:Int,seed:UInt64?)async throws -> MaiaPrediction
}

public enum PedagogicalTier:String,Codable,CaseIterable,Sendable {
    case gentle
    case steady
    case challenge

    public var title:String {
        switch self {
        case .gentle:return String(localized:"Gentle",bundle:.checkmate)
        case .steady:return String(localized:"Steady",bundle:.checkmate)
        case .challenge:return String(localized:"Challenge",bundle:.checkmate)
        }
    }
}

// MARK: - Deterministic Position Fact Sheet (Zero-Hallucination Grounding)

public struct TacticalMotifFact:Codable,Equatable,Sendable {
    public let kind:String
    public let side:String
    public let attackerSquare:String?
    public let targetSquares:[String]
    public let summary:String

    public init(kind:String,side:String,attackerSquare:String?=nil,targetSquares:[String]=[],summary:String) {
        self.kind=kind
        self.side=side
        self.attackerSquare=attackerSquare
        self.targetSquares=targetSquares
        self.summary=summary
    }
}

public struct SquarePressureFact:Codable,Equatable,Sendable {
    public let square:String
    public let piece:String
    public let whiteAttackers:Int
    public let blackAttackers:Int
    public let isHanging:Bool

    public init(square:String,piece:String,whiteAttackers:Int,blackAttackers:Int,isHanging:Bool) {
        self.square=square
        self.piece=piece
        self.whiteAttackers=whiteAttackers
        self.blackAttackers=blackAttackers
        self.isHanging=isHanging
    }
}

public struct EngineCandidateFact:Codable,Equatable,Sendable {
    public let uci:String
    public let san:String
    public let scoreKind:String
    public let scoreValue:Int
    public let wdl:[Int]?
    public let pvSan:[String]

    public init(uci:String,san:String,scoreKind:String,scoreValue:Int,wdl:[Int]?=nil,pvSan:[String]=[]) {
        self.uci=uci
        self.san=san
        self.scoreKind=scoreKind
        self.scoreValue=scoreValue
        self.wdl=wdl
        self.pvSan=pvSan
    }
}

/// Complete deterministic board truth passed to the Socratic AI coach and MCP companion.
public struct PositionFactSheet:Codable,Equatable,Sendable {
    public let schemaVersion:Int
    public let fen:String
    public let sideToMove:String
    public let inCheck:Bool
    public let legalMoveCount:Int
    public let legalMovesSan:[String]
    public let legalMovesUci:[String]
    public let occupiedSquares:[String:String]
    public let materialBalanceWhite:Int
    public let hangingPieces:[SquarePressureFact]
    public let squarePressures:[SquarePressureFact]
    public let motifs:[TacticalMotifFact]
    public let whiteKingEscapeSquares:[String]
    public let blackKingEscapeSquares:[String]
    public let passedPawnsWhite:[String]
    public let passedPawnsBlack:[String]
    public let backRankWeakWhite:Bool
    public let backRankWeakBlack:Bool
    public let engineTopLines:[EngineCandidateFact]
    public let maiaTopMoves:[MaiaMoveProbability]

    public init(
        schemaVersion:Int=1,
        fen:String,
        sideToMove:String,
        inCheck:Bool,
        legalMoveCount:Int,
        legalMovesSan:[String],
        legalMovesUci:[String],
        occupiedSquares:[String:String],
        materialBalanceWhite:Int,
        hangingPieces:[SquarePressureFact],
        squarePressures:[SquarePressureFact],
        motifs:[TacticalMotifFact],
        whiteKingEscapeSquares:[String],
        blackKingEscapeSquares:[String],
        passedPawnsWhite:[String],
        passedPawnsBlack:[String],
        backRankWeakWhite:Bool,
        backRankWeakBlack:Bool,
        engineTopLines:[EngineCandidateFact]=[],
        maiaTopMoves:[MaiaMoveProbability]=[]
    ) {
        self.schemaVersion=schemaVersion
        self.fen=fen
        self.sideToMove=sideToMove
        self.inCheck=inCheck
        self.legalMoveCount=legalMoveCount
        self.legalMovesSan=legalMovesSan
        self.legalMovesUci=legalMovesUci
        self.occupiedSquares=occupiedSquares
        self.materialBalanceWhite=materialBalanceWhite
        self.hangingPieces=hangingPieces
        self.squarePressures=squarePressures
        self.motifs=motifs
        self.whiteKingEscapeSquares=whiteKingEscapeSquares
        self.blackKingEscapeSquares=blackKingEscapeSquares
        self.passedPawnsWhite=passedPawnsWhite
        self.passedPawnsBlack=passedPawnsBlack
        self.backRankWeakWhite=backRankWeakWhite
        self.backRankWeakBlack=backRankWeakBlack
        self.engineTopLines=engineTopLines
        self.maiaTopMoves=maiaTopMoves
    }
}

// MARK: - Real Skill Diagnostics & Portable Export Bundle

public struct BlunderRatePoint:Codable,Equatable,Sendable {
    public let gameDate:Date
    public let blundersPer10Moves:Double
    public let opponentElo:Int

    public init(gameDate:Date,blundersPer10Moves:Double,opponentElo:Int) {
        self.gameDate=gameDate
        self.blundersPer10Moves=blundersPer10Moves
        self.opponentElo=opponentElo
    }
}

public struct MotifErrorCount:Codable,Equatable,Sendable {
    public let motif:String
    public let openCount:Int
    public let resolvedCount:Int

    public init(motif:String,openCount:Int,resolvedCount:Int) {
        self.motif=motif
        self.openCount=openCount
        self.resolvedCount=resolvedCount
    }
}

public struct EloTrajectoryPoint:Codable,Equatable,Sendable {
    public let date:Date
    public let estimatedElo:Int

    public init(date:Date,estimatedElo:Int) {
        self.date=date
        self.estimatedElo=estimatedElo
    }
}

public struct LearnerDiagnosticsSnapshot:Codable,Equatable,Sendable {
    public let blunderTrend:[BlunderRatePoint]
    public let woodpeckerCycles:[WoodpeckerCycle]
    public let topErrorMotifs:[MotifErrorCount]
    public let eloTrajectory:[EloTrajectoryPoint]

    public init(blunderTrend:[BlunderRatePoint]=[],woodpeckerCycles:[WoodpeckerCycle]=[],topErrorMotifs:[MotifErrorCount]=[],eloTrajectory:[EloTrajectoryPoint]=[]) {
        self.blunderTrend=blunderTrend
        self.woodpeckerCycles=woodpeckerCycles
        self.topErrorMotifs=topErrorMotifs
        self.eloTrajectory=eloTrajectory
    }
}

/// Platform-neutral JSON export/import bundle for migrating learner progress (macOS <-> Android).
public struct LearnerExportBundle:Codable,Equatable,Sendable {
    public static let currentSchemaVersion=1
    public var schemaVersion:Int
    public var exportedAt:Date
    public var profile:LearnerProfile
    public var microDrillProgress:[MicroDrillProgress]
    public var fsrsCards:[FSRSCard]
    public var woodpeckerCycles:[WoodpeckerCycle]
    public var woodpeckerAttempts:[WoodpeckerAttempt]
    public var errorCards:[ErrorCard]
    public var openingNodes:[OpeningRepertoireNode]
    public var sparringGames:[SparringGameRecord]
    /// Forward-compatibility preservation for keys written by newer builds.
    public var unknownFields:[String:JSONValue]

    public init(
        schemaVersion:Int=LearnerExportBundle.currentSchemaVersion,
        exportedAt:Date=Date(),
        profile:LearnerProfile,
        microDrillProgress:[MicroDrillProgress]=[],
        fsrsCards:[FSRSCard]=[],
        woodpeckerCycles:[WoodpeckerCycle]=[],
        woodpeckerAttempts:[WoodpeckerAttempt]=[],
        errorCards:[ErrorCard]=[],
        openingNodes:[OpeningRepertoireNode]=[],
        sparringGames:[SparringGameRecord]=[],
        unknownFields:[String:JSONValue]=[:]
    ) {
        self.schemaVersion=schemaVersion
        self.exportedAt=exportedAt
        self.profile=profile
        self.microDrillProgress=microDrillProgress
        self.fsrsCards=fsrsCards
        self.woodpeckerCycles=woodpeckerCycles
        self.woodpeckerAttempts=woodpeckerAttempts
        self.errorCards=errorCards
        self.openingNodes=openingNodes
        self.sparringGames=sparringGames
        self.unknownFields=unknownFields
    }

    private enum CodingKeys:String,CodingKey {
        case schemaVersion,exportedAt,profile,microDrillProgress,fsrsCards,woodpeckerCycles,woodpeckerAttempts,errorCards,openingNodes,sparringGames
    }

    private struct DynamicKey:CodingKey {
        var stringValue:String
        var intValue:Int? {nil}
        init?(stringValue:String){self.stringValue=stringValue}
        init?(intValue:Int){return nil}
    }

    public init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        schemaVersion=try c.decode(Int.self,forKey:.schemaVersion)
        exportedAt=try c.decode(Date.self,forKey:.exportedAt)
        profile=try c.decode(LearnerProfile.self,forKey:.profile)
        microDrillProgress=try c.decodeIfPresent([MicroDrillProgress].self,forKey:.microDrillProgress) ?? []
        fsrsCards=try c.decodeIfPresent([FSRSCard].self,forKey:.fsrsCards) ?? []
        woodpeckerCycles=try c.decodeIfPresent([WoodpeckerCycle].self,forKey:.woodpeckerCycles) ?? []
        woodpeckerAttempts=try c.decodeIfPresent([WoodpeckerAttempt].self,forKey:.woodpeckerAttempts) ?? []
        errorCards=try c.decodeIfPresent([ErrorCard].self,forKey:.errorCards) ?? []
        openingNodes=try c.decodeIfPresent([OpeningRepertoireNode].self,forKey:.openingNodes) ?? []
        sparringGames=try c.decodeIfPresent([SparringGameRecord].self,forKey:.sparringGames) ?? []
        let known:Set<String>=["schemaVersion","exportedAt","profile","microDrillProgress","fsrsCards","woodpeckerCycles","woodpeckerAttempts","errorCards","openingNodes","sparringGames"]
        let dynamic=try decoder.container(keyedBy:DynamicKey.self)
        var extras:[String:JSONValue]=[:]
        for key in dynamic.allKeys where !known.contains(key.stringValue) {
            if let value=try? dynamic.decode(JSONValue.self,forKey:key) {extras[key.stringValue]=value}
        }
        unknownFields=extras
    }

    public func encode(to encoder:Encoder)throws {
        var c=encoder.container(keyedBy:CodingKeys.self)
        try c.encode(schemaVersion,forKey:.schemaVersion)
        try c.encode(exportedAt,forKey:.exportedAt)
        try c.encode(profile,forKey:.profile)
        try c.encode(microDrillProgress,forKey:.microDrillProgress)
        try c.encode(fsrsCards,forKey:.fsrsCards)
        try c.encode(woodpeckerCycles,forKey:.woodpeckerCycles)
        try c.encode(woodpeckerAttempts,forKey:.woodpeckerAttempts)
        try c.encode(errorCards,forKey:.errorCards)
        try c.encode(openingNodes,forKey:.openingNodes)
        try c.encode(sparringGames,forKey:.sparringGames)
        var dynamic=encoder.container(keyedBy:DynamicKey.self)
        for (k,v) in unknownFields {
            if let key=DynamicKey(stringValue:k) {try dynamic.encode(v,forKey:key)}
        }
    }
}
