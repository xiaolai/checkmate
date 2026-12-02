import CheckmateAssets
import CheckmateDomain
import CheckmateRules
import Combine
import Foundation

/// `@MainActor` Discovery-First session controller orchestrating:
/// - 18-rule DAG progression (`R01–R18`) across Micro-Worlds `W0–W6`
/// - Kingless (`W0–W3`) and full-rule (`W4–W6`) board physics via `DiscoveryBoardEngine`
/// - 5-type Chaos Classifier (`DiscoveryChaosTracker`) + Restraint Engine (`DiscoveryRestraintEngine`)
/// - Pedagogical opponent replies via `DiscoveryOpponentService` (injected from `CheckmateEngine`)
/// - Per-profile persistence in `LearnerStore` (`profile_extras["discovery_mastery_v1"]`), FSRS rule cards, and `YesterdayMoment` blunder export.
@MainActor
public final class DiscoverySessionController:ObservableObject {
    @Published public private(set) var mastery:DiscoveryMasteryState
    @Published public private(set) var board:Position=[:]
    @Published public private(set) var activeCaption:DiscoveryCaption?
    @Published public private(set) var actionPill:DiscoveryAction?
    @Published public private(set) var threatRays:[DiscoveryThreatRay]=[]
    @Published public private(set) var flashDestinations:[String]=[]
    @Published public private(set) var illegalBounceSquare:String?
    @Published public private(set) var blockerHighlightSquare:String?
    @Published public private(set) var selectedSquare:String?
    @Published public private(set) var lastMoveFrom:String?
    @Published public private(set) var lastMoveTo:String?
    @Published public private(set) var isThinking:Bool=false
    @Published public private(set) var audioSuppressedForLastIllegal:Bool=false

    public var onMoveSound:((_ capture:Bool,_ check:Bool,_ undo:Bool)->Void)?
    public var onCaptionSpoken:((DiscoveryCaption)->Void)?
    public var onIllegalBounce:((_ from:String,_ legalDestinations:[String],_ suppressAudio:Bool)->Void)?

    public let boardEngine:DiscoveryBoardEngine
    public private(set) var chaosTracker=DiscoveryChaosTracker(windowSize:6)
    public private(set) var restraint:DiscoveryRestraintEngine
    public private(set) var masteryLoadFailed:Bool=false

    private let opponent:any DiscoveryOpponentService
    private let engine:(any EngineService)?
    private let fairness:FairnessPolicy
    private let store:LearnerStore?
    private let profileIDProvider:()->String
    private let now:()->Date
    private var moveSeedCounter:UInt64=1
    private var replyGeneration:UInt64=0
    private var lastOpponentMove:DiscoveryOpponentMove?
    private var undoneMoveKeys:Set<String>=[]

    public init(
        opponent:any DiscoveryOpponentService,
        engine:(any EngineService)?=nil,
        fairness:FairnessPolicy?=nil,
        store:LearnerStore?=nil,
        profileIDProvider:@escaping ()->String={LearnerProfile.defaultAdultID},
        restraint:DiscoveryRestraintEngine=DiscoveryRestraintEngine(minSilentTurns:2,cooldownSeconds:4.0),
        now:@escaping ()->Date={Date()}
    ) {
        self.opponent=opponent
        self.engine=engine
        self.fairness=fairness ?? FairnessPolicy()
        self.store=store
        self.profileIDProvider=profileIDProvider
        self.restraint=restraint
        self.now=now

        let initialMastery:DiscoveryMasteryState
        if let store {
            do {
                if let saved=try store.profileExtra(
                    profileId:profileIDProvider(),
                    key:DiscoveryMasteryState.profileExtraKey,
                    as:DiscoveryMasteryState.self
                ) {
                    initialMastery=saved
                } else {
                    initialMastery=DiscoveryMasteryState(currentWorld:.w0,lastUpdatedAt:now())
                }
                self.masteryLoadFailed=false
            } catch {
                self.masteryLoadFailed=true
                initialMastery=DiscoveryMasteryState(currentWorld:.w0,lastUpdatedAt:now())
            }
        } else {
            initialMastery=DiscoveryMasteryState(currentWorld:.w0,lastUpdatedAt:now())
            self.masteryLoadFailed=false
        }
        self.mastery=initialMastery
        self.boardEngine=DiscoveryBoardEngine(world:initialMastery.currentWorld)
        self.board=boardEngine.board
        self.activeCaption=DiscoveryCaptionCatalog.worldInvitation(for:initialMastery.currentWorld)
    }

    public var statusText:String {
        mastery.currentWorld.title
    }

    public var canTakeBack:Bool {
        boardEngine.canUndo && !isThinking
    }

    public var currentFEN:String? {
        boardEngine.currentFEN
    }

    /// Legal destinations for the currently selected square (or any square).
    public func legalDestinations(from square:String)->[String] {
        boardEngine.legalDestinations(from:square)
    }

    /// Starts or resumes Discovery mode on `world` (or current persisted world when nil).
    public func start(world:MicroWorldID?=nil) {
        let target=world ?? mastery.currentWorld
        jumpToWorld(target)
    }

    /// Suspends Discovery mode cleanly (invalidating any in-flight opponent reply).
    public func suspend() {
        cancelPendingReply()
        clearTransientHighlights()
    }

    /// Reloads persisted `DiscoveryMasteryState` for the active profile without overwriting on failure.
    public func reloadForActiveProfile() {
        cancelPendingReply()
        if let store {
            do {
                if let saved=try store.profileExtra(
                    profileId:profileIDProvider(),
                    key:DiscoveryMasteryState.profileExtraKey,
                    as:DiscoveryMasteryState.self
                ) {
                    mastery=saved
                } else {
                    mastery=DiscoveryMasteryState(currentWorld:.w0,lastUpdatedAt:now())
                }
                masteryLoadFailed=false
            } catch {
                masteryLoadFailed=true
                mastery=DiscoveryMasteryState(currentWorld:.w0,lastUpdatedAt:now())
            }
        } else {
            masteryLoadFailed=false
            mastery=DiscoveryMasteryState(currentWorld:.w0,lastUpdatedAt:now())
        }
        loadWorldIntoBoard(mastery.currentWorld,customFEN:nil,customBoard:nil,persist:false)
    }

    /// Direct placement escape hatch (`W0–W6`), or custom position setup for tests/scenarios.
    public func jumpToWorld(_ world:MicroWorldID,customFEN:String?=nil,customBoard:Position?=nil) {
        cancelPendingReply()
        loadWorldIntoBoard(world,customFEN:customFEN,customBoard:customBoard,persist:true)
    }

    private func loadWorldIntoBoard(_ world:MicroWorldID,customFEN:String?,customBoard:Position?,persist:Bool) {
        mastery.currentWorld=world
        boardEngine.load(world:world,customFEN:customFEN,customBoard:customBoard)
        board=boardEngine.board
        chaosTracker.reset()
        undoneMoveKeys.removeAll()
        clearTransientHighlights()
        actionPill = world == .w5 ? .advanceFullBoard : nil
        activeCaption=DiscoveryCaptionCatalog.worldInvitation(for:world)
        if persist {persistMastery()}
    }

    /// Resets the current micro-world cleanly.
    public func resetCurrentWorld() {
        jumpToWorld(mastery.currentWorld)
    }

    /// Synchronously selects a friendly source square (or toggles/switches selection) on `@MainActor`.
    /// Returns `true` if handled synchronously without needing an async drop; returns `false` when `selectedSquare`
    /// is already set and `square` is a target drop square (caller should invoke `handleDrop`).
    @discardableResult
    public func selectSourceSquare(_ square:String)->Bool {
        guard !isThinking else {return true}
        if let from=selectedSquare {
            if from == square {
                selectedSquare=nil
                flashDestinations=[]
                return true
            }
            if let piece=board[square],piece.hasPrefix(boardEngine.turn) {
                selectedSquare=square
                flashDestinations=boardEngine.legalDestinations(from:square)
                return true
            }
            return false
        }
        if let piece=board[square],piece.hasPrefix(boardEngine.turn) {
            selectedSquare=square
            flashDestinations=boardEngine.legalDestinations(from:square)
        } else {
            selectedSquare=nil
            flashDestinations=[]
        }
        return true
    }

    /// Handles tap-to-select / tap-to-move interaction on the Studio board.
    public func select(square:String)async {
        guard !isThinking else {return}
        if selectSourceSquare(square) {return}
        if let from=selectedSquare {
            selectedSquare=nil
            await handleDrop(from:from,to:square)
        }
    }

    /// Core Discovery interaction loop: handles a drag-and-drop or tap move from `from` to `to`.
    /// Never blocks a legal move pre-drop (Anti-Atrophy).
    public func handleDrop(from:String,to:String,promotion:String?=nil)async {
        guard !isThinking else {return}
        let timestamp=now()
        selectedSquare=nil
        illegalBounceSquare=nil
        blockerHighlightSquare=nil
        audioSuppressedForLastIllegal=false

        let outcome=boardEngine.attemptMove(from:from,to:to,promotion:promotion)
        switch outcome {
        case .illegal(let reason,let pieceKind,let legalDests,let rays,let blocker):
            let tracked=chaosTracker.recordIllegal(
                reason:reason,
                pieceKind:pieceKind,
                square:from,
                at:timestamp
            )
            illegalBounceSquare=from
            flashDestinations=legalDests
            threatRays=rays
            blockerHighlightSquare=blocker
            audioSuppressedForLastIllegal=tracked.shouldSuppressAudio
            onIllegalBounce?(from,legalDests,tracked.shouldSuppressAudio)

            if let caption=restraint.captionForIllegal(
                chaos:tracked.chaos,
                reason:reason,
                pieceKind:pieceKind,
                anchorSquare:from,
                consecutiveForPiece:tracked.consecutiveForPiece,
                state:mastery,
                now:timestamp
            ) {
                presentCaption(caption,suppressAudio:tracked.shouldSuppressAudio)
                mastery.captionedTurns += 1
            } else if tracked.chaos == .illegalGeometry && tracked.consecutiveForPiece < 2 {
                // Silent physics-before-words on 1st Type 1 geometry slip!
                activeCaption=nil
            }

            if tracked.chaos == .blockedPathFrustration,
               !mastery.masteredRules.contains(.knightLeap),
               !boardEngine.usesStandardRules,
               !board.values.contains("wn") {
                actionPill = .introduceKnight
            }

        case .legal(let move,let unlockedEvidence,let hangingWarning,let hangingValueCp,let fenBefore):
            board=boardEngine.board
            lastMoveFrom=move.from
            lastMoveTo=move.to
            threatRays=[]
            flashDestinations=[]
            blockerHighlightSquare=nil
            mastery.totalTurns += 1

            onMoveSound?(move.captured != nil,move.isCheck,false)

            let chaos=chaosTracker.recordLegal(
                from:move.from,
                to:move.to,
                captured:move.captured != nil,
                isCheck:move.isCheck,
                isPawnMove:move.piece.last == "p",
                hangingValueCp:hangingValueCp,
                isThreefoldRepetition:move.isThreefoldRepetition,
                at:timestamp
            )

            let moveKey="\(mastery.currentWorld.rawValue):\(move.uci)"
            let wasUndoneRepeat=undoneMoveKeys.remove(moveKey) != nil
            let newlyMastered = wasUndoneRepeat ? [] : updateMasteryAndFSRS(move:move,evidence:unlockedEvidence,at:timestamp)
            let wasUndefended=boardEngine.isSquareUndefended(move.to)

            // Seed Yesterday's Moment on severe W4–W6 blunders without scolding today.
            if boardEngine.usesStandardRules,hangingValueCp >= 300,let fenBefore {
                seedBlunderMoment(fenBefore:fenBefore,move:move,at:timestamp)
            }

            // Edge case: self-stalemate in W4–W5 unlocks R15 calmly and offers reset CTA.
            if move.isStalemate {
                _ = mastery.recordEvidence(for:.stalemateDraw,at:timestamp)
                actionPill = .resetBoard
                if let stalemateCap=DiscoveryCaptionCatalog.caption(forKey:"edge_stalemate",anchorSquare:move.to) {
                    presentCaption(stalemateCap)
                    mastery.captionedTurns += 1
                    restraint.markCaptionEmitted(key:stalemateCap.key,at:timestamp)
                }
                persistMastery()
                return
            }

            if let caption=restraint.captionForLegal(
                newlyMastered:newlyMastered,
                chaos:chaos,
                isThreefoldRepetition:move.isThreefoldRepetition,
                anchorSquare:move.to,
                state:mastery,
                now:timestamp
            ) {
                presentCaption(caption)
                mastery.captionedTurns += 1
            } else {
                activeCaption=nil
            }

            // Check graduation or opponent material extinction before asking opponent to reply.
            if shouldGraduateWorld() {
                transitionToNextMicroWorld(at:timestamp)
                return
            }

            if !boardEngine.usesStandardRules && boardEngine.hasNoPieces(for:"b") {
                if mastery.currentWorld.next != nil {
                    transitionToNextMicroWorld(at:timestamp)
                } else {
                    resetCurrentWorld()
                }
                return
            }

            if boardEngine.isCheckmate {
                actionPill = .resetBoard
                if activeCaption == nil,let cap=DiscoveryCaptionCatalog.caption(forKey:"milestone_checkmate",anchorSquare:move.to) {
                    presentCaption(cap)
                }
                persistMastery()
                return
            }

            if boardEngine.isInsufficientMaterial || boardEngine.isThreefoldRepetition {
                actionPill = .resetBoard
                if activeCaption == nil,let cap=DiscoveryCaptionCatalog.caption(forKey:"edge_draw",anchorSquare:move.to) {
                    presentCaption(cap)
                }
                persistMastery()
                return
            }

            await playOpponentReply(
                chaosSignal:chaos,
                lastMoveFrom:move.from,
                lastMoveTo:move.to,
                hangingWarning:hangingWarning,
                wasUndefended:wasUndefended,
                at:timestamp
            )
            persistMastery()
        }
    }

    /// Executes a contextual "Yes, And..." action from the Control Bar.
    public func performAction(_ action:DiscoveryAction) {
        cancelPendingReply()
        switch action {
        case .introduceKnight:
            if let sq=boardEngine.insertKnight(for:"w") {
                board=boardEngine.board
                mastery.knightIntroduced=true
                actionPill=nil
                if let cap=DiscoveryCaptionCatalog.caption(forKey:"edge_knight_placed",anchorSquare:sq) {
                    presentCaption(cap)
                }
                persistMastery()
            }
        case .advanceFullBoard:
            jumpToWorld(.w6)
        case .resetBoard:
            resetCurrentWorld()
        }
    }

    /// `Take Back (⌘Z)`: cleanly restores the board prior to the learner's last move (and opponent's reply if played).
    @discardableResult
    public func takeBack()->Bool {
        guard canTakeBack else {return false}
        cancelPendingReply()
        if let lastLearner=boardEngine.history.last(where:{$0.color == "w"}) {
            undoneMoveKeys.insert("\(mastery.currentWorld.rawValue):\(lastLearner.uci)")
        }
        let undone=boardEngine.undoLastLearnerTurn(learnerColor:"w")
        guard undone > 0 else {return false}
        board=boardEngine.board
        chaosTracker.reset()
        clearTransientHighlights()
        lastMoveFrom=boardEngine.history.last?.from
        lastMoveTo=boardEngine.history.last?.to
        actionPill = mastery.currentWorld == .w5 ? .advanceFullBoard : nil
        activeCaption=nil
        onMoveSound?(false,false,true)
        return true
    }

    // MARK: - Opponent Reply & Graduation

    private func cancelPendingReply() {
        replyGeneration &+= 1
        isThinking=false
    }

    /// Fetches up to 6 natural Stockfish candidates in `W5–W6`, strictly guarded by `FairnessPolicy` (P0-6).
    private func fetchEngineCandidates(fen:String)async throws -> [String]? {
        guard fairness.engineHelpAllowed,let engine else {return nil}
        do {
            let analysis=try await engine.analyzeHistory(
                startFEN:fen,
                moves:[],
                profile:.skill(4),
                limit:.nodes(12_000),
                multiPv:6
            )
            let firstMoves=analysis.lines.compactMap {$0.pv.first}
            return firstMoves.isEmpty ? nil : firstMoves
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
    }

    private func playOpponentReply(
        chaosSignal:DiscoveryChaosKind?,
        lastMoveFrom:String,
        lastMoveTo:String,
        hangingWarning:HangingPieceWarning?,
        wasUndefended:Bool,
        at timestamp:Date
    )async {
        let gen=replyGeneration
        isThinking=true
        defer {if gen == replyGeneration {isThinking=false}}

        var preferredUCIs:[String]?=nil
        if mastery.currentWorld >= .w5,let fen=boardEngine.currentFEN {
            do {
                preferredUCIs=try await fetchEngineCandidates(fen:fen)
            } catch is CancellationError {
                return
            } catch {
                preferredUCIs=nil
            }
            guard gen == replyGeneration,!Task.isCancelled else {return}
        }

        moveSeedCounter &+= 1
        let request=DiscoveryOpponentRequest(
            world:mastery.currentWorld,
            board:boardEngine.board,
            fen:boardEngine.currentFEN,
            whiteToMove:boardEngine.turn == "w",
            frontierRule:mastery.frontierRule,
            allowCheckmate:mastery.masteredRules.contains(.checkmateWin),
            chaosKind:chaosSignal,
            lastLearnerMoveFrom:lastMoveFrom,
            lastLearnerMoveTo:lastMoveTo,
            preferredUCIs:preferredUCIs,
            seed:moveSeedCounter
        )

        var chosenReply:DiscoveryOpponentMove?=nil
        do {
            chosenReply=try await opponent.chooseMove(request:request)
        } catch is CancellationError {
            return
        } catch {
            chosenReply=nil
        }
        guard gen == replyGeneration,!Task.isCancelled else {return}

        // P0-5: Never leave turn stranded on "b" when opponent has no kingless move or selector returned nil/threw.
        if chosenReply == nil {
            if !boardEngine.usesStandardRules {
                boardEngine.forceKinglessTurn("w")
                if boardEngine.allKinglessLegalMoves().isEmpty {
                    resetCurrentWorld()
                } else if let cap=DiscoveryCaptionCatalog.caption(forKey:"edge_opponent_blocked") {
                    presentCaption(cap)
                }
                return
            } else {
                // Standard rules fallback: play first legal move if non-terminal, else surface terminal CTA.
                if let fallback=firstStandardFallbackMove() {
                    chosenReply=fallback
                } else {
                    handlePostReplyTerminalState(anchorSquare:lastMoveTo,at:timestamp)
                    return
                }
            }
        }

        guard let reply=chosenReply else {return}
        lastOpponentMove=reply

        let replyOutcome=boardEngine.attemptMove(from:reply.from,to:reply.to,promotion:reply.promotion)
        if case .legal(let oppMove,_,_,_,_)=replyOutcome {
            board=boardEngine.board
            self.lastMoveFrom=oppMove.from
            self.lastMoveTo=oppMove.to
            onMoveSound?(oppMove.captured != nil,oppMove.isCheck,false)

            // If opponent delivered check, illuminate rays from ALL checking pieces (handles discovered checks!).
            if oppMove.isCheck,let kingSq=TrainingGeometry.square(of:"wk",on:board) {
                let checkers=TrainingGeometry.attackers(of:kingSq,color:"b",board:board).sorted()
                threatRays = checkers.isEmpty
                    ? [DiscoveryThreatRay(from:oppMove.to,to:kingSq)]
                    : checkers.map {DiscoveryThreatRay(from:$0,to:kingSq)}
            } else if reply.capturedHanging || (hangingWarning != nil && oppMove.to == lastMoveTo) {
                // Brief capture trace line for honest consequence on Type 5 hangs.
                threatRays=[DiscoveryThreatRay(from:oppMove.from,to:oppMove.to)]
                // P1-10: Emit sabotage caption only after opponent actually captures the hanging piece.
                if chaosSignal == .deliberateSabotage,
                   let cap=restraint.captionForSabotageConsequence(undefended:wasUndefended,anchorSquare:oppMove.to,now:timestamp) {
                    presentCaption(cap)
                    mastery.captionedTurns += 1
                }
            }

            // Edge case: learner lost all pieces in kingless W0–W3 -> calm reset, never "You Lose!".
            if !boardEngine.usesStandardRules && boardEngine.hasNoPieces(for:"w") {
                boardEngine.load(world:mastery.currentWorld)
                board=boardEngine.board
                clearTransientHighlights()
                if let cap=DiscoveryCaptionCatalog.caption(forKey:"edge_no_pieces") {
                    presentCaption(cap)
                }
                return
            }

            // P1-8: Evaluate post-reply terminal states in W4–W6 so learner is never dead-ended.
            if boardEngine.usesStandardRules {
                handlePostReplyTerminalState(anchorSquare:oppMove.to,at:timestamp)
            }
        } else if !boardEngine.usesStandardRules {
            boardEngine.forceKinglessTurn("w")
        }
    }

    private func firstStandardFallbackMove()->DiscoveryOpponentMove? {
        for sq in boardEngine.board.keys.sorted() {
            guard let p=boardEngine.board[sq],p.hasPrefix(boardEngine.turn) else {continue}
            if let to=boardEngine.legalDestinations(from:sq).first {
                let promo:String? = (p.last == "p" && (to.hasSuffix("1") || to.hasSuffix("8"))) ? "q" : nil
                return DiscoveryOpponentMove(from:sq,to:to,promotion:promo,uci:sq + to + (promo ?? ""))
            }
        }
        return nil
    }

    private func handlePostReplyTerminalState(anchorSquare:String?,at timestamp:Date) {
        if boardEngine.isCheckmate {
            actionPill = .resetBoard
            if let cap=DiscoveryCaptionCatalog.caption(forKey:"edge_checkmate_loss",anchorSquare:anchorSquare) {
                presentCaption(cap)
                restraint.markCaptionEmitted(key:cap.key,at:timestamp)
            }
        } else if boardEngine.isStalemate {
            _ = mastery.recordEvidence(for:.stalemateDraw,at:timestamp)
            actionPill = .resetBoard
            if let cap=DiscoveryCaptionCatalog.caption(forKey:"edge_stalemate",anchorSquare:anchorSquare) {
                presentCaption(cap)
                restraint.markCaptionEmitted(key:cap.key,at:timestamp)
            }
        } else if boardEngine.isInsufficientMaterial || boardEngine.isThreefoldRepetition {
            _ = mastery.recordEvidence(for:.drawConditions,at:timestamp)
            actionPill = .resetBoard
            if let cap=DiscoveryCaptionCatalog.caption(forKey:"edge_draw",anchorSquare:anchorSquare) {
                presentCaption(cap)
                restraint.markCaptionEmitted(key:cap.key,at:timestamp)
            }
        }
    }

    private func updateMasteryAndFSRS(move:DiscoveryMoveRecord,evidence:[DiscoveryRuleID],at timestamp:Date)->[DiscoveryRuleID] {
        var newlyMastered:[DiscoveryRuleID]=[]
        for rule in evidence {
            if rule == .queenCombined {
                if let (ff,fr)=TrainingGeometry.coordinates(move.from),let (tf,tr)=TrainingGeometry.coordinates(move.to) {
                    if ff == tf || fr == tr {mastery.queenStraightSeen=true}
                    else if abs(tf - ff) == abs(tr - fr) {mastery.queenDiagonalSeen=true}
                }
                // P0-3: Increment evidenceCounts[.queenCombined] so W2 graduation is never deadlocked!
                mastery.evidenceCounts[.queenCombined,default:0] += 1
                mastery.lastUpdatedAt=timestamp
                if mastery.queenStraightSeen && mastery.queenDiagonalSeen && !mastery.masteredRules.contains(.queenCombined) {
                    mastery.masteredRules.insert(.queenCombined)
                    newlyMastered.append(.queenCombined)
                    recordRuleFSRS(rule:.queenCombined,at:timestamp)
                }
                continue
            }
            if rule == .checkResolutionTriad,let mode=move.checkEscapeMode {
                mastery.checkEscapeModes.insert(mode)
            }
            if mastery.recordEvidence(for:rule,at:timestamp) {
                newlyMastered.append(rule)
                recordRuleFSRS(rule:rule,at:timestamp)
            }
        }
        return newlyMastered
    }

    private func shouldGraduateWorld()->Bool {
        switch mastery.currentWorld {
        case .w0:
            return mastery.masteredRules.contains(.rookRay) && mastery.masteredRules.contains(.captureDisplacement)
        case .w1:
            return mastery.masteredRules.contains(.bishopDiagonal)
        case .w2:
            return mastery.masteredRules.contains(.knightLeap)
                && mastery.masteredRules.contains(.pawnDiagonalCapture)
                && (mastery.masteredRules.contains(.queenCombined) || (mastery.evidenceCounts[.queenCombined] ?? 0) >= 1)
        case .w3:
            return mastery.masteredRules.contains(.pawnPromotion)
        case .w4:
            return mastery.masteredRules.contains(.checkResolutionTriad) && mastery.masteredRules.contains(.checkmateWin)
        case .w5:
            return mastery.masteredRules.contains(.castlingSpecial)
                && (mastery.masteredRules.contains(.stalemateDraw) || mastery.masteredRules.contains(.enPassantSpecial))
        case .w6:
            return false
        }
    }

    private func transitionToNextMicroWorld(at timestamp:Date) {
        guard let next=mastery.currentWorld.next else {return}
        cancelPendingReply()
        mastery.currentWorld=next
        boardEngine.load(world:next)
        board=boardEngine.board
        chaosTracker.reset()
        undoneMoveKeys.removeAll()
        clearTransientHighlights()
        actionPill = next == .w5 ? .advanceFullBoard : nil
        let invitation=DiscoveryCaptionCatalog.worldInvitation(for:next)
        presentCaption(invitation)
        restraint.markCaptionEmitted(key:invitation.key,at:timestamp)
        persistMastery()
    }

    private func presentCaption(_ caption:DiscoveryCaption,suppressAudio:Bool=false) {
        guard DiscoveryCopyGuard.isValid(caption.text) else {return}
        activeCaption=caption
        if !suppressAudio {
            onCaptionSpoken?(caption)
        }
    }

    private func clearTransientHighlights() {
        selectedSquare=nil
        threatRays=[]
        flashDestinations=[]
        illegalBounceSquare=nil
        blockerHighlightSquare=nil
        lastMoveFrom=nil
        lastMoveTo=nil
    }

    private func persistMastery() {
        guard let store,!masteryLoadFailed else {return}
        try? store.saveProfileExtra(
            mastery,
            profileId:profileIDProvider(),
            key:DiscoveryMasteryState.profileExtraKey
        )
    }

    private func recordRuleFSRS(rule:DiscoveryRuleID,at timestamp:Date) {
        guard let store else {return}
        let profileId=profileIDProvider()
        let ref=rule.progressRef
        let existing=(try? store.allFSRSCards(profileId:profileId).first(where:{$0.id == ref.cardID}))
        let base=existing ?? FSRSCard(
            id:ref.cardID,
            profileId:profileId,
            sourceType:ref.sourceType,
            sourceRef:ref.sourceRef,
            dueAt:timestamp
        )
        let reviewed=FSRSScheduler.review(base,rating:.good,at:timestamp)
        try? store.saveFSRSCard(reviewed)
    }

    private func seedBlunderMoment(fenBefore:String,move:DiscoveryMoveRecord,at timestamp:Date) {
        guard let store else {return}
        // P1-1: Compute a genuine stronger alternative; never store the blunder itself as `bestUci`.
        guard let best=opponent.bestAlternativeMove(fen:fenBefore,excludingUci:move.uci),
              best.uci != move.uci else {return}
        let profileId=profileIDProvider()
        let tomorrow=timestamp.addingTimeInterval(86_400)
        let moment=YesterdayMoment(
            id:"discovery-\(Int(timestamp.timeIntervalSince1970))-\(move.uci)",
            sourceGameId:"discovery-\(mastery.currentWorld.rawValue)",
            moveNumber:max(1,(boardEngine.history.count + 1) / 2),
            side:move.color,
            fenBefore:fenBefore,
            playedSan:move.san,
            bestSan:best.san,
            bestUci:best.uci,
            wdlLoss:0.25,
            scheduledFor:tomorrow
        )
        try? store.saveYesterdayMoment(moment,profileId:profileId)
    }
}
