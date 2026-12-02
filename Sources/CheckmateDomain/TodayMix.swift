import CheckmateAssets
import Foundation
/// Today's Mix (L-29): an optional short set of puzzles, composed when the learner asks for it. Nothing about it is
/// saved, so a day without it changes nothing, and its words invite rather than count days.
public enum TodayMix {
    /// The most puzzles in a mix, and the most of them that are reviews before new ones get a turn.
    public static let size=5,reviews=3
    public static var title:String {String(localized:"Today’s Mix",bundle:.checkmate,comment:"Button: an optional short set of puzzles")}
    public static var detail:String {String(localized:"A few puzzles to look at again and a few new ones. Play it whenever you like.",bundle:.checkmate)}
    public static var finished:String {String(localized:"That was today’s mix. Well played!",bundle:.checkmate,comment:"Heading at the end of Today’s Mix")}
    /// Up to `reviews` puzzles due at `now`, then puzzles never tried (those from `explored` lessons first), then more
    /// due ones if there is room; each group in library order. Empty when nothing is due or new.
    public static func compose(_ puzzles:[Puzzle],progress:[String:PuzzleProgress],explored:Set<String>,at now:Date)->[String] {
        let due=puzzles.filter{progress[$0.id]?.isDue(at:now)==true}.map(\.id),fresh=puzzles.filter{progress[$0.id]==nil}
        let new=(fresh.filter{explored.contains($0.lesson)}+fresh.filter{!explored.contains($0.lesson)}).map(\.id)
        return Array((Array(due.prefix(reviews))+new+due.dropFirst(reviews)).prefix(size))
    }
}

/// One item of the unified daily queue (`TodayMix.unifiedQueue`).
public enum TodayMixItem:Identifiable,Equatable {
    /// The costliest move of yesterday's game, offered the morning after.
    case yesterdaysMoment(YesterdayMoment)
    /// A due mistake card: a position from the learner's own games.
    case mistake(FSRSCard)
    /// A lesson whose check-in is due, by lesson identifier.
    case lessonCheckIn(String)
    /// A course puzzle, by library identifier.
    case coursePuzzle(String)
    /// A Polgar puzzle, by number.
    case polgarPuzzle(Int)

    /// The item's card identifier in the unified FSRS queue, so no item appears twice.
    public var id:String {
        switch self {
        case .yesterdaysMoment(let moment):return moment.progressRef.cardID
        case .mistake(let card):return card.id
        case .lessonCheckIn(let lesson):return UnifiedProgressRef.lesson(lesson).cardID
        case .coursePuzzle(let puzzle):return UnifiedProgressRef.coursePuzzle(puzzle).cardID
        case .polgarPuzzle(let number):return UnifiedProgressRef.polgarPuzzle(number).cardID
        }
    }
}

extension TodayMix {
    /// The most items in the unified queue: the same gentle daily cap as `FSRSScheduler.defaultDailyReviewCap`.
    public static let unifiedSize=FSRSScheduler.defaultDailyReviewCap

    /// The unified daily queue, at most `unifiedSize` items: yesterday's moment while it is offered, then due mistake
    /// cards, then due lesson check-ins, then tactics (due Polgar and course puzzle cards, then the puzzles `compose`
    /// picks). Within each group the scheduler's order holds (`FSRSScheduler.dueQueue`), and nothing appears twice.
    /// Opening lines, micro-drills and mini-game tallies keep their own screens and are not in the mix.
    public static func unifiedQueue(moment:YesterdayMoment?,cards:[FSRSCard],puzzles:[Puzzle],progress:[String:PuzzleProgress],explored:Set<String>,at now:Date)->[TodayMixItem] {
        var items:[TodayMixItem]=[]
        var seen=Set<String>()
        func add(_ item:TodayMixItem) {if items.count<unifiedSize,seen.insert(item.id).inserted {items.append(item)}}
        if let moment,moment.isOffered(at:now) {add(.yesterdaysMoment(moment))}
        func due(_ keep:(FSRSCard,UnifiedProgressRef?)->Bool)->[FSRSCard] {
            FSRSScheduler.dueQueue(from:cards.filter {keep($0,UnifiedProgressRef(card:$0))},asOf:now,dailyCap:unifiedSize)
        }
        for card in due({card,_ in card.sourceType == .errorCard}) {add(.mistake(card))}
        for card in due({_,ref in if case .lesson? = ref {return true};return false}) {
            if case .lesson(let lesson)? = UnifiedProgressRef(card:card) {add(.lessonCheckIn(lesson))}
        }
        for card in due({_,ref in switch ref {case .polgarPuzzle?,.coursePuzzle?:return true;default:return false}}) {
            switch UnifiedProgressRef(card:card) {
            case .polgarPuzzle(let number)?:add(.polgarPuzzle(number))
            case .coursePuzzle(let puzzle)?:add(.coursePuzzle(puzzle))
            default:break
            }
        }
        for puzzle in compose(puzzles,progress:progress,explored:explored,at:now) {add(.coursePuzzle(puzzle))}
        return items
    }
}
