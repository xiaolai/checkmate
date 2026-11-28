import CheckmateAssets
import CheckmateDomain
import CheckmateSupport
import Combine
import Foundation

/// Active-time Woodpecker cycle tracker (F-13, G-ALGO-01).
/// Strictly pauses timing during window blur, app hide, or manual pause so every round's
/// median solve time and speedup ratio reflect true active thinking time (< 50 ms accuracy).
@MainActor public final class WoodpeckerTracker:ObservableObject {
    private let store:LearnerStore?
    private let clock:()->TimeInterval

    @Published public private(set) var activeCycle:WoodpeckerCycle?
    @Published public private(set) var activeRound:WoodpeckerRoundRecord?
    @Published public private(set) var currentIndex:Int=0
    @Published public private(set) var isPaused:Bool=false
    @Published public private(set) var roundAttempts:[WoodpeckerAttempt]=[]

    private var roundAccumulatedSec:TimeInterval=0
    private var puzzleAccumulatedSec:TimeInterval=0
    private var resumeTimestamp:TimeInterval?

    public init(store:LearnerStore?=nil,clock:@escaping ()->TimeInterval={ProcessInfo.processInfo.systemUptime}) {
        self.store=store
        self.clock=clock
    }

    public var currentPuzzleID:Int? {
        guard let cycle=activeCycle,cycle.puzzleIds.indices.contains(currentIndex) else {return nil}
        return cycle.puzzleIds[currentIndex]
    }

    public func startNewCycle(profileId:String,packId:String,title:String,puzzleIds:[Int],targetSeconds:Int=5)throws -> WoodpeckerCycle {
        guard !puzzleIds.isEmpty else {
            throw CheckmateError.invalid(String(localized:"A Woodpecker cycle requires at least one puzzle.",bundle:.checkmate))
        }
        let cycleId=UUID().uuidString
        let round1=WoodpeckerRoundRecord(id:UUID().uuidString,cycleId:cycleId,roundNumber:1,startedAt:Date(),completedAt:nil,activeMs:0,solvedFirstTry:0,totalCount:puzzleIds.count,medianMs:0)
        let cycle=WoodpeckerCycle(id:cycleId,profileId:profileId,packId:packId,title:title,puzzleIds:puzzleIds,targetSecondsPerPuzzle:targetSeconds,createdAt:Date(),completedAt:nil,rounds:[round1])
        try store?.saveWoodpeckerCycle(cycle)
        activate(cycle:cycle,round:round1,attempts:[])
        return cycle
    }

    public func startNextRound(for cycle:WoodpeckerCycle)throws -> WoodpeckerRoundRecord {
        let nextNum=(cycle.rounds.map(\.roundNumber).max() ?? 0) + 1
        let round=WoodpeckerRoundRecord(id:UUID().uuidString,cycleId:cycle.id,roundNumber:nextNum,startedAt:Date(),completedAt:nil,activeMs:0,solvedFirstTry:0,totalCount:cycle.puzzleIds.count,medianMs:0)
        var updated=cycle
        updated.rounds.append(round)
        try store?.saveWoodpeckerCycle(updated)
        activate(cycle:updated,round:round,attempts:[])
        return round
    }

    public func resume(cycle:WoodpeckerCycle)throws {
        if let openRound=cycle.rounds.last(where:{$0.completedAt == nil}) {
            let attempts=(try store?.woodpeckerAttempts(roundId:openRound.id)) ?? []
            activate(cycle:cycle,round:openRound,attempts:attempts)
        } else {
            _ = try startNextRound(for:cycle)
        }
    }

    private func activate(cycle:WoodpeckerCycle,round:WoodpeckerRoundRecord,attempts:[WoodpeckerAttempt]) {
        activeCycle=cycle
        activeRound=round
        roundAttempts=attempts
        let completedIds=Set(attempts.map(\.puzzleId))
        currentIndex=cycle.puzzleIds.firstIndex(where:{!completedIds.contains($0)}) ?? 0
        roundAccumulatedSec=Double(round.activeMs) / 1000.0
        puzzleAccumulatedSec=0
        isPaused=false
        resumeTimestamp=clock()
    }

    /// Pauses active timing immediately (called on window resignation, app hide, or user pause).
    public func pause() {
        guard !isPaused else {return}
        flushActiveClock()
        isPaused=true
        resumeTimestamp=nil
    }

    /// Resumes active timing (called on window focus / return).
    public func resumeTimer() {
        guard isPaused,activeRound != nil else {return}
        isPaused=false
        resumeTimestamp=clock()
    }

    /// Current active elapsed time for the active puzzle in milliseconds (strictly excluding pauses).
    public func currentPuzzleActiveMs()->Int {
        var sec=puzzleAccumulatedSec
        if !isPaused,let start=resumeTimestamp {
            sec += max(0,clock() - start)
        }
        return Int((sec * 1000.0).rounded())
    }

    /// Current active elapsed time for the entire round in milliseconds (strictly excluding pauses).
    public func currentRoundActiveMs()->Int {
        var sec=roundAccumulatedSec
        if !isPaused,let start=resumeTimestamp {
            sec += max(0,clock() - start)
        }
        return Int((sec * 1000.0).rounded())
    }

    /// Records the completion of the current puzzle and advances to the next puzzle (or finalizes the round).
    @discardableResult
    public func recordSolve(firstTry:Bool,hintsUsed:Int)throws -> (attempt:WoodpeckerAttempt,roundCompleted:Bool)? {
        guard var cycle=activeCycle,var round=activeRound,let puzzleId=currentPuzzleID else {return nil}
        flushActiveClock()
        let elapsedMs=max(1,Int((puzzleAccumulatedSec * 1000.0).rounded()))
        let attempt=WoodpeckerAttempt(id:UUID().uuidString,roundId:round.id,puzzleId:puzzleId,elapsedMs:elapsedMs,firstTry:firstTry,hintsUsed:hintsUsed,completedAt:Date())
        roundAttempts.append(attempt)
        try store?.recordWoodpeckerAttempt(attempt)

        round.activeMs=Int((roundAccumulatedSec * 1000.0).rounded())
        round.solvedFirstTry=roundAttempts.filter(\.firstTry).count
        round.totalCount=cycle.puzzleIds.count
        round.medianMs=Self.median(roundAttempts.map(\.elapsedMs))

        puzzleAccumulatedSec=0
        let finished = roundAttempts.count >= cycle.puzzleIds.count
        if finished {
            round.completedAt=Date()
            isPaused=true
            resumeTimestamp=nil
        } else {
            currentIndex=min(cycle.puzzleIds.count - 1,currentIndex + 1)
            resumeTimestamp = isPaused ? nil : clock()
        }

        if let rIdx=cycle.rounds.firstIndex(where:{$0.id == round.id}) {
            cycle.rounds[rIdx]=round
        } else {
            cycle.rounds.append(round)
        }
        try store?.saveWoodpeckerRound(round)
        activeRound=round
        activeCycle=cycle
        return (attempt,finished)
    }

    private func flushActiveClock() {
        guard !isPaused,let start=resumeTimestamp else {return}
        let delta=max(0,clock() - start)
        roundAccumulatedSec += delta
        puzzleAccumulatedSec += delta
        resumeTimestamp=clock()
    }

    public static func median(_ values:[Int])->Int {
        guard !values.isEmpty else {return 0}
        let sorted=values.sorted()
        let mid=sorted.count / 2
        if sorted.count % 2 == 1 {return sorted[mid]}
        return (sorted[mid - 1] + sorted[mid]) / 2
    }
}
