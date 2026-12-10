import CheckmateAssets
import CheckmateDomain
import CheckmateRules
import CheckmateSupport
import Combine
import Foundation

/// Stage 3 Endgame Lab (F-18, G-TRUTH-05):
/// Drives all 144 Polgar Simple Endgames (#5063–#5206: 42 draws + 102 wins) plus exact KPK retrograde playouts.
/// Learner plays to actual resolution (checkmate, stalemate, insufficient material, 50-move/repetition draw),
/// receiving instant theoretical outcome shift feedback (`Win -> Draw` or `Draw -> Loss`).
@MainActor public final class EndgameLabSession:ObservableObject {
    public enum TheoreticalOutcome:String,Equatable,Sendable {
        case win
        case draw
        case loss
    }

    public enum Status:Equatable {
        case playing
        case goalAchieved(reason:String)
        case goalFailed(reason:String)
    }

    private var repository:PolgarRepository?
    private let engine:EngineService?
    private let fairness:FairnessPolicy

    @Published public private(set) var currentPuzzle:PolgarPuzzle?
    @Published public private(set) var targetGoal:PolgarGoal = .win
    @Published public private(set) var learnerSide:String="w"
    @Published public private(set) var board:Position=[:]
    @Published public private(set) var currentFEN:String=""
    @Published public private(set) var status:Status = .playing
    @Published public private(set) var currentTheory:TheoreticalOutcome = .win
    @Published public private(set) var shiftWarning:String?
    @Published public private(set) var movesPlayed:[MoveRecord]=[]
    /// The last failure the learner should know about (the defender's reply not played); nil when none.
    @Published public private(set) var lastError:String?

    private var rules:ChessRules?

    public init(repository:PolgarRepository?,engine:EngineService?,fairness:FairnessPolicy) {
        self.repository=repository
        self.engine=engine
        self.fairness=fairness
    }

    public func setRepository(_ newRepository:PolgarRepository?) {
        repository=newRepository
    }

    public var currentTurn:String {rules?.turn ?? learnerSide}

    public func legalDestinations(from square:String)->[String] {
        guard status == .playing,let rules else {return []}
        return Array(Set(rules.moves(square).map(\.to))).sorted()
    }

    public func requiresPromotion(from:String,to:String)->Bool {
        guard status == .playing,let rules else {return false}
        return rules.moves(from).contains {$0.to == to && $0.promotion != nil}
    }

    public func restartCurrentEndgame()throws {
        guard let puzzle=currentPuzzle else {return}
        try load(puzzle:puzzle)
    }

    public func endgames(goal:PolgarGoal?=nil)throws -> [PolgarPuzzle] {
        guard let repository else {return []}
        return try repository.puzzles(chapter:.simpleEndgames,goal:goal)
    }

    public func load(puzzle:PolgarPuzzle)throws {
        currentPuzzle=puzzle
        targetGoal=puzzle.goal
        learnerSide=puzzle.sideToMove
        rules=try ChessRules(fen:puzzle.fen)
        board=rules?.board ?? [:]
        currentFEN=rules?.fen ?? puzzle.fen
        status = .playing
        shiftWarning=nil
        movesPlayed=[]
        currentTheory = evaluateKPKOrGoal(fen:currentFEN,fallbackGoal:puzzle.goal)
    }

    public func loadCustomKPK(fen:String,goal:PolgarGoal)throws {
        let synthetic=PolgarPuzzle(id:0,chapter:.simpleEndgames,chapterTitle:String(localized:"KPK Endgame",bundle:.checkmate),subsection:"KPK",goal:goal,sideToMove:fen.split(separator:" ").dropFirst().first.map(String.init) ?? "w",fen:fen,keyMoves:[])
        try load(puzzle:synthetic)
    }

    /// Plays the learner's move, evaluates any theoretical Win->Draw / Draw->Loss shift, and replies with KPK exact oracle or Stockfish.
    public func playLearnerMove(uci:String)async throws {
        guard status == .playing,let rules else {return}
        let beforeTheory=currentTheory
        _ = try rules.move(uci:uci)
        board=rules.board
        currentFEN=rules.fen
        movesPlayed=rules.records
        shiftWarning=nil

        if checkTerminal(rules) {return}

        // Detect theoretical outcome shift immediately using KPK exact tablebase or Stockfish 19.
        let afterTheory=try await evaluateTheory(fen:currentFEN)
        currentTheory=afterTheory
        if targetGoal == .win && beforeTheory == .win && afterTheory == .draw {
            shiftWarning=String(localized:"Theoretical shift: that move turned a winning endgame into a draw.",bundle:.checkmate)
        } else if targetGoal == .draw && beforeTheory == .draw && afterTheory == .loss {
            shiftWarning=String(localized:"Theoretical shift: that move turned a drawn endgame into a loss.",bundle:.checkmate)
        }

        // Defender reply: exact KPK oracle first, else Stockfish 19 (guarded by FairnessPolicy), else deterministic legal move.
        let replyUCI:String?
        if let kpkMove=try KPKRetrogradeTable.shared.bestMove(fen:currentFEN) {
            replyUCI=kpkMove
        } else if let engine {
            try fairness.requireEngineHelp()
            let analysis=try await engine.analyzeHistory(startFEN:currentFEN,moves:[],profile:.skill(20),limit:.nodes(40_000),multiPv:1,searchMoves:[])
            replyUCI=analysis.bestMove ?? analysis.lines.first?.pv.first
        } else {
            replyUCI=rules.moves().first?.uci
        }

        if let replyUCI {
            do {
                try rules.move(uci:replyUCI)
                board=rules.board
                currentFEN=rules.fen
                movesPlayed=rules.records
                _ = checkTerminal(rules)
            } catch {
                NativeLog.engine.error("Endgame defender reply \(replyUCI, privacy:.public) was not playable: \(String(describing:error))")
                lastError=String(localized:"The defender could not reply. Open the endgame again to restart it.",bundle:.checkmate)
            }
        }
    }

    public func clearError() {lastError=nil}

    private func evaluateKPKOrGoal(fen:String,fallbackGoal:PolgarGoal)->TheoreticalOutcome {
        if let kpk=KPKRetrogradeTable.shared.evaluate(fen:fen) {
            let board:Position
            do {
                board=try ChessRules(fen:fen).currentBoard()
            } catch {
                NativeLog.engine.error("Endgame position failed to read for its outcome: \(String(describing:error))")
                return fallbackGoal == .draw ? .draw : .win
            }
            let pawnIsWhite=board.values.contains("wp")
            let learnerHasPawn=(learnerSide == "w") == pawnIsWhite
            if kpk == .draw {return .draw}
            return learnerHasPawn ? .win : .loss
        }
        return fallbackGoal == .draw ? .draw : .win
    }

    private func evaluateTheory(fen:String)async throws -> TheoreticalOutcome {
        if KPKRetrogradeTable.shared.evaluate(fen:fen) != nil {
            return evaluateKPKOrGoal(fen:fen,fallbackGoal:targetGoal)
        }
        if let engine {
            try fairness.requireEngineHelp()
            let res=try await engine.analyzeHistory(startFEN:fen,moves:[],profile:.skill(20),limit:.nodes(25_000),multiPv:1,searchMoves:[])
            if let score=res.lines.first?.score {
                let sign = (learnerSide == "w") ? 1 : -1
                if score.kind == "mate" {
                    return score.value * sign > 0 ? .win : .loss
                }
                let cp=score.value * sign
                if cp >= 180 {return .win}
                if cp <= -180 {return .loss}
                return .draw
            }
        }
        return currentTheory
    }

    private func checkTerminal(_ rules:ChessRules)->Bool {
        if rules.checkmate {
            let winner = rules.turn == "w" ? "b" : "w"
            if winner == learnerSide && targetGoal == .win {
                status = .goalAchieved(reason:String(localized:"Checkmate! Endgame converted cleanly.",bundle:.checkmate))
            } else {
                status = .goalFailed(reason:String(localized:"Checkmated. Try the endgame again.",bundle:.checkmate))
            }
            return true
        }
        if rules.draw || rules.threefoldRepetition || rules.fiftyMoveClaim {
            if targetGoal == .draw {
                status = .goalAchieved(reason:String(localized:"Draw secured! Theoretical defense succeeded.",bundle:.checkmate))
            } else {
                status = .goalFailed(reason:String(localized:"The endgame ended in a draw instead of a win.",bundle:.checkmate))
            }
            return true
        }
        return false
    }
}
