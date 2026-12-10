import CheckmateAssets
import CheckmateDomain
import CheckmateRules
import CheckmateSupport
import Combine
import Foundation

/// Stage 5 Slow-Game & 5-Game Thematic Sparring Session (F-22).
/// Supports timed slow games (15+10, 30+0, Untimed) against offline Maia (600–2600 Elo) or Stockfish 19,
/// plus 5-game Thematic Sparring starting from any opening node, miniature diagram, endgame, or error card.
@MainActor public final class SparringSession:ObservableObject {
    public enum TimeControl:String,Codable,CaseIterable,Sendable {
        case rapid15_10="15+10"
        case classical30_0="30+0"
        case untimed="untimed"

        public var initialSeconds:Int? {
            switch self {
            case .rapid15_10:return 900
            case .classical30_0:return 1800
            case .untimed:return nil
            }
        }

        public var incrementSeconds:Int {
            switch self {
            case .rapid15_10:return 10
            case .classical30_0,.untimed:return 0
            }
        }

        public var title:String {
            switch self {
            case .rapid15_10:return String(localized:"15+10 Slow Rapid",bundle:.checkmate)
            case .classical30_0:return String(localized:"30+0 Classical",bundle:.checkmate)
            case .untimed:return String(localized:"Untimed Study",bundle:.checkmate)
            }
        }
    }

    public enum OpponentMode:String,Codable,CaseIterable,Sendable {
        case maia
        case stockfish
    }

    public struct ThematicMatchState:Equatable,Sendable {
        public let title:String
        public let startFEN:String
        public let totalGames:Int
        public var currentGameIndex:Int
        public var wins:Int
        public var draws:Int
        public var losses:Int
        public var isComplete:Bool {currentGameIndex >= totalGames}
    }

    private let maia:MaiaService?
    private let engine:EngineService?
    private let fairness:FairnessPolicy
    private let store:LearnerStore?
    private var profileId:String

    @Published public private(set) var opponentMode:OpponentMode = .maia
    @Published public private(set) var opponentElo:Int=1300
    @Published public private(set) var timeControl:TimeControl = .rapid15_10
    @Published public private(set) var learnerSide:String="w"
    @Published public private(set) var board:Position=[:]
    @Published public private(set) var currentFEN:String=""
    @Published public private(set) var history:[MoveRecord]=[]
    @Published public private(set) var whiteRemainingSec:Double=900
    @Published public private(set) var blackRemainingSec:Double=900
    @Published public private(set) var finishedResult:String?
    @Published public private(set) var lastMaiaPrediction:MaiaPrediction?
    @Published public private(set) var thematicMatch:ThematicMatchState?
    @Published public private(set) var lastSavedRecord:SparringGameRecord?

    private var rules:ChessRules?
    private var startFEN:String="rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    private var turnStartTime:TimeInterval=0

    public init(maia:MaiaService?,engine:EngineService?,fairness:FairnessPolicy,store:LearnerStore?,profileId:String=LearnerProfile.defaultAdultID) {
        self.maia=maia
        self.engine=engine
        self.fairness=fairness
        self.store=store
        self.profileId=profileId
    }

    public func setProfile(id:String) {
        profileId=id
    }

    public var currentTurn:String {rules?.turn ?? learnerSide}

    public func legalDestinations(from square:String)->[String] {
        guard finishedResult == nil,let rules else {return []}
        return Array(Set(rules.moves(square).map(\.to))).sorted()
    }

    public func requiresPromotion(from:String,to:String)->Bool {
        guard finishedResult == nil,let rules else {return false}
        return rules.moves(from).contains {$0.to == to && $0.promotion != nil}
    }

    /// Starts a standard slow game against Maia (600–2600 Elo) or Stockfish 19.
    public func startSlowGame(
        opponent:OpponentMode = .maia,
        elo:Int=1300,
        timeControl:TimeControl = .rapid15_10,
        learnerSide:String="w"
    )throws {
        thematicMatch=nil
        try beginBoard(startFEN:"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",opponent:opponent,elo:elo,timeControl:timeControl,learnerSide:learnerSide)
    }

    /// Starts a 5-game Thematic Sparring mini-match from any opening node, miniature diagram, endgame, or error card.
    public func startThematicSparring(
        title:String,
        startFEN:String,
        games:Int=5,
        opponent:OpponentMode = .maia,
        elo:Int=1300,
        timeControl:TimeControl = .rapid15_10,
        learnerSide:String="w"
    )throws {
        thematicMatch=ThematicMatchState(title:title,startFEN:startFEN,totalGames:max(1,games),currentGameIndex:0,wins:0,draws:0,losses:0)
        try beginBoard(startFEN:startFEN,opponent:opponent,elo:elo,timeControl:timeControl,learnerSide:learnerSide)
    }

    public func startNextThematicGame()throws -> Bool {
        guard let match=thematicMatch,!match.isComplete else {return false}
        try beginBoard(startFEN:match.startFEN,opponent:opponentMode,elo:opponentElo,timeControl:timeControl,learnerSide:learnerSide)
        return true
    }

    private func beginBoard(startFEN:String,opponent:OpponentMode,elo:Int,timeControl:TimeControl,learnerSide:String)throws {
        self.opponentMode=opponent
        self.opponentElo=max(600,min(2600,elo))
        self.timeControl=timeControl
        self.learnerSide=learnerSide
        self.startFEN=startFEN
        let r=try ChessRules(fen:startFEN)
        self.rules=r
        self.board=r.board
        self.currentFEN=r.fen
        self.history=[]
        self.finishedResult=nil
        self.lastMaiaPrediction=nil
        let baseSec=Double(timeControl.initialSeconds ?? 0)
        self.whiteRemainingSec=baseSec
        self.blackRemainingSec=baseSec
        self.turnStartTime=ProcessInfo.processInfo.systemUptime
    }

    /// Plays the learner's move, updates Fischer clock, and automatically plays the opponent's reply.
    public func playLearnerMove(uci:String,seed:UInt64?=nil)async throws {
        guard finishedResult == nil,let rules else {return}
        let mover=try rules.currentTurn()
        deductClock(for:mover,addIncrement:true)
        _ = try rules.move(uci:uci)
        board=rules.board
        currentFEN=rules.fen
        history=rules.records
        if try finalizeIfOver(rules) {return}
        try await playOpponentReply(seed:seed)
    }

    /// Triggers the opponent's move (Maia 600–2600 or Stockfish 19).
    public func playOpponentReply(seed:UInt64?=nil)async throws {
        guard finishedResult == nil,let rules else {return}
        let mover=try rules.currentTurn()
        let fen=try rules.currentFEN()
        let chosenUCI:String?

        if opponentMode == .maia,let maia {
            let prediction=try await maia.predict(fen:fen,targetElo:opponentElo,seed:seed)
            lastMaiaPrediction=prediction
            chosenUCI=prediction.chosenMove
        } else if let engine {
            try fairness.requireEngineHelp()
            let analysis=try await engine.analyzeHistory(startFEN:fen,moves:[],profile:.elo(opponentElo),limit:.nodes(40_000),multiPv:1,searchMoves:[])
            chosenUCI=analysis.bestMove ?? analysis.lines.first?.pv.first
        } else {
            chosenUCI=rules.moves().first?.uci
        }

        guard let reply=chosenUCI else {return}
        deductClock(for:mover,addIncrement:true)
        _ = try rules.move(uci:reply)
        board=rules.board
        currentFEN=rules.fen
        history=rules.records
        _ = try finalizeIfOver(rules)
    }

    public func resign()throws {
        guard finishedResult == nil,let rules else {return}
        let result = (learnerSide == "w") ? "0-1" : "1-0"
        try recordFinishedGame(result:result,rules:rules)
    }

    private func deductClock(for side:String,addIncrement:Bool) {
        guard timeControl.initialSeconds != nil else {return}
        let now=ProcessInfo.processInfo.systemUptime
        let elapsed=max(0,now - turnStartTime)
        turnStartTime=now
        let inc=addIncrement ? Double(timeControl.incrementSeconds) : 0
        if side == "w" {
            whiteRemainingSec=max(0,whiteRemainingSec - elapsed + inc)
        } else {
            blackRemainingSec=max(0,blackRemainingSec - elapsed + inc)
        }
    }

    private func finalizeIfOver(_ rules:ChessRules)throws -> Bool {
        if let ending=rules.ending {
            try recordFinishedGame(result:ending.result,rules:rules)
            return true
        }
        return false
    }

    private func recordFinishedGame(result:String,rules:ChessRules)throws {
        finishedResult=result
        if var match=thematicMatch {
            let learnerWon=(result == "1-0" && learnerSide == "w") || (result == "0-1" && learnerSide == "b")
            if result == "1/2-1/2" {match.draws += 1}
            else if learnerWon {match.wins += 1}
            else {match.losses += 1}
            match.currentGameIndex += 1
            thematicMatch=match
        }
        // The result header is a nicety: without it the moves are still saved, so a failure is logged, not shown.
        let pgn:String
        do {
            pgn=try rules.recordPGN(result:result)
        } catch {
            NativeLog.storage.error("Sparring PGN result header failed; saving the bare moves: \(String(describing:error))")
            pgn=rules.pgn
        }
        let record=SparringGameRecord(
            id:UUID().uuidString,
            profileId:profileId,
            opponentKind:opponentMode.rawValue,
            opponentElo:opponentElo,
            timeControl:timeControl.rawValue,
            thematicTag:thematicMatch?.title,
            result:result,
            pgn:pgn,
            movesCount:rules.records.count,
            blundersCount:0,
            wdlAccuracy:0.85,
            playedAt:Date()
        )
        try store?.saveSparringGame(record)
        lastSavedRecord=record
    }
}
