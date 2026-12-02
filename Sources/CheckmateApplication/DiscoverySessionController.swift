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

    private let opponent:any DiscoveryOpponentService
    private let store:LearnerStore?
    private let profileIDProvider:()->String
    private let now:()->Date
    private var moveSeedCounter:UInt64=1
    private var lastOpponentMove:DiscoveryOpponentMove?

    public init(
        opponent:any DiscoveryOpponentService,
        store:LearnerStore?=nil,
        profileIDProvider:@escaping ()->String={LearnerProfile.defaultAdultID},
        restraint:DiscoveryRestraintEngine=DiscoveryRestraintEngine(minSilentTurns:2,cooldownSeconds:4.0),
        now:@escaping ()->Date={Date()}
    ) {
        self.opponent=opponent
        self.store=store
        self.profileIDProvider=profileIDProvider
        self.restraint=restraint
        self.now=now

        let initialMastery:DiscoveryMasteryState
        if let store,
           let saved=try? store.profileExtra(
                profileId:profileIDProvider(),
                key:DiscoveryMasteryState.profileExtraKey,
                as:DiscoveryMasteryState.self
           ) {
            initialMastery=saved
        } else {
            initialMastery=DiscoveryMasteryState(currentWorld:.w0,lastUpdatedAt:now())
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

    /// Reloads persisted `DiscoveryMasteryState` for the active profile.
    public func reloadForActiveProfile() {
        if let store,
           let saved=try? store.profileExtra(
                profileId:profileIDProvider(),
                key:DiscoveryMasteryState.profileExtraKey,
                as:DiscoveryMasteryState.self
           ) {
            mastery=saved
        } else {
            mastery=DiscoveryMasteryState(currentWorld:.w0,lastUpdatedAt:now())
        }
        jumpToWorld(mastery.currentWorld)
    }

    /// Direct placement escape hatch (`W0–W6`), or custom position setup for tests/scenarios.
    public func jumpToWorld(_ world:MicroWorldID,customFEN:String?=nil,customBoard:Position?=nil) {
        mastery.currentWorld=world
        boardEngine.load(world:world,customFEN:customFEN,customBoard:customBoard)
        board=boardEngine.board
        chaosTracker.reset()
        clearTransientHighlights()
        actionPill = world == .w5 ? .advanceFullBoard : nil
        activeCaption=DiscoveryCaptionCatalog.worldInvitation(for:world)
        persistMastery()
    }

    /// Resets the current micro-world cleanly.
    public func resetCurrentWorld() {
        jumpToWorld(mastery.currentWorld)
    }

    /// Handles tap-to-select / tap-to-move interaction on the Studio board.
    public func select(square:String)async {
        guard !isThinking else {return}
        if let from=selectedSquare {
            if from == square {
                selectedSquare=nil
                flashDestinations=[]
                return
            }
            if let piece=board[square],piece.hasPrefix(boardEngine.turn) {
                selectedSquare=square
                flashDestinations=boardEngine.legalDestinations(from:square)
                return
            }
            selectedSquare=nil
            await handleDrop(from:from,to:square)
            return
        }
        if let piece=board[square],piece.hasPrefix(boardEngine.turn) {
            selectedSquare=square
            flashDestinations=boardEngine.legalDestinations(from:square)
        } else {
            selectedSquare=nil
            flashDestinations=[]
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
                presentCaption(caption)
            } else {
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

            let newlyMastered=updateMasteryAndFSRS(move:move,evidence:unlockedEvidence,at:timestamp)

            // Seed Yesterday's Moment on severe W4–W6 blunders without scolding today.
            if boardEngine.usesStandardRules,hangingValueCp >= 300,let fenBefore {
                seedBlunderMoment(fenBefore:fenBefore,move:move,at:timestamp)
            }

            // Edge case: self-stalemate in W4–W5 unlocks R15 calmly.
            if move.isStalemate {
                _ = mastery.recordEvidence(for:.stalemateDraw,at:timestamp)
                if let stalemateCap=DiscoveryCaptionCatalog.caption(forKey:"edge_stalemate",anchorSquare:move.to) {
                    presentCaption(stalemateCap)
                    mastery.captionedTurns += 1
                    restraint.markCaptionEmitted(at:timestamp)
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

            if boardEngine.isCheckmate || boardEngine.isInsufficientMaterial {
                persistMastery()
                return
            }

            await playOpponentReply(
                chaosSignal:chaos,
                lastMoveFrom:move.from,
                lastMoveTo:move.to,
                hangingWarning:hangingWarning,
                at:timestamp
            )
            persistMastery()
        }
    }

    /// Executes a contextual "Yes, And..." action from the Control Bar.
    public func performAction(_ action:DiscoveryAction) {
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
        let plies = boardEngine.turn == "w" ? 2 : 1
        let undone=boardEngine.undo(plies:plies)
        guard undone > 0 else {return false}
        board=boardEngine.board
        clearTransientHighlights()
        activeCaption=nil
        onMoveSound?(false,false,true)
        return true
    }

    // MARK: - Opponent Reply & Graduation

    private func playOpponentReply(
        chaosSignal:DiscoveryChaosKind?,
        lastMoveFrom:String,
        lastMoveTo:String,
        hangingWarning:HangingPieceWarning?,
        at timestamp:Date
    )async {
        isThinking=true
        defer {isThinking=false}

        moveSeedCounter &+= 1
        let request=DiscoveryOpponentRequest(
            world:mastery.currentWorld,
            board:boardEngine.board,
            fen:boardEngine.currentFEN,
            whiteToMove:boardEngine.turn == "w",
            frontierRule:mastery.frontierRule,
            chaosKind:chaosSignal,
            lastLearnerMoveFrom:lastMoveFrom,
            lastLearnerMoveTo:lastMoveTo,
            seed:moveSeedCounter
        )

        guard let reply=try? await opponent.chooseMove(request:request) else {
            return
        }
        lastOpponentMove=reply

        let replyOutcome=boardEngine.attemptMove(from:reply.from,to:reply.to,promotion:reply.promotion)
        if case .legal(let oppMove,_,_,_,_)=replyOutcome {
            board=boardEngine.board
            self.lastMoveFrom=oppMove.from
            self.lastMoveTo=oppMove.to
            onMoveSound?(oppMove.captured != nil,oppMove.isCheck,false)

            // If opponent delivered check, illuminate the attack ray to the learner's King.
            if oppMove.isCheck,let kingSq=TrainingGeometry.square(of:"wk",on:board) {
                threatRays=[DiscoveryThreatRay(from:oppMove.to,to:kingSq)]
            } else if reply.capturedHanging || (hangingWarning != nil && oppMove.to == lastMoveTo) {
                // Brief capture trace line for honest consequence on Type 5 hangs.
                threatRays=[DiscoveryThreatRay(from:oppMove.from,to:oppMove.to)]
            }

            // Edge case: learner lost all pieces in kingless W0–W3 -> calm reset, never "You Lose!".
            if !boardEngine.usesStandardRules && boardEngine.hasNoPieces(for:"w") {
                boardEngine.load(world:mastery.currentWorld)
                board=boardEngine.board
                clearTransientHighlights()
                if let cap=DiscoveryCaptionCatalog.caption(forKey:"edge_no_pieces") {
                    presentCaption(cap)
                }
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
                && (mastery.evidenceCounts[.queenCombined] ?? 0) >= 1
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
        mastery.currentWorld=next
        boardEngine.load(world:next)
        board=boardEngine.board
        chaosTracker.reset()
        clearTransientHighlights()
        actionPill = next == .w5 ? .advanceFullBoard : nil
        let invitation=DiscoveryCaptionCatalog.worldInvitation(for:next)
        presentCaption(invitation)
        restraint.markCaptionEmitted(at:timestamp)
        persistMastery()
    }

    private func presentCaption(_ caption:DiscoveryCaption) {
        guard DiscoveryCopyGuard.isValid(caption.text) else {return}
        activeCaption=caption
        onCaptionSpoken?(caption)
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
        guard let store else {return}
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
        let profileId=profileIDProvider()
        let tomorrow=timestamp.addingTimeInterval(86_400)
        let moment=YesterdayMoment(
            id:"discovery-\(Int(timestamp.timeIntervalSince1970))-\(move.uci)",
            sourceGameId:"discovery-\(mastery.currentWorld.rawValue)",
            moveNumber:max(1,(boardEngine.history.count + 1) / 2),
            side:move.color,
            fenBefore:fenBefore,
            playedSan:move.san,
            bestSan:move.san,
            bestUci:move.uci,
            wdlLoss:0.25,
            scheduledFor:tomorrow
        )
        try? store.saveYesterdayMoment(moment,profileId:profileId)
    }
}
