import CheckmateAssets
import XCTest
@testable import CheckmateDomain

final class DiscoveryDomainTests:XCTestCase {
    func testRuleDAGHasEighteenAcyclicReachableNodes() {
        XCTAssertEqual(DiscoveryRuleID.allCases.count,18)
        XCTAssertTrue(DiscoveryRuleGraph.isAcyclic(),"Discovery DAG must be acyclic")
        let order=DiscoveryRuleGraph.topologicalOrder()
        XCTAssertNotNil(order)
        XCTAssertEqual(order?.count,18)
        XCTAssertEqual(order?.first,.turnAlternation)

        // Every rule must appear strictly after all of its prerequisites.
        if let order {
            var pos:[DiscoveryRuleID:Int]=[:]
            for (idx,rule) in order.enumerated() {pos[rule]=idx}
            for rule in DiscoveryRuleID.allCases {
                for prereq in rule.prerequisites {
                    XCTAssertLessThan(pos[prereq]!,pos[rule]!,"\(prereq.rawValue) must precede \(rule.rawValue)")
                }
            }
        }

        // Every rule must be reachable from R01.
        let reachable=DiscoveryRuleGraph.reachableFromRoot()
        XCTAssertEqual(reachable.count,18)
        XCTAssertEqual(reachable,Set(DiscoveryRuleID.allCases))
    }

    func testFrontierRuleRespectsSingleActiveRuleBudget() {
        var mastered:Set<DiscoveryRuleID>=[]
        XCTAssertEqual(DiscoveryRuleGraph.frontierRule(mastered:mastered,world:.w0),.turnAlternation)
        mastered.insert(.turnAlternation)
        XCTAssertEqual(DiscoveryRuleGraph.frontierRule(mastered:mastered,world:.w0),.rookRay)
        mastered.insert(.rookRay)
        XCTAssertEqual(DiscoveryRuleGraph.frontierRule(mastered:mastered,world:.w0),.captureDisplacement)
        mastered.insert(.captureDisplacement)
        XCTAssertEqual(DiscoveryRuleGraph.frontierRule(mastered:mastered,world:.w1),.bishopDiagonal)
    }

    func testAllAuthoredDiscoveryCaptionsPassCopyGuardAndPrincipleZero() {
        XCTAssertFalse(DiscoveryCaptionCatalog.allEntries.isEmpty)
        for entry in DiscoveryCaptionCatalog.allEntries {
            let issues=DiscoveryCopyGuard.violations(in:entry.text)
            XCTAssertTrue(issues.isEmpty,"Caption \(entry.key) failed DiscoveryCopyGuard: \(issues) -> '\(entry.text)'")
            XCTAssertLessThanOrEqual(CopyGuide.wordCount(entry.text),CopyGuide.discoveryCaptionWordLimit,entry.key)
            XCTAssertTrue(CopyDenylist.isClean(entry.text),entry.key)
            XCTAssertTrue(DiscoveryPrincipleZeroDenylist.isClean(entry.text),entry.key)
        }
        for world in MicroWorldID.allCases {
            XCTAssertTrue(DiscoveryCopyGuard.isValid(world.entryInvitation),"Invitation for \(world.rawValue)")
        }
    }

    func testBundledCedarDiscoveryCuesJSONPassesCopyGuard()throws {
        let url=NativeResources.url("discovery/cedar_discovery_cues.json")
        let data=try Data(contentsOf:url)
        let obj=try XCTUnwrap(try JSONSerialization.jsonObject(with:data) as? [String:Any])
        XCTAssertEqual(obj["voice"] as? String,"cedar")
        let cues=try XCTUnwrap(obj["cues"] as? [String:String])
        XCTAssertGreaterThanOrEqual(cues.count,30)
        for (key,text) in cues {
            let issues=DiscoveryCopyGuard.violations(in:text)
            XCTAssertTrue(issues.isEmpty,"cedar_discovery_cues[\(key)] failed CopyGuard: \(issues)")
        }
    }

    func testDiscoveryCopyGuardRejectsBabyTalkJargonAndOverlongCopy() {
        XCTAssertFalse(DiscoveryCopyGuard.isValid("Great job buddy, zoom to the star!"))
        XCTAssertFalse(DiscoveryCopyGuard.isValid("Oops! Hot lava is burning your rook!"))
        XCTAssertFalse(DiscoveryCopyGuard.isValid("Your FSRS score dropped against Stockfish Elo."))
        XCTAssertFalse(DiscoveryCopyGuard.isValid("First sentence here. Second sentence here."))
        XCTAssertFalse(DiscoveryCopyGuard.isValid("Alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima mike november oscar papa."))
        XCTAssertTrue(DiscoveryCopyGuard.isValid("Rooks slide straight across ranks or up and down files."))

        // P1-13: CJK sentence terminators, CJK char limit, and Stockfish/Elo denylist.
        XCTAssertTrue(DiscoveryCopyGuard.isValid("车只能沿直线横走或竖走。"))
        XCTAssertFalse(DiscoveryCopyGuard.isValid("第一句。第二句。"))
        XCTAssertFalse(DiscoveryCopyGuard.isValid("Stockfish recommends this move."))
        XCTAssertFalse(DiscoveryCopyGuard.isValid("Your Elo rating increased."))
    }

    func testUnifiedProgressRefDiscoveryRuleRoundTripAndNotPosition() {
        let ref=DiscoveryRuleID.knightLeap.progressRef
        XCTAssertFalse(ref.isPosition,"Discovery rules are mastery nodes, not owned chess positions")
        XCTAssertEqual(ref.sourceType,.microDrill)
        XCTAssertEqual(ref.sourceRef,"discovery:R08")
        let decoded=UnifiedProgressRef(sourceType:ref.sourceType,sourceRef:ref.sourceRef)
        XCTAssertEqual(decoded,ref)
    }

    func testRestraintEnginePhysicsBeforeWordsAndSilenceRatio() {
        var tracker=DiscoveryChaosTracker(windowSize:6)
        var restraint=DiscoveryRestraintEngine(minSilentTurns:2,cooldownSeconds:4.0)
        var state=DiscoveryMasteryState(currentWorld:.w0)
        let t0=Date(timeIntervalSince1970:1_000)

        // 1st Type 1 illegal geometry drag MUST be silent (physics before words).
        let first=tracker.recordIllegal(reason:.offGeometry,pieceKind:"r",square:"d1",at:t0)
        XCTAssertEqual(first.chaos,.illegalGeometry)
        XCTAssertEqual(first.consecutiveForPiece,1)
        XCTAssertFalse(first.shouldSuppressAudio)
        let cap1=restraint.captionForIllegal(
            chaos:first.chaos,
            reason:.offGeometry,
            pieceKind:"r",
            anchorSquare:"d1",
            consecutiveForPiece:first.consecutiveForPiece,
            state:state,
            now:t0
        )
        XCTAssertNil(cap1,"1st Type 1 geometry slip must withhold text")

        // 2nd repeated Type 1 slip emits calm <=15-word caption.
        let second=tracker.recordIllegal(reason:.offGeometry,pieceKind:"r",square:"d1",at:t0.addingTimeInterval(0.5))
        XCTAssertEqual(second.consecutiveForPiece,2)
        let cap2=restraint.captionForIllegal(
            chaos:second.chaos,
            reason:.offGeometry,
            pieceKind:"r",
            anchorSquare:"d1",
            consecutiveForPiece:second.consecutiveForPiece,
            state:state,
            now:t0.addingTimeInterval(0.5)
        )
        XCTAssertNotNil(cap2)
        XCTAssertEqual(cap2?.key,"geom_rook")

        // 3rd rapid mash on same square within 2s suppresses audio AND is restrained by cooldown (P1-12).
        let third=tracker.recordIllegal(reason:.offGeometry,pieceKind:"r",square:"d1",at:t0.addingTimeInterval(1.0))
        XCTAssertTrue(third.shouldSuppressAudio)
        let cap3=restraint.captionForIllegal(
            chaos:third.chaos,
            reason:.offGeometry,
            pieceKind:"r",
            anchorSquare:"d1",
            consecutiveForPiece:third.consecutiveForPiece,
            state:state,
            now:t0.addingTimeInterval(1.0)
        )
        XCTAssertNil(cap3,"Rapid drag-mashing inside cooldown must not spam illegal captions")

        // 10 routine legal moves maintain >= 65% silence ratio.
        var silentCount=0
        for i in 0..<10 {
            let now=t0.addingTimeInterval(Double(10 + i * 5))
            state.totalTurns += 1
            let cap=restraint.captionForLegal(
                newlyMastered:[],
                chaos:nil,
                isThreefoldRepetition:false,
                anchorSquare:"d5",
                state:state,
                now:now
            )
            if cap == nil {silentCount += 1} else {state.captionedTurns += 1}
        }
        XCTAssertEqual(silentCount,10)
        XCTAssertGreaterThanOrEqual(state.silenceRatio,0.65)
    }
}
