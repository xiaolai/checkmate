import CheckmateAssets
import Foundation

/// Pure-Swift FSRS-5 spaced-repetition scheduler (F-14, G-ALGO-02).
/// Zero streaks, zero punitive resets, and gentle anti-anxiety overdue capping: 10 reviews a day by default, never more
/// than 15 whatever a profile asks for.
public enum FSRSScheduler {
    /// Default FSRS-5 parameters (19 weights).
    public static let defaultWeights:[Double]=[
        0.40255, 1.18385, 3.173, 15.69105,
        7.1949, 0.5345, 1.4604, 0.0046,
        1.54575, 0.1192, 1.01925, 1.9395,
        0.11, 0.29605, 2.2698, 0.2315,
        2.9898, 0.51655, 0.6621
    ]

    public static let defaultDesiredRetention:Double=0.90
    /// The hard ceiling on one day's reviews, whatever cap a caller passes.
    public static let maximumDailyReviewCap:Int=15
    /// The day's reviews when the caller names no cap: one unified queue of at most 10 items.
    public static let defaultDailyReviewCap:Int=10
    /// The stability, in days, from which a reviewed card counts as a position the learner owns: about a week before
    /// recall is expected to drop to the desired retention.
    public static let ownedStabilityDays:Double=7.0
    private static let decay:Double = -0.5
    private static let factor:Double=19.0 / 81.0

    /// Retrievability R(t, S) in [0, 1] after `elapsedDays` with stability `S`.
    public static func retrievability(elapsedDays:Double,stability:Double)->Double {
        guard stability > 0 else {return 0}
        let t=max(0,elapsedDays)
        return pow(1.0 + factor * (t / stability),decay)
    }

    /// Optimal interval in days to hit `desiredRetention` given stability `S`.
    public static func nextInterval(stability:Double,desiredRetention:Double=defaultDesiredRetention)->Double {
        let r=max(0.70,min(0.98,desiredRetention))
        let raw=(stability / factor) * (pow(r,1.0 / decay) - 1.0)
        return max(1.0,min(36500.0,raw.rounded()))
    }

    /// Infers a clean FSRS rating from puzzle performance without forcing the learner to self-grade.
    public static func inferredRating(solvedFirstTry:Bool,hintsUsed:Int,elapsedMs:Int,targetMs:Int=15_000)->FSRSRating {
        if !solvedFirstTry || hintsUsed >= 2 {return .again}
        if hintsUsed == 1 || Double(elapsedMs) > Double(targetMs) * 2.5 {return .hard}
        if Double(elapsedMs) <= Double(targetMs) * 0.60 {return .easy}
        return .good
    }

    /// Schedules the next review state for `card` using FSRS-5 math.
    public static func review(
        _ card:FSRSCard,
        rating:FSRSRating,
        elapsedMs:Int?=nil,
        at now:Date=Date(),
        desiredRetention:Double=defaultDesiredRetention,
        weights:[Double]=defaultWeights
    )->FSRSCard {
        let w = weights.count >= 19 ? weights : defaultWeights
        var next=card
        let elapsed:Double
        if let last=card.lastReviewAt {
            elapsed=max(0,now.timeIntervalSince(last) / 86_400.0)
        } else {
            elapsed=0
        }
        next.elapsedDays=elapsed
        next.lastReviewAt=now
        next.reps += 1
        if let ms=elapsedMs {
            if next.averageTimeMs <= 0 {
                next.averageTimeMs=ms
            } else {
                next.averageTimeMs=Int((Double(next.averageTimeMs) * 0.7 + Double(ms) * 0.3).rounded())
            }
        }

        let g=Double(rating.rawValue)

        func clampDifficulty(_ d:Double)->Double {max(1.0,min(10.0,d))}
        func initStability(_ r:FSRSRating)->Double {max(0.1,w[r.rawValue - 1])}
        func initDifficulty(_ r:FSRSRating)->Double {
            clampDifficulty(w[4] - exp(w[5] * Double(r.rawValue - 1)) + 1.0)
        }
        func nextDifficulty(_ d:Double,_ r:FSRSRating)->Double {
            let delta = -w[6] * (Double(r.rawValue) - 3.0)
            let damped = d + delta * ((10.0 - d) / 9.0)
            let meanReverted = w[7] * initDifficulty(.easy) + (1.0 - w[7]) * damped
            return clampDifficulty(meanReverted)
        }
        func recallStability(d:Double,s:Double,r:Double,rating:FSRSRating)->Double {
            let hardPenalty = rating == .hard ? w[15] : 1.0
            let easyBonus = rating == .easy ? w[16] : 1.0
            let growth = exp(w[8]) * (11.0 - d) * pow(s,-w[9]) * (exp(w[10] * (1.0 - r)) - 1.0) * hardPenalty * easyBonus
            return max(0.1,s * (1.0 + growth))
        }
        func forgetStability(d:Double,s:Double,r:Double)->Double {
            let sNew = w[11] * pow(d,-w[12]) * (pow(s + 1.0,w[13]) - 1.0) * exp(w[14] * (1.0 - r))
            return max(0.1,min(s,sNew))
        }
        func shortTermStability(s:Double,rating:FSRSRating)->Double {
            max(0.1,s * exp(w[17] * (Double(rating.rawValue) - 3.0 + w[18])))
        }

        if card.state == .new || card.stability <= 0 {
            next.difficulty=initDifficulty(rating)
            next.stability=initStability(rating)
            switch rating {
            case .again:
                next.lapses += 1
                next.state = .learning
                next.scheduledDays=0
                next.dueAt=now.addingTimeInterval(600) // 10 minutes
            case .hard:
                next.state = .learning
                next.scheduledDays=0.5
                next.dueAt=now.addingTimeInterval(12 * 3600)
            case .good:
                let ivl=nextInterval(stability:next.stability,desiredRetention:desiredRetention)
                next.state = .review
                next.scheduledDays=ivl
                next.dueAt=now.addingTimeInterval(ivl * 86_400.0)
            case .easy:
                let ivl=max(4.0,nextInterval(stability:next.stability,desiredRetention:desiredRetention))
                next.state = .review
                next.scheduledDays=ivl
                next.dueAt=now.addingTimeInterval(ivl * 86_400.0)
            }
            return next
        }

        let r=retrievability(elapsedDays:elapsed,stability:card.stability)
        next.difficulty=nextDifficulty(card.difficulty,rating)

        if elapsed < 1.0 && (card.state == .learning || card.state == .relearning) {
            next.stability=shortTermStability(s:card.stability,rating:rating)
        } else if rating == .again {
            next.lapses += 1
            next.stability=forgetStability(d:next.difficulty,s:card.stability,r:r)
        } else {
            next.stability=recallStability(d:next.difficulty,s:card.stability,r:r,rating:rating)
        }

        if rating == .again {
            next.state = .relearning
            next.scheduledDays=0
            next.dueAt=now.addingTimeInterval(600) // 10 min retry
        } else {
            let rawInterval=nextInterval(stability:next.stability,desiredRetention:desiredRetention)
            let interval:Double
            if rating == .hard {
                interval=max(1.0,min(rawInterval,max(1.0,card.scheduledDays * 1.2).rounded()))
            } else if rating == .good {
                interval=max(card.scheduledDays >= 1 ? card.scheduledDays + 1 : 1,rawInterval)
            } else {
                interval=max(card.scheduledDays + 2,rawInterval)
            }
            next.state = .review
            next.scheduledDays=interval
            next.dueAt=now.addingTimeInterval(interval * 86_400.0)
        }
        _ = g
        return next
    }

    /// Whether `card` is a position the learner owns: in review (not new, learning or relearning), reviewed at least once,
    /// and stable for at least `ownedStabilityDays`.
    public static func isPositionOwned(_ card:FSRSCard)->Bool {
        card.state == .review && card.reps >= 1 && card.stability >= ownedStabilityDays
    }

    /// How many of `cards` are positions the learner owns. Cards that stand for a whole lesson or a mini-game tally
    /// (`UnifiedProgressRef.isPosition`) are progress, not positions, so they never count.
    public static func ownedPositionsCount(in cards:[FSRSCard])->Int {
        cards.filter {card in isPositionOwned(card) && (UnifiedProgressRef(card:card)?.isPosition ?? true)}.count
    }

    /// Anti-anxiety daily reconciliation (G-ALGO-02):
    /// Even after a 30+ day absence, caps due reviews at `dailyCap` gentle items (10 unless the caller asks otherwise,
    /// never more than `maximumDailyReviewCap`), prioritizing personal error cards and lowest retrievability first, with
    /// zero progress wipe and zero streak penalties.
    public static func dueQueue(from cards:[FSRSCard],asOf now:Date=Date(),dailyCap:Int=defaultDailyReviewCap)->[FSRSCard] {
        let cap=max(1,min(maximumDailyReviewCap,dailyCap))
        let due=cards.filter {$0.dueAt <= now}
        let ordered=due.sorted {lhs,rhs in
            // Personal error cards always get gentle top priority alongside overdue drills.
            let lErr = lhs.sourceType == .errorCard
            let rErr = rhs.sourceType == .errorCard
            if lErr != rErr {return lErr}
            let lr=retrievability(elapsedDays:max(0,now.timeIntervalSince(lhs.lastReviewAt ?? lhs.dueAt) / 86_400.0),stability:max(0.1,lhs.stability))
            let rr=retrievability(elapsedDays:max(0,now.timeIntervalSince(rhs.lastReviewAt ?? rhs.dueAt) / 86_400.0),stability:max(0.1,rhs.stability))
            if abs(lr - rr) > 0.001 {return lr < rr}
            return lhs.dueAt < rhs.dueAt
        }
        return Array(ordered.prefix(cap))
    }
}
