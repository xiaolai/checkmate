import XCTest
import CheckmateCore

/// G-COMPAT-01: Verifies multi-profile isolation, corrupt SQLite quarantine & automatic recovery,
/// lossless export -> wipe -> import round-trip equivalence, and forward-compatible preservation of unknown fields.
final class LearnerStoreTests:XCTestCase {
    private var tempDir:URL!

    override func setUpWithError()throws {
        tempDir=FileManager.default.temporaryDirectory.appendingPathComponent("checkmate-learner-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:tempDir,withIntermediateDirectories:true)
    }

    override func tearDownWithError()throws {
        if let tempDir {
            try? FileManager.default.removeItem(at:tempDir)
        }
    }

    func testMultiProfileIsolation()throws {
        let store=try LearnerStore(directory:tempDir)
        let profiles=try store.listProfiles()
        XCTAssertEqual(profiles.count,2,"Default store creates kid and adult profiles")

        let kid=try XCTUnwrap(profiles.first(where:{$0.mode == .kid}))
        let adult=try XCTUnwrap(profiles.first(where:{$0.id == LearnerProfile.defaultAdultID}))

        _ = try store.recordMicroDrill(profileId:kid.id,drillId:"island1-01",stars:3,movesUsed:1)
        let card=FSRSCard(id:FSRSCard.cardID(sourceType:.polgar,sourceRef:"307"),profileId:adult.id,sourceType:.polgar,sourceRef:"307",state:.review,stability:4.5,difficulty:5.1,elapsedDays:1,scheduledDays:4,reps:2,lapses:0,dueAt:Date(timeIntervalSince1970:1_700_000_000),lastReviewAt:Date(timeIntervalSince1970:1_699_900_000),averageTimeMs:3200)
        try store.saveFSRSCard(card)

        XCTAssertEqual(try store.microDrillProgress(profileId:kid.id).count,1)
        XCTAssertEqual(try store.microDrillProgress(profileId:adult.id).count,0,"Profiles must not leak micro-drill progress")
        XCTAssertEqual(try store.allFSRSCards(profileId:adult.id).count,1)
        XCTAssertEqual(try store.allFSRSCards(profileId:kid.id).count,0,"Profiles must not leak FSRS cards")

        try store.setActiveProfileID(kid.id)
        XCTAssertEqual(try store.activeProfile().id,kid.id)
    }

    func testCorruptDatabaseQuarantineAndRecovery()throws {
        let dbURL=tempDir.appendingPathComponent("learner_state.sqlite")
        try Data("not a valid sqlite file at all".utf8).write(to:dbURL)

        let store=try LearnerStore(directory:tempDir)
        XCTAssertTrue(store.recoveredFromCorruption)
        XCTAssertEqual(try store.listProfiles().count,2)

        let files=try FileManager.default.contentsOfDirectory(atPath:tempDir.path)
        XCTAssertTrue(files.contains {$0.hasPrefix("learner_state.corrupt.")},"Corrupt database must be quarantined rather than silently erased")
    }

    func testLosslessExportWipeImportAndForwardCompatibility()throws {
        let storeA=try LearnerStore(directory:tempDir.appendingPathComponent("store-a"))
        let now=Date(timeIntervalSince1970:1_750_000_000)
        let profile=LearnerProfile(id:"learner-1",name:"Mia",avatar:.owl,mode:.standard,coachPersona:.socraticCoach,currentStage:.visualDictionary,estimatedElo:1250,preferences:.defaults(for:.standard),createdAt:now,lastActiveAt:now)
        try storeA.saveProfile(profile)
        _ = try storeA.recordMicroDrill(profileId:profile.id,drillId:"island1-02",stars:3,movesUsed:2,at:now)

        let fsrs=FSRSCard(id:"polgar:42",profileId:profile.id,sourceType:.polgar,sourceRef:"42",state:.review,stability:8.25,difficulty:4.7,elapsedDays:2.0,scheduledDays:8.0,reps:3,lapses:1,dueAt:now.addingTimeInterval(86400*8),lastReviewAt:now,averageTimeMs:2900)
        try storeA.saveFSRSCard(fsrs)

        let round1=WoodpeckerRoundRecord(id:"r1",cycleId:"c1",roundNumber:1,startedAt:now,completedAt:now.addingTimeInterval(600),activeMs:420_000,solvedFirstTry:26,totalCount:30,medianMs:14_000)
        let round2=WoodpeckerRoundRecord(id:"r2",cycleId:"c1",roundNumber:2,startedAt:now.addingTimeInterval(86400),completedAt:now.addingTimeInterval(86700),activeMs:210_000,solvedFirstTry:29,totalCount:30,medianMs:7_000)
        let cycle=WoodpeckerCycle(id:"c1",profileId:profile.id,packId:"mate_in_2-g1-p1",title:"Mate in 2 Pack 1",puzzleIds:Array(307...336),targetSecondsPerPuzzle:5,createdAt:now,completedAt:nil,rounds:[round1,round2])
        try storeA.saveWoodpeckerCycle(cycle)
        try storeA.recordWoodpeckerAttempt(WoodpeckerAttempt(id:"a1",roundId:"r1",puzzleId:307,elapsedMs:12_500,firstTry:true,hintsUsed:0,completedAt:now))

        let err=ErrorCard(id:"err1",profileId:profile.id,sourceGameId:"g1",fen:"rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",sideToMove:"b",blunderUci:"f7f6",blunderSan:"f6",bestUci:"e7e5",bestSan:"e5",refutationUci:["d1h5"],wdlLoss:0.28,motifTags:["king-safety","hanging"],maiaHumanProbability:0.14,createdAt:now,resolvedCount:1)
        try storeA.saveErrorCard(err)

        let opening=OpeningRepertoireNode(id:"op1",profileId:profile.id,repertoireName:"Italian White",side:"w",parentId:nil,fen:"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",moveUci:"e2e4",moveSan:"e4",eco:"B00",openingName:"King's Pawn Game",note:"Control center",isMainline:true)
        try storeA.saveOpeningNode(opening)

        let game=SparringGameRecord(id:"sp1",profileId:profile.id,opponentKind:"maia",opponentElo:1300,timeControl:"15+10",thematicTag:"f7",result:"1-0",pgn:"1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7# 1-0",movesCount:7,blundersCount:0,wdlAccuracy:0.96,playedAt:now)
        try storeA.saveSparringGame(game)

        // Export JSON and inject a simulated future-version unknown key.
        var exportedData=try storeA.exportJSONData(profileId:profile.id)
        var rawObject=try XCTUnwrap(try JSONSerialization.jsonObject(with:exportedData) as? [String:Any])
        rawObject["futureAndroidSyncCursor"]=["device":"boox-eink","rev":7]
        exportedData=try JSONSerialization.data(withJSONObject:rawObject,options:[.sortedKeys])

        // Import into a brand-new empty store B.
        let storeB=try LearnerStore(directory:tempDir.appendingPathComponent("store-b"))
        let imported=try storeB.importJSONData(exportedData)
        XCTAssertEqual(imported.profile,profile)
        XCTAssertNotNil(imported.unknownFields["futureAndroidSyncCursor"])

        // Re-export from store B and verify full equivalence + preserved unknown future key.
        let reExported=try storeB.exportBundle(profileId:profile.id)
        XCTAssertEqual(reExported.profile,profile)
        XCTAssertEqual(reExported.microDrillProgress.count,1)
        XCTAssertEqual(reExported.fsrsCards,[fsrs])
        XCTAssertEqual(reExported.woodpeckerCycles,[cycle])
        XCTAssertEqual(reExported.woodpeckerAttempts.count,1)
        XCTAssertEqual(reExported.errorCards,[err])
        XCTAssertEqual(reExported.openingNodes,[opening])
        XCTAssertEqual(reExported.sparringGames,[game])
        XCTAssertEqual(reExported.unknownFields["futureAndroidSyncCursor"],imported.unknownFields["futureAndroidSyncCursor"])

        // Diagnostics computes real speedup & motif counts.
        let diag=try storeB.diagnostics(profileId:profile.id)
        XCTAssertEqual(diag.woodpeckerCycles.first?.speedupRatio ?? 0,2.0,accuracy:0.001)
        XCTAssertEqual(diag.blunderTrend.count,1)
        XCTAssertEqual(diag.topErrorMotifs.count,2)
        XCTAssertEqual(diag.eloTrajectory.count,1)
    }
}
