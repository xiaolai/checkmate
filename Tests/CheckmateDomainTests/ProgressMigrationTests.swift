import XCTest
import CheckmateDomain
/// Edition 1 progress loads in edition 2 terms. The shipped tables name retired identifiers by digest only, so these
/// tests use stand-in retired names with tables built the same way.
final class ProgressMigrationTests:XCTestCase {
    private let lessons=[ProgressMigration.digest("retired-a"):"castling",ProgressMigration.digest("retired-b"):"castling",ProgressMigration.digest("retired-c"):"board"]
    private let games=[ProgressMigration.digest("retired-game"):"pawn-duel"]
    private func json(_ text:String)throws -> [String:JSONValue] {try JSONDecoder().decode([String:JSONValue].self,from:Data(text.utf8))}
    private func object(_ value:JSONValue?)->[String:JSONValue] {if case .object(let o)?=value{return o};return [:]}

    func testEditionOneCourseRenamesLessonsAndRestartsReplacedContent()throws {
        let raw=try json(#"{"course":{"lessonID":"retired-a","step":7,"segmentID":"retired-a:7","positions":{"pawn":"pawn:3"},"completed":["retired-a","retired-b","pawn","retired-c"],"answered":["pawn:2"]},"puzzles":{"course:pawn:1":{"solved":true,"review":false,"attempts":2}}}"#)
        let course=object(ProgressMigration.migrate(state:raw,lessons:lessons,games:games)["course"])
        XCTAssertEqual(course["lessonID"],.string("castling"))
        XCTAssertEqual(course["completed"],.array([.string("castling"),.string("pawn"),.string("board")]),"two retired lessons merged into one stay one completion, in order")
        XCTAssertEqual(course["step"],.integer(0));XCTAssertNil(course["segmentID"]);XCTAssertNil(course["positions"]);XCTAssertEqual(course["answered"],.array([]))
        XCTAssertEqual(course["edition"],.integer(Int64(ProgressMigration.courseEdition)))
        XCTAssertEqual(ProgressMigration.migrate(state:raw,lessons:lessons,games:games)["puzzles"],.object([:]),"every puzzle was replaced")
    }
    func testCurrentEditionIsUnchangedAndMigrationIsIdempotent()throws {
        let current=try json(#"{"course":{"lessonID":"pawn","step":3,"segmentID":"pawn:3","positions":{"pawn":"pawn:3"},"completed":["intro"],"answered":["pawn:1"],"edition":2},"puzzles":{"course:pawn:1":{"solved":true,"review":false,"attempts":1}}}"#)
        XCTAssertEqual(ProgressMigration.migrate(state:current,lessons:lessons,games:games),current)
        let old=try json(#"{"course":{"lessonID":"retired-c","step":4,"completed":["retired-c"],"answered":[]},"puzzles":{}}"#)
        let once=ProgressMigration.migrate(state:old,lessons:lessons,games:games)
        XCTAssertEqual(ProgressMigration.migrate(state:once,lessons:lessons,games:games),once)
    }
    func testRetiredMiniGameRestartsInItsRenamedGameKeepingTheOpponentChoice()throws {
        let raw=try json(#"{"miniGames":{"retired-game":{"computer":false,"kind":"retired-game"},"unknown-future-game":{"computer":true}}}"#)
        let games=object(ProgressMigration.migrate(state:raw,lessons:lessons,games:self.games)["miniGames"])
        XCTAssertNil(games["retired-game"])
        let restarted=try JSONDecoder().decode(MiniGameState.self,from:JSONEncoder().encode(games["pawn-duel"]!))
        XCTAssertEqual(restarted.kind,.pawnDuel);XCTAssertFalse(restarted.computer);XCTAssertEqual(restarted.board,MiniGameKind.pawnDuel.initialBoard)
        XCTAssertNotNil(games["unknown-future-game"],"a game this build does not know is left for the decoder, as before")
        // A game already saved under its new name wins over the retired copy.
        let both=try json(#"{"miniGames":{"retired-game":{"computer":false},"pawn-duel":{"marker":true}}}"#)
        XCTAssertEqual(object(ProgressMigration.migrate(state:both,lessons:lessons,games:self.games)["miniGames"])["pawn-duel"],.object(["marker":.bool(true)]))
    }
    func testTrainingRecordsFollowTheRenamedGame()throws {
        let raw=try json(#"{"version":1,"summaries":{"retired-game":{"attempts":0},"mate-in-one":{"attempts":0}},"creditedRuns":{"retired-game":"run-1"},"events":[{"kind":"retired-game","id":"e"}],"attempts":[{"entry":"retired-game","id":"a"}],"retryQueue":[{"entry":"mate-in-one","id":"r"}],"active":{"entry":"retired-game"}}"#)
        let training=object(ProgressMigration.migrate(training:.object(raw),games:games))
        XCTAssertEqual(Set(object(training["summaries"]).keys),["pawn-duel","mate-in-one"])
        XCTAssertEqual(object(training["creditedRuns"]),["pawn-duel":.string("run-1")])
        XCTAssertEqual(training["events"],.array([.object(["kind":.string("pawn-duel"),"id":.string("e")])]))
        XCTAssertEqual(training["attempts"],.array([.object(["entry":.string("pawn-duel"),"id":.string("a")])]))
        XCTAssertEqual(training["retryQueue"],.array([.object(["entry":.string("mate-in-one"),"id":.string("r")])]))
        XCTAssertEqual(object(training["active"])["entry"],.string("pawn-duel"))
    }
    /// The loader keeps fields it does not know and writes them back; a migrated state must not bring the dropped
    /// reading positions back that way.
    func testLoadedEditionOneStateWritesNoDroppedFields()throws {
        var state=ApplicationState();state.course.positions=["pawn":"pawn:3"];state.course.step=3
        var saved=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(state)) as? [String:Any])
        var course=saved["course"] as! [String:Any];course.removeValue(forKey:"edition");saved["course"]=course
        let loaded=try JSONDecoder().decode(ApplicationState.self,from:JSONSerialization.data(withJSONObject:saved))
        XCTAssertNil(loaded.course.positions);XCTAssertEqual(loaded.course.step,0);XCTAssertEqual(loaded.course.edition,ProgressMigration.courseEdition)
        XCTAssertTrue(loaded.unknownFields.isEmpty,"\(loaded.unknownFields)");XCTAssertTrue(loaded.unknownNestedFields.isEmpty,"\(loaded.unknownNestedFields)")
    }
    /// The tables were generated outside the app with the same function; this vector pins the two together.
    func testDigestMatchesTheTableGenerator() {
        XCTAssertEqual(ProgressMigration.digest("retired-a"),"1d4d5f500d51a121")
        XCTAssertEqual(ProgressMigration.digest("").count,16)
    }
    func testShippedTablesPointAtCurrentContent()throws {
        let library=try CourseLibrary(),ids=Set(library.lessons.map(\.id))
        XCTAssertEqual(ProgressMigration.lessons.count,25);XCTAssertEqual(ProgressMigration.miniGames.count,6)
        for (key,id) in ProgressMigration.lessons {XCTAssertTrue(key.range(of:"\\A[0-9a-f]{16}\\z",options:.regularExpression) != nil);XCTAssertTrue(ids.contains(id),id)}
        for (key,id) in ProgressMigration.miniGames {XCTAssertTrue(key.range(of:"\\A[0-9a-f]{16}\\z",options:.regularExpression) != nil);XCTAssertNotNil(MiniGameKind(rawValue:id),id)}
        // No current identifier is itself in a table, or migration would rename live progress.
        for id in ids.union(MiniGameKind.allCases.map(\.rawValue)) {XCTAssertNil(ProgressMigration.lessons[ProgressMigration.digest(id)],id);XCTAssertNil(ProgressMigration.miniGames[ProgressMigration.digest(id)],id)}
    }
}

/// The unified FSRS queue: every kind of earlier progress gets one card, losslessly and idempotently, and only stable
/// positions count as positions the learner owns.
final class UnifiedProgressMigrationTests:XCTestCase {
    private var calendar:Calendar {var c=Calendar(identifier:.gregorian);c.timeZone=TimeZone(identifier:"UTC")!;return c}
    private func day(_ n:Int)->Date {calendar.date(from:DateComponents(year:2026,month:3,day:n,hour:10))!}

    /// Course, puzzle ladder, mini-game, and Woodpecker progress of one learner.
    private func legacy()->LegacyProgress {
        var course=CourseProgress()
        course.completed=["intro","pawn"];course.practised=["pawn","rook"];course.unaided=["pawn"]
        course.exercises=["rook":ExerciseProgress(firstTry:false,hints:1),"knight":ExerciseProgress(firstTry:true,hints:0)]
        var owned=PuzzleProgress();owned.record(correct:true,at:day(1),calendar:calendar);owned.record(correct:true,at:day(4),calendar:calendar)
        var missed=PuzzleProgress();missed.record(correct:false,at:day(2),calendar:calendar)
        var record=MiniGameRecord();record.levels=["1":MiniGameTally(wins:3,draws:0,losses:1),"2":MiniGameTally()]
        let round=WoodpeckerRoundRecord(id:"r1",cycleId:"c1",roundNumber:1,startedAt:day(1))
        let cycle=WoodpeckerCycle(id:"c1",profileId:"p",packId:"pack",title:"Pack",puzzleIds:[307,308,309],targetSecondsPerPuzzle:5,createdAt:day(1),completedAt:nil,rounds:[round])
        let attempts=[
            WoodpeckerAttempt(id:"a1",roundId:"r1",puzzleId:307,elapsedMs:2_000,firstTry:true,hintsUsed:0,completedAt:day(1)),
            WoodpeckerAttempt(id:"a2",roundId:"r1",puzzleId:307,elapsedMs:1_500,firstTry:true,hintsUsed:0,completedAt:day(3)),
            WoodpeckerAttempt(id:"a3",roundId:"r1",puzzleId:308,elapsedMs:9_000,firstTry:false,hintsUsed:1,completedAt:day(2)),
        ]
        return LegacyProgress(course:course,puzzles:["course:pawn:1":owned,"course:pawn:2":missed],miniGameRecords:["pawn-duel":record],woodpeckerCycles:[cycle],woodpeckerAttempts:attempts)
    }

    func testEveryPieceOfProgressGetsOneCardAndASecondRunAddsNothing()throws {
        let progress=legacy(),now=day(5)
        let cards=ProgressMigration.unifiedCards(from:progress,existing:[],profileId:"p",at:now)
        XCTAssertEqual(Set(cards.map(\.id)),[
            "microDrill:lesson:intro","microDrill:lesson:pawn","microDrill:lesson:rook","microDrill:lesson:knight",
            "microDrill:puzzle:course:pawn:1","microDrill:puzzle:course:pawn:2","microDrill:minigame:pawn-duel@1",
            "polgar:307","polgar:308",
        ],"a mini-game level never played gets no card; a Woodpecker puzzle never attempted is not progress")
        XCTAssertEqual(cards.count,progress.references.count)
        XCTAssertEqual(ProgressMigration.unaccounted(progress,cards:cards),[])
        XCTAssertTrue(cards.allSatisfy {$0.profileId=="p"})
        XCTAssertEqual(ProgressMigration.unifiedCards(from:progress,existing:cards,profileId:"p",at:day(9)),[],"idempotent: a second run adds nothing")

        let byID=Dictionary(uniqueKeysWithValues:cards.map {($0.id,$0)})
        let ladder=try XCTUnwrap(byID["microDrill:puzzle:course:pawn:1"])
        XCTAssertEqual(ladder.state,.review);XCTAssertEqual(ladder.stability,7);XCTAssertEqual(ladder.reps,2);XCTAssertEqual(ladder.lapses,0)
        XCTAssertEqual(ladder.dueAt,progress.puzzles["course:pawn:1"]?.dueAt,"the ladder's own due day carries over")
        XCTAssertEqual(byID["microDrill:puzzle:course:pawn:2"]?.state,.learning)
        let game=try XCTUnwrap(byID["microDrill:minigame:pawn-duel@1"])
        XCTAssertEqual(game.reps,4);XCTAssertEqual(game.lapses,1)
        let woodpecker=try XCTUnwrap(byID["polgar:307"])
        XCTAssertEqual(woodpecker.reps,2);XCTAssertEqual(woodpecker.lastReviewAt,day(3),"attempts replay in time order")
        XCTAssertEqual(byID["polgar:308"]?.state,.learning)
        XCTAssertEqual(byID["microDrill:lesson:rook"]?.difficulty ?? 0,FSRSScheduler.review(FSRSCard(id:"x",profileId:"p",sourceType:.microDrill,sourceRef:"x"),rating:.hard,at:now).difficulty,accuracy:1e-9,"a lesson practised only with help is rated hard")

        XCTAssertEqual(FSRSScheduler.ownedPositionsCount(in:cards),2,"the box-3 puzzle and the fast Woodpecker puzzle; lessons and mini-games are not positions")
    }

    func testAnExistingCardKeepsItsHistory() {
        let kept=FSRSCard(id:"polgar:307",profileId:"p",sourceType:.polgar,sourceRef:"307",state:.relearning,stability:1.25,difficulty:7,reps:9,lapses:3,dueAt:day(6))
        let cards=ProgressMigration.unifiedCards(from:legacy(),existing:[kept],profileId:"p",at:day(5))
        XCTAssertFalse(cards.contains {$0.id=="polgar:307"},"a card drilled since keeps its own history")
        XCTAssertEqual(ProgressMigration.unaccounted(legacy(),cards:cards+[kept]),[])
        XCTAssertEqual(ProgressMigration.unaccounted(legacy(),cards:cards),["polgar:307"],"the audit names what has no card")
    }

    func testReferencesRoundTripThroughTheirCards() {
        let refs:[UnifiedProgressRef]=[.lesson("fork"),.coursePuzzle("course:fork:1"),.miniGame(kind:"pawn-duel",level:"2"),.polgarPuzzle(42),.moment("game#14w")]
        for ref in refs {
            let card=FSRSCard(id:ref.cardID,profileId:"p",sourceType:ref.sourceType,sourceRef:ref.sourceRef)
            XCTAssertEqual(UnifiedProgressRef(card:card),ref)
        }
        XCTAssertEqual(refs.map(\.isPosition),[false,true,false,true,true])
        XCTAssertNil(UnifiedProgressRef(sourceType:.errorCard,sourceRef:"err1"),"a cabinet error card keeps its own meaning")
        XCTAssertNil(UnifiedProgressRef(sourceType:.microDrill,sourceRef:"island1-01"),"a micro-drill keeps its own meaning")
        XCTAssertNil(UnifiedProgressRef(sourceType:.openingNode,sourceRef:"op1"))
        XCTAssertNil(UnifiedProgressRef(sourceType:.microDrill,sourceRef:"minigame:pawn-duel@"))
    }

    func testOwnershipNeedsReviewStateARepAndAWeekOfStability() {
        func card(_ state:FSRSState,stability:Double,reps:Int)->FSRSCard {FSRSCard(id:"polgar:1",profileId:"p",sourceType:.polgar,sourceRef:"1",state:state,stability:stability,reps:reps)}
        XCTAssertEqual(FSRSScheduler.ownedStabilityDays,7)
        XCTAssertTrue(FSRSScheduler.isPositionOwned(card(.review,stability:7,reps:1)))
        XCTAssertFalse(FSRSScheduler.isPositionOwned(card(.review,stability:6.99,reps:1)))
        XCTAssertFalse(FSRSScheduler.isPositionOwned(card(.review,stability:30,reps:0)))
        XCTAssertFalse(FSRSScheduler.isPositionOwned(card(.relearning,stability:30,reps:4)))
        let fresh=FSRSCard(id:"polgar:2",profileId:"p",sourceType:.polgar,sourceRef:"2")
        XCTAssertTrue(FSRSScheduler.isPositionOwned(FSRSScheduler.review(fresh,rating:.easy,at:day(1))),"a clean first solve is owned")
        XCTAssertFalse(FSRSScheduler.isPositionOwned(FSRSScheduler.review(fresh,rating:.good,at:day(1))))
    }

    func testTheDailyQueueHoldsTenByDefaultAndNeverMoreThanFifteen() {
        let due=(0..<40).map {FSRSCard(id:"polgar:\($0)",profileId:"p",sourceType:.polgar,sourceRef:"\($0)",dueAt:day(1))}
        XCTAssertEqual(FSRSScheduler.defaultDailyReviewCap,10)
        XCTAssertEqual(FSRSScheduler.dueQueue(from:due,asOf:day(2)).count,10)
        XCTAssertEqual(FSRSScheduler.dueQueue(from:due,asOf:day(2),dailyCap:40).count,FSRSScheduler.maximumDailyReviewCap)
    }
}
