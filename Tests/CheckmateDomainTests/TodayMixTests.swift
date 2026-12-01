import XCTest
import CheckmateDomain
/// Today's Mix (L-29) is a short optional set: a few puzzles due for review, then new ones from lessons the learner has
/// explored. It keeps no daily record, so a missed day costs nothing, and its words never scold.
final class TodayMixTests:XCTestCase {
    private var calendar:Calendar {var c=Calendar(identifier:.gregorian);c.timeZone=TimeZone(identifier:"UTC")!;return c}
    private func day(_ n:Int)->Date {calendar.date(from:DateComponents(year:2026,month:3,day:n,hour:10))!}
    private func missed(on n:Int)->PuzzleProgress {var p=PuzzleProgress();p.record(correct:false,at:day(n),calendar:calendar);return p}
    private func solved(on n:Int)->PuzzleProgress {var p=PuzzleProgress();p.record(correct:true,at:day(n),calendar:calendar);return p}
    func testDueReviewsComeFirstThenNewPuzzlesFromExploredLessons()throws {
        let puzzles=try CourseLibrary().puzzles
        var progress=["course:intro:1":missed(on:1),"course:intro:2":missed(on:1),"course:board:1":missed(on:1),"course:board:2":missed(on:1),"course:pawn:1":solved(on:4)]
        let mix=TodayMix.compose(puzzles,progress:progress,explored:["fork"],at:day(5))
        XCTAssertEqual(mix,["course:intro:1","course:intro:2","course:board:1","course:fork:1","course:fork:2"],"three reviews, then new puzzles from an explored lesson first")
        XCTAssertEqual(TodayMix.compose(puzzles,progress:progress,explored:[],at:day(1)),["course:pawn:2","course:pawn-duel:1","course:pawn-duel:2","course:rook:1","course:rook:2"],"nothing is due on the day it was missed")
        progress=Dictionary(uniqueKeysWithValues:puzzles.map{($0.id,solved(on:1))})
        XCTAssertEqual(TodayMix.compose(puzzles,progress:progress,explored:[],at:day(2)),[],"everything solved and nothing due: no mix")
        XCTAssertEqual(TodayMix.compose(puzzles,progress:progress,explored:[],at:day(4)).count,TodayMix.size,"with nothing new, more reviews fill the mix, never past its size")
    }
    private func card(_ ref:UnifiedProgressRef,due n:Int)->FSRSCard {FSRSCard(id:ref.cardID,profileId:"p",sourceType:ref.sourceType,sourceRef:ref.sourceRef,dueAt:day(n))}
    private func moment(scheduled n:Int)->YesterdayMoment {
        YesterdayMoment(id:"g#2w",sourceGameId:"g",moveNumber:2,side:"w",fenBefore:"rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2",playedSan:"Nf3",bestSan:"Bc4",bestUci:"f1c4",wdlLoss:0.2,scheduledFor:calendar.date(from:DateComponents(year:2026,month:3,day:n,hour:6))!)
    }
    /// The unified queue: yesterday's moment, then mistakes, then lesson check-ins, then tactics, ten at most.
    func testTheUnifiedQueueOrdersTheMomentMistakesLessonsThenTactics()throws {
        let puzzles=try CourseLibrary().puzzles
        let mistake=FSRSCard(id:"errorCard:err1",profileId:"p",sourceType:.errorCard,sourceRef:"err1",dueAt:day(3))
        let cards=[
            card(.polgarPuzzle(307),due:2),card(.lesson("fork"),due:4),mistake,card(.coursePuzzle("course:intro:1"),due:1),
            card(.polgarPuzzle(400),due:9),card(.miniGame(kind:"pawn-duel",level:"1"),due:1),
            FSRSCard(id:"openingNode:op1",profileId:"p",sourceType:.openingNode,sourceRef:"op1",dueAt:day(1)),
        ]
        let progress=["course:intro:1":missed(on:1)]
        let queue=TodayMix.unifiedQueue(moment:moment(scheduled:5),cards:cards,puzzles:puzzles,progress:progress,explored:["fork"],at:day(5))
        XCTAssertEqual(Array(queue.prefix(5)),[.yesterdaysMoment(moment(scheduled:5)),.mistake(mistake),.lessonCheckIn("fork"),.coursePuzzle("course:intro:1"),.polgarPuzzle(307)],"the most overdue tactic first")
        XCTAssertEqual(queue.count,9,"five above, then the four new puzzles the mix picks that are not already queued")
        XCTAssertEqual(Set(queue.map(\.id)).count,queue.count,"a puzzle due as a card and as a ladder review appears once")
        XCTAssertFalse(queue.contains(.polgarPuzzle(400)),"not due yet")
        XCTAssertFalse(queue.contains {$0.id.hasPrefix("openingNode:") || $0.id.contains("minigame:")},"opening lines and mini-game tallies keep their own screens")
        XCTAssertEqual(Array(queue.dropFirst(5)),TodayMix.compose(puzzles,progress:progress,explored:["fork"],at:day(5)).filter {$0 != "course:intro:1"}.map {.coursePuzzle($0)})
        let crowded=(1...20).map {card(.polgarPuzzle($0),due:1)}+[mistake]
        let full=TodayMix.unifiedQueue(moment:moment(scheduled:5),cards:crowded,puzzles:puzzles,progress:progress,explored:[],at:day(5))
        XCTAssertEqual(full.count,TodayMix.unifiedSize,"never more than ten")
        XCTAssertEqual(Array(full.prefix(2)),[.yesterdaysMoment(moment(scheduled:5)),.mistake(mistake)])
    }
    func testTheMomentIsOfferedOnlyTheMorningAfterAndUntilSolved()throws {
        let puzzles=try CourseLibrary().puzzles,all=Dictionary(uniqueKeysWithValues:puzzles.map{($0.id,solved(on:4))})
        XCTAssertEqual(TodayMix.unifiedQueue(moment:moment(scheduled:5),cards:[],puzzles:puzzles,progress:all,explored:[],at:day(5)),[.yesterdaysMoment(moment(scheduled:5))])
        XCTAssertEqual(TodayMix.unifiedQueue(moment:moment(scheduled:6),cards:[],puzzles:puzzles,progress:all,explored:[],at:day(5)),[],"not before its morning")
        XCTAssertEqual(TodayMix.unifiedQueue(moment:moment(scheduled:3),cards:[],puzzles:puzzles,progress:all,explored:[],at:day(5)),[],"only the day after the game")
        var solved=moment(scheduled:5);solved.solvedAt=day(5)
        XCTAssertEqual(TodayMix.unifiedQueue(moment:solved,cards:[],puzzles:puzzles,progress:all,explored:[],at:day(5)),[])
        XCTAssertEqual(TodayMix.unifiedQueue(moment:nil,cards:[],puzzles:puzzles,progress:all,explored:[],at:day(2)),[],"nothing due and nothing new: an empty queue")
    }
    /// The learners are children: the mix's words invite and never count days or warn about losing anything.
    func testTheWordsNeverScold(){
        let words=[TodayMix.title,TodayMix.detail,TodayMix.finished].joined(separator:" ").lowercased()
        for scold in ["streak","miss","lose","lost","behind","late","overdue","every day","don’t forget","don't forget","yesterday"] {XCTAssertFalse(words.contains(scold),scold)}
        XCTAssertEqual(TodayMix.title,"Today’s Mix")
    }
}
