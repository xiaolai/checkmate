import CheckmateAssets
import CheckmateDomain
import CheckmateRules
import CheckmateSupport
import Combine
import Foundation

/// Interactive session for Polgar 5334 mate trees (Mate in 1/2/3), 128 Polgar Combinations exam (F-19),
/// personal Error Cards (F-24), Woodpecker cycles (F-13), FSRS-5 scheduling (F-14),
/// and Anti-Guessing Commit-Line + Blindfold calculation modes (F-15).
@MainActor public final class PolgarDrillSession:ObservableObject {
    public enum Status:Equatable {
        case solving
        case awaitingDefenderReply
        case refuting(RefutationResult)
        case solved(firstTry:Bool,elapsedMs:Int)
        case revealed
    }

    public struct CombinationExamReport:Equatable,Sendable {
        public let totalAttempted:Int
        public let solvedFirstTry:Int
        public let averageMs:Int
        public let missedPuzzleIDs:[Int]
        public var accuracy:Double {totalAttempted > 0 ? Double(solvedFirstTry) / Double(totalAttempted) : 0}
    }

    private var repository:PolgarRepository?
    private let store:LearnerStore?
    private let refutationEngine:RefutationEngine?
    private let engine:EngineService?
    private let fairness:FairnessPolicy
    public let woodpecker:WoodpeckerTracker

    @Published public private(set) var currentPuzzle:PolgarPuzzle?
    @Published public private(set) var currentErrorCard:ErrorCard?
    @Published public private(set) var currentFEN:String=""
    @Published public private(set) var board:Position=[:]
    @Published public private(set) var sideToMove:String="w"
    @Published public private(set) var status:Status = .solving
    @Published public private(set) var hintsUsed:Int=0
    @Published public private(set) var mistakes:Int=0
    @Published public private(set) var playedHistory:[MoveRecord]=[]
    @Published public private(set) var lastHintText:String?
    @Published public private(set) var hintHighlightSquare:String?
    /// Commit-Line mode (F-15): learner queues the full multi-move line before submitting.
    @Published public var commitLineMode:Bool=false
    @Published public private(set) var queuedCommitMoves:[String]=[]
    /// Blindfold mode (F-15): suppresses board animation while mentally calculating deep lines.
    @Published public var blindfoldMode:Bool=false
    /// Untagged exam mode for the 128 Polgar combinations (#5207-#5334, F-19).
    @Published public private(set) var examMode:Bool=false
    @Published public private(set) var examReport:CombinationExamReport?

    private var profileId:String
    private var rules:ChessRules?
    private var currentNode:PolgarSolutionNode?
    private var linearMovesRemaining:[String]=[]
    private var puzzleQueue:[PolgarPuzzle]=[]
    private var queueIndex:Int=0
    private var puzzleStartUptime:TimeInterval=0
    private var examAttempts:[(id:Int,firstTry:Bool,ms:Int)]=[]

    public init(
        repository:PolgarRepository?,
        store:LearnerStore?,
        refutationEngine:RefutationEngine?,
        engine:EngineService?,
        fairness:FairnessPolicy,
        profileId:String=LearnerProfile.defaultAdultID
    ) {
        self.repository=repository
        self.store=store
        self.refutationEngine=refutationEngine
        self.engine=engine
        self.fairness=fairness
        self.profileId=profileId
        self.woodpecker=WoodpeckerTracker(store:store)
    }

    public func setProfile(id:String) {
        profileId=id
    }

    public func setRepository(_ newRepository:PolgarRepository?) {
        repository=newRepository
    }

    public var queueCount:Int {puzzleQueue.count}
    public var queuePosition:Int {puzzleQueue.isEmpty ? 0 : queueIndex + 1}
    public var hasNextPuzzle:Bool {queueIndex + 1 < puzzleQueue.count}
    public var currentTurn:String {rules?.turn ?? sideToMove}
    public var inCheckSquare:String? {
        guard let rules,rules.check else {return nil}
        return TrainingGeometry.square(of:rules.turn + "k",on:board)
    }

    public func restartCurrentPuzzle()throws {
        if let puzzle=currentPuzzle {
            try loadCurrent(puzzle)
        } else if let err=currentErrorCard {
            try load(errorCard:err)
        }
    }

    /// Loads a sequence of Polgar puzzles (e.g., a 30-puzzle pack or FSRS review queue).
    public func load(puzzles:[PolgarPuzzle],examMode:Bool=false)throws {
        guard !puzzles.isEmpty else {
            throw CheckmateError.invalid(String(localized:"No puzzles available in this pack.",bundle:.checkmate))
        }
        self.puzzleQueue=puzzles
        self.queueIndex=0
        self.examMode=examMode
        self.examAttempts=[]
        self.examReport=nil
        try loadCurrent(puzzles[0])
    }

    /// Loads a curated pack from `PolgarRepository`.
    public func loadPack(_ pack:PolgarPack,startWoodpecker:Bool=false,targetSeconds:Int=5)throws {
        guard let repository else {
            throw CheckmateError.unavailable(String(localized:"The Polgár 5334 training database is unavailable.",bundle:.checkmate))
        }
        let puzzles=try repository.puzzles(idRange:pack.startID...pack.endID)
        if startWoodpecker {
            _ = try woodpecker.startNewCycle(profileId:profileId,packId:pack.id,title:pack.title,puzzleIds:puzzles.map(\.id),targetSeconds:targetSeconds)
        }
        try load(puzzles:puzzles,examMode:pack.chapter == .polgarCombinations)
    }

    /// Loads a personal Error Card from the learner's error cabinet (F-24) into interactive solving mode.
    public func load(errorCard:ErrorCard)throws {
        currentErrorCard=errorCard
        currentPuzzle=nil
        currentNode=nil
        linearMovesRemaining=[errorCard.bestSan]
        rules=try ChessRules(fen:errorCard.fen)
        currentFEN=rules?.fen ?? errorCard.fen
        board=rules?.board ?? [:]
        sideToMove=errorCard.sideToMove
        status = .solving
        hintsUsed=0
        mistakes=0
        playedHistory=[]
        queuedCommitMoves=[]
        lastHintText=nil
        hintHighlightSquare=nil
        puzzleStartUptime=ProcessInfo.processInfo.systemUptime
    }

    private func loadCurrent(_ puzzle:PolgarPuzzle)throws {
        currentErrorCard=nil
        currentPuzzle=puzzle
        currentNode=puzzle.solutionTree
        linearMovesRemaining=puzzle.moves.isEmpty ? puzzle.keyMoves : puzzle.moves
        rules=try ChessRules(fen:puzzle.fen)
        currentFEN=rules?.fen ?? puzzle.fen
        board=rules?.board ?? [:]
        sideToMove=rules?.turn ?? puzzle.sideToMove
        status = .solving
        hintsUsed=0
        mistakes=0
        playedHistory=[]
        queuedCommitMoves=[]
        lastHintText=nil
        hintHighlightSquare=nil
        puzzleStartUptime=ProcessInfo.processInfo.systemUptime
    }

    public func legalDestinations(from square:String)->[String] {
        guard let rules else {return []}
        return Array(Set(rules.moves(square).map(\.to))).sorted()
    }

    /// Queues a move in Commit-Line mode (F-15) without revealing the opponent's reply until `submitCommittedLine()`.
    public func queueCommitMove(uci:String) {
        guard commitLineMode else {return}
        queuedCommitMoves.append(uci)
    }

    public func clearCommitLine() {
        queuedCommitMoves=[]
    }

    /// Verifies an entire multi-move line submitted in Commit-Line mode (F-15).
    /// Supports alternating `(attacker, defender, attacker, ...)` full calculation sequences OR attacker-only key sequences.
    public func submitCommittedLine()async throws -> Bool {
        guard !queuedCommitMoves.isEmpty,let puzzle=currentPuzzle else {return false}
        let verify=try ChessRules(fen:puzzle.fen)
        var node=puzzle.solutionTree
        let submitted=queuedCommitMoves
        queuedCommitMoves=[]

        if let rootTree=node {
            // Validate full alternating calculation sequence against `solutionTree`.
            var idx=0
            while idx < submitted.count {
                let uci=submitted[idx]
                guard let played=try? verify.move(uci:uci) else {
                    mistakes += 1
                    try await triggerRefutation(afterWrongUCI:uci)
                    return false
                }
                guard let afterAttacker=node?.afterAttackerMove(played.san) else {
                    mistakes += 1
                    try await triggerRefutation(afterWrongUCI:uci)
                    return false
                }
                if case .terminal=afterAttacker {
                    // Solved! Replay on live board.
                    rules=verify
                    currentFEN=verify.fen
                    board=verify.board
                    playedHistory=verify.records
                    return try completeSolve()
                }
                idx += 1
                // Next submitted move can be the predicted defender reply, or if omitted we apply stubborn defense.
                let defChoice:(san:String,next:PolgarSolutionNode)?
                if idx < submitted.count,let defMove=try? verify.move(uci:submitted[idx]),let child=afterAttacker.defenderReplies[defMove.san] ?? afterAttacker.defenderReplies.first(where:{PolgarSolutionNode.normalizeSAN($0.key) == PolgarSolutionNode.normalizeSAN(defMove.san)})?.value {
                    defChoice=(defMove.san,child)
                    idx += 1
                } else if let stubborn=afterAttacker.stubbornDefenderReply() {
                    _ = try verify.move(san:stubborn.san)
                    defChoice=stubborn
                } else {
                    defChoice=nil
                }
                guard let nextNode=defChoice?.next else {
                    mistakes += 1
                    return false
                }
                node=nextNode
                _ = rootTree
            }
            // Incomplete line — didn't reach checkmate yet!
            mistakes += 1
            lastHintText=String(localized:"Calculate all the way to checkmate before submitting the line.",bundle:.checkmate)
            return false
        } else {
            // Linear combination/error-card line: verify first move via standard submission.
            return try await submitMove(uci:submitted[0])
        }
    }

    /// Submits one interactive learner move (handles multi-solution mate trees, defender replies, Stockfish alternative wins, and visual refutation).
    @discardableResult
    public func submitMove(from:String,to:String,promotion:String="q")async throws -> Bool {
        try await submitMove(uci:from + to + (requiresPromotion(from:from,to:to) ? promotion : ""))
    }

    public func requiresPromotion(from:String,to:String)->Bool {
        guard let rules else {return false}
        return rules.moves(from).contains {$0.to == to && $0.promotion != nil}
    }

    @discardableResult
    public func submitMove(uci:String)async throws -> Bool {
        guard status == .solving,let rules else {return false}
        if commitLineMode {
            queueCommitMove(uci:uci)
            return true
        }
        let beforeFEN=try rules.currentFEN()
        let moved=try rules.move(uci:uci)

        // Case A: Mate-in-1/2/3 solution tree (4,463 puzzles)
        if let node=currentNode {
            if let afterAttacker=node.afterAttackerMove(moved.san) {
                currentFEN=rules.fen
                board=rules.board
                playedHistory=rules.records

                if case .terminal=afterAttacker {
                    return try completeSolve()
                }
                if let stubborn=afterAttacker.stubbornDefenderReply() {
                    status = .awaitingDefenderReply
                    let replyRec=try rules.move(san:stubborn.san)
                    _ = replyRec
                    currentNode=stubborn.next
                    currentFEN=rules.fen
                    board=rules.board
                    playedHistory=rules.records
                    status = .solving
                    return true
                }
                // Check if checkmate was already delivered via an equivalent forced checkmate line.
                if try rules.isCheckmate() {
                    return try completeSolve()
                }
            }
            // Also accept any unrecorded legal checkmate-in-1 if it literally checkmated on this move!
            if try rules.isCheckmate() {
                currentFEN=rules.fen
                board=rules.board
                playedHistory=rules.records
                return try completeSolve()
            }

            // Wrong move! Undo and trigger visual refutation.
            mistakes += 1
            let wrongAfterFEN=try rules.currentFEN()
            try rules.undo()
            currentFEN=beforeFEN
            board=rules.board
            try await triggerRefutation(fenAfterWrong:wrongAfterFEN,movedTo:moved.to)
            return false
        }

        // Case B: Polgar Combinations (#5207–#5333) or Error Card (linear mainline + Stockfish equivalent-win check)
        let expectedSAN=linearMovesRemaining.first
        let matchedBook = expectedSAN.map {PolgarSolutionNode.normalizeSAN($0) == PolgarSolutionNode.normalizeSAN(moved.san)} ?? false
        let matchedErrorCard = currentErrorCard.map {$0.bestUci == moved.uci || PolgarSolutionNode.normalizeSAN($0.bestSan) == PolgarSolutionNode.normalizeSAN(moved.san)} ?? false

        var equivalentWin=false
        if !matchedBook && !matchedErrorCard,let engine,currentPuzzle?.chapter == .polgarCombinations {
            try fairness.requireEngineHelp()
            let eval=try await engine.analyzeHistory(startFEN:rules.fen,moves:[],profile:.skill(20),limit:.nodes(40_000),multiPv:1,searchMoves:[])
            if let line=eval.lines.first {
                // Note: `rules.fen` is now opponent to move, so a winning move for learner means opponent's score is <= -300 cp or mate against opponent!
                let oppSign = (rules.turn == "w") ? 1 : -1
                if line.score.kind == "mate" && line.score.value * oppSign < 0 {
                    equivalentWin=true
                } else if line.score.kind == "cp" && line.score.value * oppSign <= -350 {
                    equivalentWin=true
                }
            }
        }

        if matchedBook || matchedErrorCard || equivalentWin {
            currentFEN=rules.fen
            board=rules.board
            playedHistory=rules.records
            if !linearMovesRemaining.isEmpty {linearMovesRemaining.removeFirst()}
            // If opponent reply follows in linear combination, play it automatically!
            if let oppSan=linearMovesRemaining.first,linearMovesRemaining.count >= 2 {
                linearMovesRemaining.removeFirst()
                if (try? rules.move(san:oppSan)) != nil {
                    currentFEN=rules.fen
                    board=rules.board
                    playedHistory=rules.records
                    return true
                }
            }
            return try completeSolve()
        }

        mistakes += 1
        let wrongAfterFEN=try rules.currentFEN()
        try rules.undo()
        currentFEN=beforeFEN
        board=rules.board
        try await triggerRefutation(fenAfterWrong:wrongAfterFEN,movedTo:moved.to)
        return false
    }

    /// 3-tier non-spoiler scaffolding hints (F-26):
    /// Hint 1: tactical region/concept only (zero square/move leakage);
    /// Hint 2: highlights the key attacking piece square;
    /// Hint 3: reveals the move cleanly.
    public func requestHint()->String {
        hintsUsed += 1
        let targetSAN = currentNode?.attackerMoves.first ?? linearMovesRemaining.first ?? currentErrorCard?.bestSan
        if hintsUsed == 1 {
            hintHighlightSquare=nil
            if currentPuzzle?.goal.mateDepth != nil {
                lastHintText=String(localized:"Look for a forcing move that takes away the enemy king's escape squares.",bundle:.checkmate)
            } else {
                lastHintText=String(localized:"Check every forcing capture, check, and undefended target on the board.",bundle:.checkmate)
            }
        } else if hintsUsed == 2 {
            if let targetSAN,let rules,let match=rules.moves().first(where:{PolgarSolutionNode.normalizeSAN($0.san) == PolgarSolutionNode.normalizeSAN(targetSAN)}) {
                hintHighlightSquare=match.from
                lastHintText=String(localized:"Look closely at the highlighted piece.",bundle:.checkmate)
            } else {
                lastHintText=String(localized:"Focus on your most active attacking piece.",bundle:.checkmate)
            }
        } else {
            if let targetSAN {
                lastHintText=String(localized:"Key move: \(targetSAN)",bundle:.checkmate)
            } else {
                lastHintText=String(localized:"Review the main tactical idea and try the forcing line.",bundle:.checkmate)
            }
            status = .revealed
        }
        return lastHintText ?? ""
    }

    public func nextPuzzle()throws -> Bool {
        guard queueIndex + 1 < puzzleQueue.count else {
            if examMode {
                let total=examAttempts.count
                let firstTries=examAttempts.filter(\.firstTry).count
                let avg=total > 0 ? examAttempts.reduce(0) {$0 + $1.ms} / total : 0
                let missed=examAttempts.filter {!$0.firstTry}.map(\.id)
                examReport=CombinationExamReport(totalAttempted:total,solvedFirstTry:firstTries,averageMs:avg,missedPuzzleIDs:missed)
            }
            return false
        }
        queueIndex += 1
        try loadCurrent(puzzleQueue[queueIndex])
        return true
    }

    public func clearRefutation() {
        if case .refuting=status {status = .solving}
    }

    // MARK: - Private Completion & FSRS/Woodpecker Integration

    private func triggerRefutation(afterWrongUCI uci:String)async throws {
        guard let rules else {return}
        let copy=try ChessRules(fen:rules.fen)
        guard let moved=try? copy.move(uci:uci) else {return}
        try await triggerRefutation(fenAfterWrong:copy.fen,movedTo:moved.to)
    }

    private func triggerRefutation(fenAfterWrong:String,movedTo:String)async throws {
        if let refuter=refutationEngine,let ref=try await refuter.refute(fenAfterWrongMove:fenAfterWrong,movedTo:movedTo) {
            status = .refuting(ref)
        } else {
            status = .solving
        }
    }

    private func completeSolve()throws -> Bool {
        let elapsedMs=max(100,Int(((ProcessInfo.processInfo.systemUptime - puzzleStartUptime) * 1000.0).rounded()))
        let firstTry = (mistakes == 0 && hintsUsed == 0)
        status = .solved(firstTry:firstTry,elapsedMs:elapsedMs)

        // Update Woodpecker tracker if active on this puzzle.
        if let puzzle=currentPuzzle,woodpecker.currentPuzzleID == puzzle.id {
            _ = try woodpecker.recordSolve(firstTry:firstTry,hintsUsed:hintsUsed)
        }

        // Update FSRS-5 card automatically for Polgar puzzles and Error Cards (F-14, F-24).
        if let store {
            let now=Date()
            if let puzzle=currentPuzzle {
                let cardId=FSRSCard.cardID(sourceType:.polgar,sourceRef:String(puzzle.id))
                let existing=try store.fsrsCard(profileId:profileId,cardId:cardId)
                    ?? FSRSCard(id:cardId,profileId:profileId,sourceType:.polgar,sourceRef:String(puzzle.id),dueAt:now)
                let rating=FSRSScheduler.inferredRating(solvedFirstTry:firstTry,hintsUsed:hintsUsed,elapsedMs:elapsedMs)
                // Always schedule if missed/hinted/slow or already in FSRS deck.
                if !firstTry || existing.reps > 0 || rating != .easy {
                    let updated=FSRSScheduler.review(existing,rating:rating,elapsedMs:elapsedMs,at:now)
                    try store.saveFSRSCard(updated)
                }
                if examMode {
                    examAttempts.append((puzzle.id,firstTry,elapsedMs))
                }
            } else if var err=currentErrorCard {
                let cardId=FSRSCard.cardID(sourceType:.errorCard,sourceRef:err.id)
                let existing=try store.fsrsCard(profileId:profileId,cardId:cardId)
                    ?? FSRSCard(id:cardId,profileId:profileId,sourceType:.errorCard,sourceRef:err.id,dueAt:now)
                let rating=FSRSScheduler.inferredRating(solvedFirstTry:firstTry,hintsUsed:hintsUsed,elapsedMs:elapsedMs)
                let updated=FSRSScheduler.review(existing,rating:rating,elapsedMs:elapsedMs,at:now)
                try store.saveFSRSCard(updated)
                if firstTry {
                    err.resolvedCount += 1
                    try store.saveErrorCard(err)
                    currentErrorCard=err
                }
            }
        }
        return true
    }
}
