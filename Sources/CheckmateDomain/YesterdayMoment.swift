import CheckmateAssets
import Foundation

/// Yesterday's Moment: the single move of a finished game where the learner gave up the most, brought back the next
/// morning as one position to solve. Solving it cleanly makes it a position the learner owns (`FSRSScheduler`).
public struct YesterdayMoment:Identifiable,Codable,Equatable,Sendable {
    public var id:String
    public var sourceGameId:String
    /// The full move number of the learner's move ("Move 14").
    public var moveNumber:Int
    /// The learner's side, `w` or `b`: the side to move in `fenBefore`.
    public var side:String
    /// The position before the learner's move: the puzzle to solve.
    public var fenBefore:String
    public var playedSan:String
    public var bestSan:String
    public var bestUci:String
    /// What the played move gave up, as a 0…1 loss of expected score.
    public var wdlLoss:Double
    /// The morning after the game, when the moment is first offered.
    public var scheduledFor:Date
    public var solvedAt:Date?

    public init(id:String,sourceGameId:String,moveNumber:Int,side:String,fenBefore:String,playedSan:String,bestSan:String,bestUci:String,wdlLoss:Double,scheduledFor:Date,solvedAt:Date?=nil) {
        self.id=id
        self.sourceGameId=sourceGameId
        self.moveNumber=moveNumber
        self.side=side
        self.fenBefore=fenBefore
        self.playedSan=playedSan
        self.bestSan=bestSan
        self.bestUci=bestUci
        self.wdlLoss=wdlLoss
        self.scheduledFor=scheduledFor
        self.solvedAt=solvedAt
    }

    /// The smallest loss of expected score worth bringing back: a smaller slip is not a moment.
    public static let minimumSwing:Double=0.08
    /// The hour of the morning after the game at which the moment is first offered.
    public static let morningHour=6
    /// How long after `scheduledFor` the moment is still offered: the copy says "yesterday", so it is offered for one day.
    public static let offeredFor:TimeInterval=24*3600

    /// One moment per game and move, so finding the same game's moment again never makes a second one.
    public static func identifier(sourceGameId:String,moveNumber:Int,side:String)->String {
        "\(sourceGameId)#\(moveNumber)\(side)" // not localized: identifier
    }

    /// The morning after `date`: `morningHour` on the next calendar day.
    public static func nextMorning(after date:Date,calendar:Calendar = .current)->Date {
        let tomorrow=calendar.date(byAdding:.day,value:1,to:calendar.startOfDay(for:date)) ?? date.addingTimeInterval(86_400)
        return calendar.date(bySettingHour:morningHour,minute:0,second:0,of:tomorrow) ?? tomorrow
    }

    /// The invitation shown with the moment.
    public var prompt:String {
        String(localized:"Move \(moveNumber), yesterday. Find what you missed.",bundle:.checkmate,comment:"Yesterday's Moment: the move number of the learner's costliest move in yesterday's game")
    }

    public var isSolved:Bool {solvedAt != nil}

    /// Offered at `now`: not solved, its morning has come, and it is still the day after the game.
    public func isOffered(at now:Date)->Bool {
        solvedAt == nil && scheduledFor <= now && now < scheduledFor.addingTimeInterval(Self.offeredFor)
    }

    /// Whether `uci` is the move the learner missed.
    public func isSolution(_ uci:String)->Bool {uci == bestUci}

    /// The moment's review card in the unified FSRS queue.
    public var progressRef:UnifiedProgressRef {.moment(id)}

    /// The moment's card after a solve at `now`. A clean solve (first try, no hint) is rated easy, which makes the
    /// position one the learner owns; a solve after a miss or a hint is rated good, so it returns before it is owned.
    public func solvedCard(existing:FSRSCard?,profileId:String,firstTry:Bool,hintsUsed:Int,at now:Date)->FSRSCard {
        let ref=progressRef
        let card=existing ?? FSRSCard(id:ref.cardID,profileId:profileId,sourceType:ref.sourceType,sourceRef:ref.sourceRef,dueAt:now)
        return FSRSScheduler.review(card,rating:firstTry && hintsUsed == 0 ? .easy : .good,at:now)
    }
}
