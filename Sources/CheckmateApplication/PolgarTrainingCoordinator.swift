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

    public private(set) var repository:PolgarRepository?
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
    /// The last training failure the learner should know about, from the coordinator or any session; nil when none.
    @Published public private(set) var lastError:String?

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
        var failures:[String]=[]
        let profile:LearnerProfile
        do {
            profile=try store.activeProfile()
        } catch {
            NativeLog.storage.error("Active learner profile failed to load; using the default: \(String(describing:error))")
            profile=LearnerProfile.defaultAdult()
            failures.append(userFacingMessage(error,fallback:String(localized:"Your learner profile could not be loaded, so training uses the default profile for now.",bundle:.checkmate)))
        }
        self.activeProfile=profile
        self.refutationEngine=RefutationEngine(engine:engine,fairness:fairness)
        do {
            self.microDrills=try MicroDrillSession(store:store,profileId:profile.id)
        } catch {
            NativeLog.course.error("Discovery islands failed to load: \(String(describing:error))")
            self.microDrills=nil
            failures.append(userFacingMessage(error,fallback:String(localized:"The discovery islands could not be loaded.",bundle:.checkmate)))
        }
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
        // A session's failure becomes the coordinator's, so one banner shows whichever happened last.
        let sessionFailures:[AnyPublisher<String?,Never>]=[microDrills?.$lastError.eraseToAnyPublisher(),miniatureGuess.$lastError.eraseToAnyPublisher(),endgameLab.$lastError.eraseToAnyPublisher(),openingSRS.$lastError.eraseToAnyPublisher()].compactMap {$0}
        for publisher in sessionFailures {
            publisher.compactMap {$0}.sink {[weak self] message in self?.lastError=message}.store(in:&observations)
        }

        refreshSummary()
        if let failure=failures.last {lastError=failure}
    }

    /// Dismisses the shown failure, here and in the session it came from.
    public func clearError() {
        lastError=nil
        microDrills?.clearError()
        miniatureGuess.clearError()
        endgameLab.clearError()
        openingSRS.clearError()
    }

    /// Runs a learner's action; a failure is logged and shown in `lastError` instead of being dropped.
    /// Returns whether the action succeeded.
    @discardableResult
    public func perform(_ action:() throws -> Void)->Bool {
        do {
            try action()
            return true
        } catch {
            NativeLog.course.error("Training action failed: \(String(describing:error))")
            lastError=userFacingMessage(error,fallback:String(localized:"That could not be done. Nothing was changed.",bundle:.checkmate))
            return false
        }
    }

    public func reloadRepository(_ newRepository:PolgarRepository?) {
        repository=newRepository
        polgarDrill.setRepository(newRepository)
        miniatureGuess.setRepository(newRepository)
        endgameLab.setRepository(newRepository)
        errorCabinet.setRepository(newRepository)
        refreshSummary()
        objectWillChange.send()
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
        let allCards=read(.reviewCards,fallback:[]) {try store.allFSRSCards(profileId:activeProfile.id)}
        dueFSRSCards=FSRSScheduler.dueQueue(from:allCards,asOf:now,dailyCap:activeProfile.preferences.dailyReviewCap)
        errorCards=read(.errorCards,fallback:[]) {try store.errorCards(profileId:activeProfile.id)}
        diagnostics=read(.diagnostics,fallback:LearnerDiagnosticsSnapshot()) {try store.diagnostics(profileId:activeProfile.id)}

        let stage0Earned=microDrills?.totalStarsEarned ?? 0
        let stage0Total=microDrills?.totalStarsPossible ?? 288
        let polgarSolved=allCards.filter {$0.sourceType == .polgar && $0.reps > 0}.count
        let games=read(.sparringGames,fallback:[]) {try store.sparringGames(profileId:activeProfile.id)}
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

    /// What the summary reads from the learner store; the name goes into the log when a read fails.
    private enum SummaryRead:String {case reviewCards,errorCards,diagnostics,sparringGames}

    /// One summary read: a failure is logged and shown, and the summary goes on with `fallback` for that part.
    private func read<Value>(_ what:SummaryRead,fallback:Value,_ load:() throws -> Value)->Value {
        do {
            return try load()
        } catch {
            NativeLog.storage.error("Training summary read \(what.rawValue, privacy:.public) failed: \(String(describing:error))")
            lastError=userFacingMessage(error,fallback:String(localized:"Some of your training progress could not be loaded.",bundle:.checkmate))
            return fallback
        }
    }
}
