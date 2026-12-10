import CheckmateAssets
import CheckmateDomain
import CheckmateRules
import CheckmateSupport
import Foundation

/// Polgar Personal Error Card Cabinet Pipeline (F-24, G-ALGO-03).
/// Automatically slices severe blunders (WDL loss >= 0.18) from reviewed games into `ErrorCard`s
/// persisted in `LearnerStore`, immediately scheduling them in the learner's FSRS-5 queue
/// and pairing their geometric motif tags with targeted Polgar 5334 remediation drills.
@MainActor public final class ErrorCabinetPipeline {
    private let store:LearnerStore
    private var repository:PolgarRepository?

    public init(store:LearnerStore,repository:PolgarRepository?=nil) {
        self.store=store
        self.repository=repository
    }

    public func setRepository(_ newRepository:PolgarRepository?) {
        repository=newRepository
    }

    /// Slices all severe blunders (`wdlLoss >= 0.18`) from `turningPoints` into personal Error Cards
    /// and inserts due FSRS-5 review cards into `learner_state.sqlite`.
    @discardableResult
    public func ingestSevereBlunders(
        profileId:String,
        sourceGameId:String,
        turningPoints:[WDLTurningPoint],
        at now:Date=Date()
    )throws -> [ErrorCard] {
        var created:[ErrorCard]=[]
        for tp in turningPoints where tp.isSevereBlunder {
            let cardId="err:\(sourceGameId):\(tp.moveIndex)"
            let errorCard=ErrorCard(
                id:cardId,
                profileId:profileId,
                sourceGameId:sourceGameId,
                fen:tp.fenBefore,
                sideToMove:tp.side,
                blunderUci:tp.playedUci,
                blunderSan:tp.playedSan,
                bestUci:tp.bestUci,
                bestSan:tp.bestSan,
                refutationUci:tp.refutationUci,
                wdlLoss:tp.wdlLoss,
                motifTags:tp.motifTags,
                maiaHumanProbability:tp.maiaPlayedProbability,
                createdAt:now,
                resolvedCount:0
            )
            try store.saveErrorCard(errorCard)

            // Immediately enqueue into FSRS-5 due queue (`dueAt = now`) so the learner drills it next!
            let fsrsId=FSRSCard.cardID(sourceType:.errorCard,sourceRef:errorCard.id)
            if try store.fsrsCard(profileId:profileId,cardId:fsrsId) == nil {
                let fsrs=FSRSCard(
                    id:fsrsId,
                    profileId:profileId,
                    sourceType:.errorCard,
                    sourceRef:errorCard.id,
                    state:.new,
                    stability:0,
                    difficulty:5.5,
                    elapsedDays:0,
                    scheduledDays:0,
                    reps:0,
                    lapses:0,
                    dueAt:now,
                    lastReviewAt:nil,
                    averageTimeMs:0
                )
                try store.saveFSRSCard(fsrs)
            }
            created.append(errorCard)
        }
        return created
    }

    /// Returns targeted Polgar 5334 reinforcement puzzles matched to an error motif tag.
    public func targetedRemediation(forMotif motif:String,limit:Int=10)throws -> [PolgarPuzzle] {
        guard let repository else {return []}
        switch motif {
        case "back_rank":
            return try repository.puzzles(chapter:.mateIn1,idRange:1...60,limit:limit)
        case "pin","skewer","removing_defender":
            return try repository.puzzles(chapter:.mateIn2,idRange:451...750,limit:limit)
        case "fork":
            return try repository.puzzles(chapter:.mateIn2,idRange:751...1050,limit:limit)
        case "hanging":
            return try repository.puzzles(chapter:.mateIn1,idRange:61...150,limit:limit)
        default:
            return try repository.puzzles(chapter:.mateIn2,idRange:307...450,limit:limit)
        }
    }
}
