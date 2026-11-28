import CheckmateAssets
import CheckmateDomain
import CheckmateRules
import CheckmateSupport
import Combine
import Foundation

/// Central coordinator uniting all Checkmate v2 Polgar training engines (Stages 0–5)
/// cleanly inside `CheckmateApplication` (zero concrete `CheckmateEngine` imports!).
@MainActor public final class PolgarTrainingCoordinator:ObservableObject {
    public enum ActiveTrack:String,CaseIterable,Sendable {
        case today
        case stage0Islands
        case polgar5334
        case miniatures600
        case endgameLab
        case openingSRS
        case sparring
        case errorCabinet
        case diagnostics
    }

    public let repository:PolgarRepository?
    public let store:LearnerStore
    public let refutationEngine:RefutationEngine
    public let microDrills:MicroDrillSession?
    public let polgarDrill:PolgarDrillSession
    public let miniatureGuess:MiniatureGuessSession
    public let endgameLab:EndgameLabSession
    public let openingSRS:OpeningSRSSession
    public let sparring:SparringSession
    public let wdlReview:WDLThreePointReview
    public let errorCabinet:ErrorCabinetPipeline

    @Published public var selectedTrack:ActiveTrack = .today
    @Published public private(set) var activeProfile:LearnerProfile
    @Published public private(set) var dueFSRSCards:[FSRSCard]=[]
    @Published public private(set) var errorCards:[ErrorCard]=[]
    @Published public private(set) var diagnostics:LearnerDiagnosticsSnapshot=LearnerDiagnosticsSnapshot()
    @Published public private(set) var ladderSummary:SkillLadderSummary=SkillLadderSummary()

    private var observations:Set<AnyCancellable>=[]

    public init(
        repository:PolgarRepository?,
        store:LearnerStore,
        engine:EngineService?,
        maia:MaiaService?,
        fairness:FairnessPolicy
    ) {
        self.repository=repository
        self.store=store
        let profile=(try? store.activeProfile()) ?? LearnerProfile.defaultAdult()
        self.activeProfile=profile
        self.refutationEngine=RefutationEngine(engine:engine,fairness:fairness)
        self.microDrills=try? MicroDrillSession(store:store,profileId:profile.id)
        self.polgarDrill=PolgarDrillSession(repository:repository,store:store,refutationEngine:refutationEngine,engine:engine,fairness:fairness,profileId:profile.id)
        self.miniatureGuess=MiniatureGuessSession(repository:repository)
        self.endgameLab=EndgameLabSession(repository:repository,engine:engine,fairness:fairness)
        self.openingSRS=OpeningSRSSession(store:store,engine:engine,fairness:fairness,profileId:profile.id)
        self.sparring=SparringSession(maia:maia,engine:engine,fairness:fairness,store:store,profileId:profile.id)
        self.wdlReview=WDLThreePointReview(engine:engine,maia:maia,fairness:fairness)
        self.errorCabinet=ErrorCabinetPipeline(store:store,repository:repository)

        if profile.mode == .kid {
            selectedTrack = .stage0Islands
        }
        microDrills?.objectWillChange.sink {[weak self] _ in self?.objectWillChange.send()}.store(in:&observations)
        polgarDrill.objectWillChange.sink {[weak self] _ in self?.objectWillChange.send()}.store(in:&observations)
        miniatureGuess.objectWillChange.sink {[weak self] _ in self?.objectWillChange.send()}.store(in:&observations)
        endgameLab.objectWillChange.sink {[weak self] _ in self?.objectWillChange.send()}.store(in:&observations)
        openingSRS.objectWillChange.sink {[weak self] _ in self?.objectWillChange.send()}.store(in:&observations)
        sparring.objectWillChange.sink {[weak self] _ in self?.objectWillChange.send()}.store(in:&observations)
        wdlReview.objectWillChange.sink {[weak self] _ in self?.objectWillChange.send()}.store(in:&observations)

        refreshSummary()
    }

    public func syncProfile(_ profile:LearnerProfile) {
        activeProfile=profile
        microDrills?.setProfile(id:profile.id)
        polgarDrill.setProfile(id:profile.id)
        openingSRS.setProfile(id:profile.id)
        sparring.setProfile(id:profile.id)
        polgarDrill.commitLineMode=profile.preferences.commitLineMode
        polgarDrill.blindfoldMode=profile.preferences.blindfoldCalculation
        if profile.mode == .kid {
            selectedTrack = .stage0Islands
        }
        refreshSummary()
    }

    /// Recomputes today's anti-anxiety FSRS due queue (<= 15), error cabinet, real diagnostics, and ladder summary.
    public func refreshSummary(asOf now:Date=Date()) {
        let allCards=(try? store.allFSRSCards(profileId:activeProfile.id)) ?? []
        dueFSRSCards=FSRSScheduler.dueQueue(from:allCards,asOf:now,dailyCap:activeProfile.preferences.dailyReviewCap)
        errorCards=(try? store.errorCards(profileId:activeProfile.id)) ?? []
        diagnostics=(try? store.diagnostics(profileId:activeProfile.id)) ?? LearnerDiagnosticsSnapshot()

        let stage0Earned=microDrills?.totalStarsEarned ?? 0
        let stage0Total=microDrills?.totalStarsPossible ?? 288
        let polgarSolved=allCards.filter {$0.sourceType == .polgar && $0.reps > 0}.count
        let games=(try? store.sparringGames(profileId:activeProfile.id)) ?? []
        let openErrors=errorCards.filter {$0.resolvedCount == 0}.count

        ladderSummary=SkillLadderSummary(
            currentStage:activeProfile.currentStage,
            stage0StarsEarned:stage0Earned,
            stage0StarsTotal:stage0Total,
            stage1GamesWon:0,
            stage2SolvedCount:polgarSolved,
            stage3SolvedCount:0,
            stage4MiniaturesSolved:0,
            stage5SparringGames:games.count,
            dueReviewCount:dueFSRSCards.count,
            errorCabinetOpenCount:openErrors
        )
    }
}
