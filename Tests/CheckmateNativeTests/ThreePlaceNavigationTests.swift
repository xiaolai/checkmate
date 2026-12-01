import CheckmateTestSupport
import XCTest
@testable import CheckmateNative
import CheckmateCore
@testable import CheckmateDomain
@testable import CheckmateApplication

@MainActor final class ThreePlaceNavigationTests:XCTestCase {
    private var directory:URL!

    override func setUpWithError()throws {
        directory=try isolateDataDirectory()
    }

    // MARK: - AppPlace

    func testAppPlacesHaveCleanTitlesAndValidSymbols() {
        XCTAssertEqual(AppPlace.allCases,[.today,.course,.games])
        for place in AppPlace.allCases {
            XCTAssertFalse(place.title.isEmpty)
            XCTAssertTrue(CopyDenylist.isClean(place.title))
            XCTAssertNotNil(place.symbol.nsImage())
        }
    }

    // MARK: - TodayPlaceModel

    func testTodayPlaceCapsQueueAtTenAndShowsYesterdaysMomentFirst()throws {
        let store=try LearnerStore(directory:directory)
        let profile=try store.activeProfile()
        let session=try GameSession(engine:nil,state:ApplicationState(),fairness:FairnessPolicy())
        let learning=try LearningPlayer(session:session)

        let fixedNow=Date(timeIntervalSince1970:1_700_000_000)
        let scheduled=fixedNow.addingTimeInterval(-3600)
        let moment=YesterdayMoment(
            id:YesterdayMoment.identifier(sourceGameId:"g-1",moveNumber:14,side:"w"),
            sourceGameId:"g-1",
            moveNumber:14,
            side:"w",
            fenBefore:"rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3",
            playedSan:"Bc4",
            bestSan:"Nxe5",
            bestUci:"f3e5",
            wdlLoss:0.28,
            scheduledFor:scheduled
        )
        try store.saveYesterdayMoment(moment,profileId:profile.id)

        // Seed 14 due FSRS cards to prove the unified queue stays capped at 10.
        for i in 1...14 {
            let ref=UnifiedProgressRef.polgarPuzzle(i)
            let card=FSRSCard(
                id:ref.cardID,
                profileId:profile.id,
                sourceType:ref.sourceType,
                sourceRef:ref.sourceRef,
                state:.learning,
                stability:1.0,
                difficulty:5.0,
                elapsedDays:1.0,
                scheduledDays:1.0,
                reps:1,
                lapses:0,
                dueAt:fixedNow.addingTimeInterval(-Double(i)*60)
            )
            try store.saveFSRSCard(card)
        }

        // Seed 1 already-owned position card.
        let ownedRef=UnifiedProgressRef.coursePuzzle("owned-puzzle-1")
        let ownedCard=FSRSCard(
            id:ownedRef.cardID,
            profileId:profile.id,
            sourceType:ownedRef.sourceType,
            sourceRef:ownedRef.sourceRef,
            state:.review,
            stability:FSRSScheduler.ownedStabilityDays+2.0,
            difficulty:4.0,
            elapsedDays:2.0,
            scheduledDays:9.0,
            reps:2,
            lapses:0,
            dueAt:fixedNow.addingTimeInterval(86_400),
            lastReviewAt:fixedNow.addingTimeInterval(-86_400)
        )
        try store.saveFSRSCard(ownedCard)

        let today=TodayPlaceModel(
            learnerStore:store,
            learning:learning,
            session:session,
            profileIDProvider:{profile.id},
            now:{fixedNow}
        )

        XCTAssertEqual(today.pendingMoment,moment)
        XCTAssertLessThanOrEqual(today.queue.count,10)
        XCTAssertEqual(today.queue.count,10)
        XCTAssertEqual(today.queue.first,.yesterdaysMoment(moment))
        XCTAssertEqual(today.ownedPositionsCount,1)

        // Verify zero denylist violations in all learner-facing copy.
        for copy in today.learnerFacingCopy {
            XCTAssertTrue(CopyDenylist.isClean(copy),"Denylist violation in Today copy: \(copy)")
        }

        // Solving Yesterday's Moment cleanly promotes it to owned and fires the chime callback.
        var promotedCalls=0
        today.onOwnershipPromoted={promotedCalls += 1}
        _ = try today.recordMomentSolved(id:moment.id,firstTry:true,hintsUsed:0)
        XCTAssertEqual(today.ownedPositionsCount,2)
        XCTAssertEqual(promotedCalls,1)
        XCTAssertNil(today.pendingMoment)
    }

    // MARK: - CoursePlaceModel

    func testCoursePlaceGroupsChaptersWithKeyPositionsAndProgress()throws {
        let session=try GameSession(engine:nil,state:ApplicationState(),fairness:FairnessPolicy())
        let learning=try LearningPlayer(session:session)
        let course=CoursePlaceModel(learning:learning,session:session,fairness:FairnessPolicy())

        XCTAssertFalse(course.chapters.isEmpty)
        let allLessons=course.chapters.flatMap(\.lessons)
        XCTAssertEqual(allLessons.count,learning.library.lessons.count)
        XCTAssertEqual(allLessons.count,39)
        XCTAssertTrue(allLessons.contains(where:{!$0.keyBoard.isEmpty}))

        var openedIndex:Int?
        course.onOpenLesson={openedIndex=$0}
        if let first=allLessons.first {
            course.openLesson(first.index)
            XCTAssertEqual(openedIndex,first.index)
        }

        // Mark first lesson explored and verify progress refreshes.
        if let firstID=allLessons.first?.id {
            session.state.course.completed.append(firstID)
            course.refresh()
            XCTAssertEqual(course.chapters.first?.lessons.first?.status,.explored)
        }
    }

    // MARK: - GamesPlaceModel

    func testGamesPlaceMergesReviewsAndLibraryAndOpensIntoReview()throws {
        let store=try LearnerStore(directory:directory)
        let profile=try store.activeProfile()
        let reviewStore=ReviewStore(directory:directory.appendingPathComponent("Reviews"))
        let gameLibrary=try GameLibrary.load()
        let session=try GameSession(engine:nil,state:ApplicationState(),fairness:FairnessPolicy())

        let doc=try PGNImporter.parse(Data("[Event \"Friendly Match\"]\n[White \"Alice\"]\n[Black \"Bob\"]\n\n1. e4 e5 2. Nf3 Nc6 *".utf8))[0]
        try reviewStore.save(doc,cursor:0,branches:[])

        let gamesModel=GamesPlaceModel(
            reviewStore:reviewStore,
            gameLibrary:gameLibrary,
            learnerStore:store,
            session:session,
            profileIDProvider:{profile.id}
        )

        XCTAssertFalse(gamesModel.mergedSummaries.isEmpty)
        XCTAssertTrue(gamesModel.mergedSummaries.first?.isReview == true)
        XCTAssertTrue(gamesModel.allEntries.contains(where:{$0.kind == .savedReview(doc.id)}))
        XCTAssertTrue(gamesModel.allEntries.contains(where:{
            if case .libraryGame=$0.kind {return true}
            return false
        }))

        // Filter by player name.
        gamesModel.query="Alice"
        XCTAssertEqual(gamesModel.filteredEntries.count,1)
        XCTAssertEqual(gamesModel.filteredEntries.first?.kind,.savedReview(doc.id))

        var openedSavedID:UUID?
        gamesModel.onOpenSavedReview={openedSavedID=$0}
        if let row=gamesModel.filteredEntries.first {
            gamesModel.open(row)
        }
        XCTAssertEqual(openedSavedID,doc.id)
    }

    // MARK: - PlaySheetModel

    func testPlaySheetMapsSliderSmoothlyAcross600To2600WithoutJargon()throws {
        let session=try GameSession(engine:nil,state:ApplicationState(),fairness:FairnessPolicy())
        let play=PlaySheetModel(session:session)

        play.strengthNormalized=0.0
        XCTAssertEqual(play.mappedStrength,600)
        play.strengthNormalized=0.5
        XCTAssertEqual(play.mappedStrength,1600)
        play.strengthNormalized=1.0
        XCTAssertEqual(play.mappedStrength,2600)

        // Clamping beyond bounds.
        play.strengthNormalized = -0.5
        XCTAssertEqual(play.mappedStrength,600)
        play.strengthNormalized=1.5
        XCTAssertEqual(play.mappedStrength,2600)

        // Verify learner-facing copy never mentions Maia or Elo or any denylist term.
        for t in stride(from:0.0,through:1.0,by:0.1) {
            play.strengthNormalized=t
            for copy in play.learnerFacingCopy {
                XCTAssertTrue(CopyDenylist.isClean(copy),"Denylist violation in PlaySheet copy: \(copy)")
                XCTAssertFalse(copy.localizedCaseInsensitiveContains("maia"))
                XCTAssertFalse(copy.localizedCaseInsensitiveContains("elo"))
            }
        }

        // Starting a new game configures Elo mode in 600...2600 and selected side.
        play.setStrength(1450)
        play.sideChoice = .black
        play.startNewGame()
        XCTAssertEqual(session.state.settings.opponentMode,"elo")
        XCTAssertEqual(session.state.settings.opponentElo,1450)
        XCTAssertEqual(session.humanSide,"b")

        // Random side resolves deterministically via coin closure.
        play.sideChoice = .random
        play.startNewGame(coin:{true})
        XCTAssertEqual(session.humanSide,"w")
    }

    // MARK: - CommandPaletteModel

    func testCommandPaletteReachesAllDestinationsWithinTwoActions()throws {
        let session=try GameSession(engine:nil,state:ApplicationState(),fairness:FairnessPolicy())
        let learning=try LearningPlayer(session:session)
        let gameLibrary=try GameLibrary.load()
        let savedID=UUID()
        let savedReview=ReviewIndexEntry(
            id:savedID,
            title:"Saved Club Game",
            result:"1-0",
            updatedAt:Date(),
            white:"Carol",
            black:"Dave",
            event:"Weekend Open",
            date:"2026.05.01"
        )

        let palette=CommandPaletteModel(
            learning:learning,
            reviewsProvider:{[savedReview]},
            libraryGamesProvider:{gameLibrary.games}
        )

        // Every destination has <= 2 action count.
        XCTAssertFalse(palette.allItems.isEmpty)
        XCTAssertTrue(palette.allItems.allSatisfy {$0.actionCount <= 2})

        // Verify all 3 places, Play, all 39 lessons, saved reviews, library games, Import, Flip Board, Nearby, Settings.
        for place in AppPlace.allCases {
            XCTAssertTrue(palette.allItems.contains(where:{$0.destination == .place(place)}))
        }
        XCTAssertTrue(palette.allItems.contains(where:{$0.destination == .play}))
        XCTAssertTrue(palette.allItems.contains(where:{$0.destination == .importPGN}))
        XCTAssertTrue(palette.allItems.contains(where:{$0.destination == .flipBoard}))
        XCTAssertTrue(palette.allItems.contains(where:{$0.destination == .playFriendNearby}))
        XCTAssertTrue(palette.allItems.contains(where:{$0.destination == .settings}))
        XCTAssertTrue(palette.allItems.contains(where:{$0.destination == .savedReview(savedID)}))

        let indexedLessons=palette.allItems.filter {
            if case .lesson=$0.destination {return true}
            return false
        }
        XCTAssertEqual(indexedLessons.count,39)

        let indexedLibrary=palette.allItems.filter {
            if case .libraryGame=$0.destination {return true}
            return false
        }
        XCTAssertEqual(indexedLibrary.count,gameLibrary.games.count)

        // Fuzzy and substring filtering.
        palette.query="flpbrd"
        XCTAssertEqual(palette.results.first?.destination,.flipBoard)

        palette.query="Import PGN"
        XCTAssertEqual(palette.results.first?.destination,.importPGN)

        palette.query="Friend Nearby"
        XCTAssertEqual(palette.results.first?.destination,.playFriendNearby)

        palette.query="Settings"
        XCTAssertEqual(palette.results.first?.destination,.settings)

        palette.query="Saved Club Game"
        XCTAssertEqual(palette.results.first?.destination,.savedReview(savedID))

        var executedFlip=false
        palette.onFlipBoard={executedFlip=true}
        palette.query="Flip Board"
        palette.executeSelected()
        XCTAssertTrue(executedFlip)
    }
}
