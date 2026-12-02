import CheckmateAssets
import CheckmateDomain
import CheckmateRules
import CheckmateSupport
import Combine
import Foundation

/// Stateful runner for Stage 0 zero-reading micro-drills (9 islands, 96 levels).
/// Handles star collection, lava swoop refutation, check-escape validation,
/// checkmate-vs-stalemate icon classification, special moves, and LearnerStore persistence.
@MainActor public final class MicroDrillSession:ObservableObject {
    public enum StepFeedback:Equatable {
        case idle
        case moved
        case starCollected(square:String)
        case illegalBounce(from:String,destinations:[String])
        case lavaRefutation(attackerFrom:String,caughtSquare:String)
        case wrongMoveRefutation(attackerFrom:String?,targetSquare:String)
        case completed(stars:Int)
    }

    public let pack:MicroDrillPack
    private let store:LearnerStore?
    private var profileId:String

    @Published public private(set) var currentIsland:MicroDrillIsland
    @Published public private(set) var currentDrill:MicroDrillDefinition
    @Published public private(set) var board:Position=[:]
    @Published public private(set) var activeSquare:String?
    @Published public private(set) var remainingStars:Set<String>=[]
    @Published public private(set) var collectedStars:Set<String>=[]
    @Published public private(set) var lavaZones:Set<String>=[]
    @Published public private(set) var lavaRays:[MicroDrillRules.LavaRay]=[]
    @Published public private(set) var checkKingSquare:String?
    @Published public private(set) var checkThreatRays:[MicroDrillRules.LavaRay]=[]
    @Published public private(set) var movesUsed:Int=0
    @Published public private(set) var mistakes:Int=0
    @Published public private(set) var feedback:StepFeedback = .idle
    @Published public private(set) var progressByDrill:[String:MicroDrillProgress]=[:]
    @Published public private(set) var pendingPromotion:(from:String,to:String)?
    /// The last failure the learner should know about (progress not loaded or saved, a drill not set up); nil when none.
    @Published public private(set) var lastError:String?

    private var capturedEnemies:Set<String>=[]
    private var rules:ChessRules?

    public init(pack:MicroDrillPack?=nil,store:LearnerStore?=nil,profileId:String=LearnerProfile.defaultKidID)throws {
        let loaded=try pack ?? MicroDrillRules.loadBundledPack()
        guard let firstIsland=loaded.islands.first,let firstDrill=firstIsland.drills.first else {
            throw CheckmateError.invalid(String(localized:"The discovery islands pack is empty.",bundle:.checkmate))
        }
        self.pack=loaded
        self.store=store
        self.profileId=profileId
        self.currentIsland=firstIsland
        self.currentDrill=firstDrill
        reloadProgress()
        load(drill:firstDrill,in:firstIsland)
    }

    public func setProfile(id:String) {
        self.profileId=id
        reloadProgress()
    }

    public func clearError() {lastError=nil}

    /// Reads the profile's saved stars; a failed read shows no stars and says so, rather than looking like a fresh start.
    private func reloadProgress() {
        guard let store else {return}
        do {
            progressByDrill=try store.microDrillProgress(profileId:profileId)
        } catch {
            NativeLog.storage.error("Micro-drill progress failed to load: \(String(describing:error))")
            progressByDrill=[:]
            lastError=userFacingMessage(error,fallback:String(localized:"Your island stars could not be loaded. New stars may not be saved.",bundle:.checkmate))
        }
    }

    public func openIsland(_ islandId:String) {
        guard let island=pack.islands.first(where:{$0.id == islandId}) else {return}
        // Jump straight to the first uncompleted drill on the island, or the first drill if all earned stars.
        let next=island.drills.first(where:{(progressByDrill[$0.id]?.stars ?? 0) == 0}) ?? island.drills.first
        if let next {
            load(drill:next,in:island)
        }
    }

    public func openDrill(_ drillId:String) {
        for island in pack.islands {
            if let drill=island.drills.first(where:{$0.id == drillId}) {
                load(drill:drill,in:island)
                return
            }
        }
    }

    public func restartCurrentDrill() {
        load(drill:currentDrill,in:currentIsland)
    }

    public func load(drill:MicroDrillDefinition,in island:MicroDrillIsland) {
        currentIsland=island
        currentDrill=drill
        movesUsed=0
        mistakes=0
        feedback = .idle
        capturedEnemies=[]
        collectedStars=[]
        pendingPromotion=nil
        checkKingSquare=nil
        checkThreatRays=[]
        lavaZones=[]
        lavaRays=[]

        if drill.kind == .starCapture || drill.kind == .dangerAvoidance {
            rules=nil
            activeSquare=drill.start
            remainingStars=Set(drill.stars)
            rebuildSinglePieceBoard()
        } else if let fen=drill.fen {
            activeSquare=nil
            remainingStars=[]
            let r:ChessRules
            do {
                r=try ChessRules(fen:fen)
            } catch {
                NativeLog.course.error("Micro-drill \(drill.id, privacy:.public) failed to set up: \(String(describing:error))")
                rules=nil
                board=[:]
                lastError=userFacingMessage(error,fallback:String(localized:"This drill could not be set up. Choose another one.",bundle:.checkmate))
                return
            }
            rules=r
            board=r.board
            if drill.kind == .checkEscape || drill.kind == .checkmateVsStalemate {
                if let threat=try? MicroDrillRules.checkThreatRays(fen:fen) {
                    checkKingSquare=threat.kingSquare
                    checkThreatRays=threat.rays
                }
            }
        }
    }

    /// Legal destinations for `square` in the current micro-drill.
    public func destinations(from square:String)->[String] {
        if currentDrill.kind == .starCapture || currentDrill.kind == .dangerAvoidance {
            guard square == activeSquare,let piece=currentDrill.piece else {return []}
            return MicroDrillRules.singlePieceDestinations(piece:piece,from:square,board:board,remainingStars:remainingStars)
        }
        guard let rules else {return []}
        return Array(Set(rules.moves(square).map(\.to))).sorted()
    }

    /// Returns whether moving `from -> to` requires the giant icon-only promotion picker.
    public func requiresPromotion(from:String,to:String)->Bool {
        guard let rules else {return false}
        return rules.moves(from).contains {$0.to == to && $0.promotion != nil}
    }

    /// Attempts a learner move on the current drill. Never shows text popups; returns visual feedback state.
    @discardableResult
    public func attemptMove(from:String,to:String,promotion:String?=nil)->StepFeedback {
        if case .completed=feedback {return feedback}

        if currentDrill.kind == .starCapture || currentDrill.kind == .dangerAvoidance {
            return attemptSinglePieceMove(from:from,to:to)
        }
        return attemptFullChessMove(from:from,to:to,promotion:promotion)
    }

    /// Submits a visual Checkmate (crown) or Stalemate (draw) choice on Island 8 status drills.
    @discardableResult
    public func submitStatus(_ status:String)->StepFeedback {
        guard currentDrill.kind == .checkmateVsStalemate else {return feedback}
        if status == currentDrill.expectedStatus {
            return finishDrill(stars:mistakes == 0 ? 3 : 2)
        } else {
            mistakes += 1
            feedback = .wrongMoveRefutation(attackerFrom:checkThreatRays.first?.from,targetSquare:checkKingSquare ?? "e1")
            return feedback
        }
    }

    /// Advances seamlessly to the next drill on the current island, or the first drill of the next island.
    public func advanceToNextDrill()->Bool {
        if let idx=currentIsland.drills.firstIndex(where:{$0.id == currentDrill.id}),idx + 1 < currentIsland.drills.count {
            load(drill:currentIsland.drills[idx+1],in:currentIsland)
            return true
        }
        if let iIdx=pack.islands.firstIndex(where:{$0.id == currentIsland.id}),iIdx + 1 < pack.islands.count {
            let nextIsland=pack.islands[iIdx+1]
            if let first=nextIsland.drills.first {
                load(drill:first,in:nextIsland)
                return true
            }
        }
        return false
    }

    public func starsEarned(on islandId:String)->(earned:Int,total:Int) {
        guard let island=pack.islands.first(where:{$0.id == islandId}) else {return (0,0)}
        let earned=island.drills.reduce(0) {$0 + (progressByDrill[$1.id]?.stars ?? 0)}
        return (earned,island.drills.count * 3)
    }

    public var totalStarsEarned:Int {
        pack.islands.reduce(0) {$0 + starsEarned(on:$1.id).earned}
    }

    public var totalStarsPossible:Int {
        pack.islands.reduce(0) {$0 + $1.drills.count * 3}
    }

    // MARK: - Private Step Evaluators

    private func rebuildSinglePieceBoard() {
        guard let piece=currentDrill.piece,let sq=activeSquare else {return}
        var next=currentDrill.pieces.filter {!capturedEnemies.contains($0.key)}
        next[sq]=piece
        board=next
        let color=piece.first ?? "w"
        let zones=MicroDrillRules.lavaZones(board:next,friendlyColor:color)
        let rays=MicroDrillRules.lavaRays(board:next,friendlyColor:color)
        if currentDrill.showLavaZones {
            lavaZones=zones
            lavaRays=rays
        } else {
            lavaZones=[]
            lavaRays=[]
        }
    }

    private func attemptSinglePieceMove(from:String,to:String)->StepFeedback {
        guard let piece=currentDrill.piece,let currentSq=activeSquare,from == currentSq else {
            let legal=activeSquare.map {destinations(from:$0)} ?? []
            feedback = .illegalBounce(from:from,destinations:legal)
            return feedback
        }
        let legal=destinations(from:from)
        guard legal.contains(to) else {
            feedback = .illegalBounce(from:from,destinations:legal)
            return feedback
        }

        let color=piece.first ?? "w"
        let enemy:Character = color == "w" ? "b" : "w"
        var nextCaptured=capturedEnemies
        if let occ=board[to],occ.first == enemy {
            nextCaptured.insert(to)
        }
        var afterBoard=currentDrill.pieces.filter {!nextCaptured.contains($0.key)}
        afterBoard[to]=piece

        let avoidLava = (currentDrill.kind == .dangerAvoidance) || (piece.last == "k")
        if avoidLava,let capturer=MicroDrillRules.lavaCapturer(on:to,board:afterBoard,friendlyColor:color) {
            mistakes += 1
            // Briefly reveal the true lava zone so the child instantly sees WHY the enemy swooped in!
            lavaZones=MicroDrillRules.lavaZones(board:afterBoard,friendlyColor:color)
            lavaRays=MicroDrillRules.lavaRays(board:afterBoard,friendlyColor:color)
            feedback = .lavaRefutation(attackerFrom:capturer,caughtSquare:to)
            return feedback
        }

        capturedEnemies=nextCaptured
        activeSquare=to
        movesUsed += 1
        var grabbedStar=false
        if remainingStars.remove(to) != nil {
            collectedStars.insert(to)
            grabbedStar=true
        }
        rebuildSinglePieceBoard()

        if remainingStars.isEmpty {
            let stars:Int
            if mistakes == 0 && movesUsed <= currentDrill.optimalMoves {
                stars=3
            } else if movesUsed <= currentDrill.maxMoves {
                stars=2
            } else {
                stars=1
            }
            return finishDrill(stars:stars)
        }

        feedback=grabbedStar ? .starCollected(square:to) : .moved
        return feedback
    }

    private func attemptFullChessMove(from:String,to:String,promotion:String?)->StepFeedback {
        guard let rules else {return feedback}
        let legalFrom=rules.moves(from)
        guard legalFrom.contains(where:{$0.to == to}) else {
            feedback = .illegalBounce(from:from,destinations:Array(Set(legalFrom.map(\.to))).sorted())
            return feedback
        }
        if promotion == nil && requiresPromotion(from:from,to:to) {
            pendingPromotion=(from,to)
            return feedback
        }
        pendingPromotion=nil
        let uci=from + to + (promotion ?? "")
        guard let played=try? rules.move(from,to,promotion ?? "q") else {
            feedback = .illegalBounce(from:from,destinations:Array(Set(legalFrom.map(\.to))).sorted())
            return feedback
        }
        movesUsed += 1
        let playedUCI=played.uci

        if currentDrill.expectedMoves.contains(playedUCI) || currentDrill.expectedMoves.contains(uci) {
            board=rules.board
            checkKingSquare=nil
            checkThreatRays=[]
            let stars = mistakes == 0 ? 3 : 2
            return finishDrill(stars:stars)
        }

        // Legal chess move, but did not solve the goal (e.g., missed the free piece or forgot to castle):
        // undo cleanly and show visual refutation feedback.
        try? rules.undo()
        board=rules.board
        mistakes += 1
        let enemyAttack=TrainingGeometry.attackers(of:to,color:rules.turn == "w" ? "b" : "w",board:board).sorted().first
        feedback = .wrongMoveRefutation(attackerFrom:enemyAttack,targetSquare:to)
        return feedback
    }

    private func finishDrill(stars:Int)->StepFeedback {
        var saved:MicroDrillProgress?
        if let store {
            do {
                saved=try store.recordMicroDrill(profileId:profileId,drillId:currentDrill.id,stars:stars,movesUsed:max(1,movesUsed))
            } catch {
                NativeLog.storage.error("Micro-drill result failed to save: \(String(describing:error))")
                lastError=userFacingMessage(error,fallback:String(localized:"Your stars could not be saved. They count for now.",bundle:.checkmate))
            }
        }
        if let saved {
            progressByDrill[currentDrill.id]=saved
        } else {
            let prev=progressByDrill[currentDrill.id]
            progressByDrill[currentDrill.id]=MicroDrillProgress(drillId:currentDrill.id,stars:max(prev?.stars ?? 0,stars),bestMoves:prev == nil ? max(1,movesUsed) : min(prev!.bestMoves,max(1,movesUsed)),attempts:(prev?.attempts ?? 0) + 1)
        }
        feedback = .completed(stars:stars)
        return feedback
    }
}
