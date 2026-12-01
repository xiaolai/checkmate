import XCTest
import CheckmateCore

/// Yesterday's Moment: the learner's costliest move of a finished game, offered the next morning, and owned once solved
/// cleanly.
final class YesterdayMomentTests:XCTestCase {
    private var tempDir:URL!
    private let utc:Calendar={var calendar=Calendar(identifier:.gregorian);calendar.timeZone=TimeZone(identifier:"UTC")!;return calendar}()

    override func setUpWithError()throws {
        tempDir=FileManager.default.temporaryDirectory.appendingPathComponent("checkmate-yesterday-moment-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:tempDir,withIntermediateDirectories:true)
    }

    override func tearDownWithError()throws {
        if let tempDir {
            try? FileManager.default.removeItem(at:tempDir)
        }
    }

    /// Nodes 1…8: 1. e4 e5 2. Nf3 Nc6 3. Bc4 Nd4 4. Nxe5 Qg5.
    private func game()throws -> GameDocument {
        try PGNImporter.parse(Data("1. e4 e5 2. Nf3 Nc6 3. Bc4 Nd4 4. Nxe5 Qg5 *".utf8))[0]
    }

    private func date(_ day:Int,_ hour:Int,_ minute:Int=0,_ second:Int=0)->Date {
        utc.date(from:DateComponents(year:2026,month:3,day:day,hour:hour,minute:minute,second:second))!
    }

    private let evaluated:[Int:AnalysisScore]=Dictionary(uniqueKeysWithValues:(2...8).map {($0,AnalysisScore(kind:"cp",value:0))})
    /// The engine's choice in the position before each move, by the node the move was played from.
    private let best:[Int:String]=[2:"f1c4",4:"f1b5",6:"f3d4",7:"d8e7"]

    private func swing(_ document:GameDocument,losses:[Int:Double],side:String="w",best:[Int:String]?=nil,evaluations:[Int:AnalysisScore]?=nil)throws -> YesterdayMoment? {
        try ReviewAnalyzer.extractBiggestSwing(from:document,evaluations:evaluations ?? evaluated,losses:losses,learnerSide:side,bestMoves:best ?? self.best,finishedAt:date(10,22,30),calendar:utc)
    }

    func testTheBiggestSwingIsTheLearnersCostliestMove()throws {
        let document=try game()
        // Move 1 has no evaluation, move 3 gave up too little to count, and the opponent's 4… Qg5 is not the learner's.
        let moment=try XCTUnwrap(swing(document,losses:[1:0.9,3:0.10,5:0.05,7:0.30,8:0.50]))
        let node=document.nodes[7]
        XCTAssertEqual(moment.moveNumber,4)
        XCTAssertEqual(moment.side,"w")
        XCTAssertEqual(moment.playedSan,"Nxe5")
        XCTAssertEqual(moment.bestSan,"Nxd4")
        XCTAssertEqual(moment.bestUci,"f3d4")
        XCTAssertEqual(moment.wdlLoss,0.30)
        XCTAssertEqual(moment.fenBefore,node.beforeFEN)
        XCTAssertEqual(moment.sourceGameId,document.id.uuidString)
        XCTAssertEqual(moment.id,YesterdayMoment.identifier(sourceGameId:document.id.uuidString,moveNumber:4,side:"w"))
        XCTAssertNil(moment.solvedAt)
        XCTAssertTrue(moment.isSolution("f3d4"))
        XCTAssertFalse(moment.isSolution("f3e5"))

        let black=try XCTUnwrap(swing(document,losses:[3:0.4,8:0.20],side:"b"))
        XCTAssertEqual(black.moveNumber,4)
        XCTAssertEqual(black.playedSan,"Qg5")
        XCTAssertEqual(black.bestSan,"Qe7")
    }

    func testTiesGoToTheEarlierMoveAndTheSmallestSwingCounts()throws {
        let document=try game()
        XCTAssertEqual(try swing(document,losses:[3:0.30,7:0.30])?.moveNumber,2,"an earlier move wins a tie")
        XCTAssertEqual(try swing(document,losses:[3:YesterdayMoment.minimumSwing])?.moveNumber,2,"a loss of exactly the minimum is a moment")
        XCTAssertNil(try swing(document,losses:[3:0.079,5:0.07,7:0.01]),"below the minimum is not a moment")
        XCTAssertNil(try swing(document,losses:[:]))
        XCTAssertNil(try swing(document,losses:[3:0.3,7:0.3],evaluations:[:]),"an unevaluated move is not judged")
        XCTAssertEqual(try swing(document,losses:[3:0.10,7:0.40],best:[2:"f1c4",6:"f3e5"])?.moveNumber,2,"a move the engine also chose is not a mistake")
        XCTAssertNil(try swing(document,losses:[3:0.3,7:0.3],best:[:]),"without the engine's choice there is nothing to find")
    }

    func testAnEngineChoiceThatIsNotLegalThereIsAnError()throws {
        XCTAssertThrowsError(try swing(game(),losses:[7:0.30],best:[6:"e1e8"]))
    }

    func testTheMomentIsOfferedTheMorningAfterForOneDay()throws {
        let moment=try XCTUnwrap(swing(game(),losses:[7:0.30]))
        XCTAssertEqual(moment.scheduledFor,date(11,6),"a game finished late in the evening comes back at six the next morning")
        XCTAssertEqual(YesterdayMoment.nextMorning(after:date(11,0,30),calendar:utc),date(12,6),"a game finished after midnight comes back the morning after")
        XCTAssertFalse(moment.isOffered(at:date(10,23)))
        XCTAssertFalse(moment.isOffered(at:date(11,5,59,59)))
        XCTAssertTrue(moment.isOffered(at:date(11,6)))
        XCTAssertTrue(moment.isOffered(at:date(12,5,59,59)))
        XCTAssertFalse(moment.isOffered(at:date(12,6)),"after a day it is no longer yesterday's")
        var solved=moment
        solved.solvedAt=date(11,7)
        XCTAssertFalse(solved.isOffered(at:date(11,8)),"a solved moment is not offered again")
    }

    func testThePromptNamesTheMove()throws {
        let moment=try XCTUnwrap(swing(game(),losses:[7:0.30]))
        XCTAssertEqual(moment.prompt,"Move 4, yesterday. Find what you missed.")
    }

    func testSolvingTheMomentCleanlyMakesThePositionOwned()throws {
        let store=try LearnerStore(directory:tempDir)
        let profileId=LearnerProfile.defaultAdultID
        let document=try game()
        let costly=try XCTUnwrap(swing(document,losses:[7:0.30]))
        let smaller=try XCTUnwrap(swing(document,losses:[3:0.12]))
        try store.saveYesterdayMoment(costly,profileId:profileId)
        try store.saveYesterdayMoment(smaller,profileId:profileId)
        XCTAssertEqual(try store.yesterdayMoments(profileId:profileId).count,2)
        XCTAssertNil(try store.yesterdayMoment(profileId:profileId,asOf:date(11,5)),"not before the morning")
        XCTAssertEqual(try store.yesterdayMoment(profileId:profileId,asOf:date(11,9)),costly,"of two moments, the costlier")
        XCTAssertEqual(try store.ownedPositionsCount(profileId:profileId),0)

        let card=try store.markYesterdayMomentSolved(profileId:profileId,id:costly.id,firstTry:true,hintsUsed:0,at:date(11,9))
        XCTAssertEqual(card.id,costly.progressRef.cardID)
        XCTAssertEqual(card.sourceType,.errorCard)
        XCTAssertTrue(FSRSScheduler.isPositionOwned(card),"a clean solve is a position owned")
        XCTAssertEqual(try store.ownedPositionsCount(profileId:profileId),1)
        XCTAssertEqual(try store.yesterdayMoment(profileId:profileId,asOf:date(11,10)),smaller,"the solved moment gives way to the next")
        XCTAssertEqual(try store.markYesterdayMomentSolved(profileId:profileId,id:costly.id,firstTry:false,hintsUsed:3,at:date(11,11)),card,"solving it again changes nothing")

        try store.saveYesterdayMoment(costly,profileId:profileId)
        XCTAssertEqual(try store.yesterdayMoments(profileId:profileId).first {$0.id == costly.id}?.solvedAt,date(11,9),"finding the same moment again keeps it solved")

        let hinted=try store.markYesterdayMomentSolved(profileId:profileId,id:smaller.id,firstTry:true,hintsUsed:1,at:date(11,12))
        XCTAssertFalse(FSRSScheduler.isPositionOwned(hinted),"a solve with a hint comes back before it is owned")
        XCTAssertEqual(hinted.state,.review)
        XCTAssertEqual(try store.ownedPositionsCount(profileId:profileId),1)
        XCTAssertNil(try store.yesterdayMoment(profileId:profileId,asOf:date(11,13)))
        XCTAssertEqual(try store.ownedPositionsCount(profileId:LearnerProfile.defaultKidID),0,"another profile owns nothing")
        XCTAssertThrowsError(try store.markYesterdayMomentSolved(profileId:profileId,id:"missing",firstTry:true,hintsUsed:0,at:date(11,13)))
    }
}
