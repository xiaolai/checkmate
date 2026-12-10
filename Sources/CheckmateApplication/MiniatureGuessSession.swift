import CheckmateAssets
import CheckmateDomain
import CheckmateRules
import CheckmateSupport
import Combine
import Foundation

/// Stage 4 Master Guess-the-Move session for all 600 Polgar Miniature Games (#4463–#5062, F-16).
/// Groups games by the 6 kingside target squares (f3/f6, g3/g6, h3/h6, f2/f7, g2/g7, h2/h7),
/// autoplays the opening at 0.4s/move right up to the `{Diagram}` critical moment, grades the guess,
/// and unlocks full post-guess exploration of the continuation, footnotes, and errata notes.
@MainActor public final class MiniatureGuessSession:ObservableObject {
    public enum Phase:Equatable {
        case idle
        case playingOpening(step:Int,total:Int)
        case awaitingGuess
        case guessed(correct:Bool,chosenSan:String,bookSan:String)
        case exploring(index:Int,total:Int)
    }

    public struct TargetGroup:Identifiable,Equatable,Sendable {
        public let id:String
        public let subsection:String
        public let squareLabel:String
        public let startID:Int
        public let endID:Int
        public let count:Int
    }

    private var repository:PolgarRepository?
    @Published public private(set) var groups:[TargetGroup]=[]
    @Published public private(set) var currentGame:PolgarPuzzle?
    @Published public private(set) var phase:Phase = .idle
    @Published public private(set) var board:Position=[:]
    @Published public private(set) var currentFEN:String=""
    @Published public private(set) var playedMoves:[MoveRecord]=[]
    @Published public private(set) var fullGameRecords:[MoveRecord]=[]
    @Published public private(set) var footnotes:String?
    @Published public private(set) var diagramStepIndex:Int=0
    /// The last failure the learner should know about (the game list not loaded); nil when none.
    @Published public private(set) var lastError:String?

    private var rules:ChessRules?
    private var autoplayTask:Task<Void,Never>?

    public init(repository:PolgarRepository?) {
        self.repository=repository
        reloadGroups()
    }

    public func setRepository(_ newRepository:PolgarRepository?) {
        repository=newRepository
        reloadGroups()
    }

    private func reloadGroups() {
        guard let repository else {groups=[];return}
        do {
            let subs=try repository.subsections(for:.miniatureGames)
            self.groups=subs.enumerated().map {idx,s in
                let label=String(s.subsection.prefix(7))
                return TargetGroup(id:"mini-group-\(idx+1)",subsection:s.subsection,squareLabel:label,startID:s.startID,endID:s.endID,count:s.count)
            }
        } catch {
            NativeLog.course.error("Miniature game groups failed to load: \(String(describing:error))")
            self.lastError=userFacingMessage(error,fallback:String(localized:"The miniature games could not be loaded.",bundle:.checkmate))
        }
    }

    public var currentTurn:String {rules?.turn ?? currentGame?.sideToMove ?? "w"}

    public func legalDestinations(from square:String)->[String] {
        guard case .awaitingGuess=phase,let rules else {return []}
        return Array(Set(rules.moves(square).map(\.to))).sorted()
    }

    public func requiresPromotion(from:String,to:String)->Bool {
        guard case .awaitingGuess=phase,let rules else {return false}
        return rules.moves(from).contains {$0.to == to && $0.promotion != nil}
    }

    public func clearError() {lastError=nil}

    public func games(in group:TargetGroup)throws -> [PolgarPuzzle] {
        guard let repository else {return []}
        return try repository.puzzles(chapter:.miniatureGames,subsection:group.subsection)
    }

    /// Loads a miniature game and optionally autoplays `openingMoves` at 0.4s per move until `{Diagram}`.
    public func load(game:PolgarPuzzle,autoplay:Bool=true,stepDelayMs:Int=400)throws {
        autoplayTask?.cancel()
        currentGame=game
        footnotes=game.variationsRaw
        playedMoves=[]
        fullGameRecords=[]

        let r=try ChessRules()
        if let start=game.startFen,!start.isEmpty {try r.load(start)}
        self.rules=r
        self.board=r.board
        self.currentFEN=r.fen

        // Pre-compute the complete legal game timeline so exploring step-by-step is instant.
        let pre=try ChessRules()
        if let start=game.startFen,!start.isEmpty {try pre.load(start)}
        for san in game.openingMoves {_ = try pre.move(san:san)}
        diagramStepIndex=pre.records.count
        for san in game.continuationMoves {_ = try pre.move(san:san)}
        fullGameRecords=pre.records

        if !autoplay || stepDelayMs <= 0 || game.openingMoves.isEmpty {
            try jumpToDiagram()
            return
        }

        let total=game.openingMoves.count
        phase = .playingOpening(step:0,total:total)
        autoplayTask=Task {[weak self] in
            guard let self else {return}
            for (idx,san) in game.openingMoves.enumerated() {
                try? await Task.sleep(for:.milliseconds(stepDelayMs))
                guard !Task.isCancelled else {return}
                guard let r=self.rules else {break}
                do {_ = try r.move(san:san)} catch {
                    // A replay that cannot go on would leave the guess on the wrong position: go straight to the diagram.
                    NativeLog.course.error("Miniature opening move failed: \(String(describing:error))")
                    do {try self.jumpToDiagram()} catch {
                        NativeLog.course.error("Miniature diagram failed to load: \(String(describing:error))")
                        self.lastError=userFacingMessage(error,fallback:String(localized:"This game could not be set up. Choose another one.",bundle:.checkmate))
                    }
                    return
                }
                self.board=r.board
                self.currentFEN=r.fen
                self.playedMoves=r.records
                self.phase = .playingOpening(step:idx + 1,total:total)
            }
            guard !Task.isCancelled else {return}
            self.phase = .awaitingGuess
        }
    }

    /// Immediately reaches the `{Diagram}` critical position ready for the learner's guess.
    public func jumpToDiagram()throws {
        autoplayTask?.cancel()
        guard let game=currentGame else {return}
        let r=try ChessRules()
        if let start=game.startFen,!start.isEmpty {try r.load(start)}
        for san in game.openingMoves {_ = try r.move(san:san)}
        self.rules=r
        self.board=r.board
        self.currentFEN=r.fen
        self.playedMoves=r.records
        self.phase = .awaitingGuess
    }

    /// Grades the learner's candidate move at the `{Diagram}` critical moment.
    @discardableResult
    public func submitGuess(uci:String)throws -> Bool {
        guard case .awaitingGuess=phase,let game=currentGame,let rules else {return false}
        let moved=try rules.move(uci:uci)
        let bookSan=game.keyMoves.first ?? game.continuationMoves.first ?? ""
        let correct=game.keyMoves.contains {PolgarSolutionNode.normalizeSAN($0) == PolgarSolutionNode.normalizeSAN(moved.san)}
            || PolgarSolutionNode.normalizeSAN(bookSan) == PolgarSolutionNode.normalizeSAN(moved.san)
        board=rules.board
        currentFEN=rules.fen
        playedMoves=rules.records
        phase = .guessed(correct:correct,chosenSan:moved.san,bookSan:bookSan)
        return correct
    }

    /// Steps cleanly through any point in the full miniature game (opening -> diagram -> winning attack).
    public func seek(index:Int)throws {
        autoplayTask?.cancel()
        guard let game=currentGame else {return}
        let clamped=max(0,min(fullGameRecords.count,index))
        let r=try ChessRules()
        if let start=game.startFen,!start.isEmpty {try r.load(start)}
        for i in 0..<clamped {
            _ = try r.move(uci:fullGameRecords[i].uci)
        }
        self.rules=r
        self.board=r.board
        self.currentFEN=r.fen
        self.playedMoves=r.records
        self.phase = .exploring(index:clamped,total:fullGameRecords.count)
    }

    public func cancelAutoplay() {
        autoplayTask?.cancel()
        autoplayTask=nil
    }
}
