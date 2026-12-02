import XCTest
@testable import CheckmateDomain

/// The copy guide: one verb per action with one shortcut, short in-play feedback, and no internal jargon in the
/// primary interface.
final class CopyGuideTests:XCTestCase {
    func testEachActionHasOneVerbAndOneShortcut(){
        XCTAssertEqual(UnifiedVerb.allCases,[.takeBack,.tryAgain,.newGame])
        XCTAssertEqual(UnifiedVerb.takeBack.title,"Take Back");XCTAssertEqual(UnifiedVerb.takeBack.keyEquivalent,"z");XCTAssertEqual(UnifiedVerb.takeBack.shortcutDisplay,"⌘Z")
        XCTAssertEqual(UnifiedVerb.tryAgain.title,"Try Again");XCTAssertNil(UnifiedVerb.tryAgain.keyEquivalent);XCTAssertNil(UnifiedVerb.tryAgain.shortcutDisplay)
        XCTAssertEqual(UnifiedVerb.newGame.title,"New Game");XCTAssertEqual(UnifiedVerb.newGame.keyEquivalent,"n");XCTAssertEqual(UnifiedVerb.newGame.shortcutDisplay,"⌘N")
        let keys=UnifiedVerb.allCases.compactMap(\.keyEquivalent);XCTAssertEqual(Set(keys).count,keys.count,"no two verbs share a shortcut")
    }
    func testShortFeedbackHasFewerThanTwelveWords(){
        XCTAssertEqual(CopyGuide.shortFeedbackWordLimit,12)
        let eleven="alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo",twelve=eleven+" lima"
        XCTAssertEqual(CopyGuide.wordCount(eleven),11);XCTAssertTrue(CopyGuide.isShortFeedback(eleven))
        XCTAssertEqual(CopyGuide.wordCount(twelve),12);XCTAssertFalse(CopyGuide.isShortFeedback(twelve))
        XCTAssertEqual(CopyGuide.wordCount("  Nice move!  Your first\nlesson is ready. — "),7,"spacing, line breaks and lone punctuation are not words")
        XCTAssertEqual(CopyGuide.wordCount(""),0);XCTAssertTrue(CopyGuide.isShortFeedback(""))
        XCTAssertEqual(CopyGuide.wordCount("e2e4 1-0"),2,"moves and results count as words")
    }
    func testTheDenylistCatchesEveryTermInAnyCaseWithOrWithoutAccents(){
        XCTAssertEqual(CopyDenylist.terms,["FSRS","WDL","KPK","Maia","Woodpecker","Commit-Line","transcript","Verified board facts","Polgár","Practise"])
        for term in CopyDenylist.terms {
            XCTAssertFalse(CopyDenylist.isClean(term),term)
            XCTAssertFalse(CopyDenylist.isClean("Open "+term.uppercased()+" now"),term)
            XCTAssertFalse(CopyDenylist.isClean("("+term.lowercased()+")."),term)
            XCTAssertFalse(CopyDenylist.isClean(term+"s today"),"\(term) in the plural")
        }
        XCTAssertEqual(CopyDenylist.violations(in:"Polgar packs and Polgár drills"),["Polgar","Polgar"],"with and without the accent")
        XCTAssertEqual(CopyDenylist.violations(in:"Play Maia, then check the WDL."),["Maia","WDL"])
        XCTAssertEqual(CopyDenylist.violations(in:"Practise daily"),["Practise"],"British spelling");XCTAssertTrue(CopyDenylist.isClean("Practice daily"))
        XCTAssertFalse(CopyDenylist.isClean("verified BOARD facts"));XCTAssertFalse(CopyDenylist.isClean("commit-line mode"))
    }
    func testTheDenylistMatchesWholeWordsOnly(){
        for clean in ["Transcription","Maiami","Polgarian","WDLX","KPKs2","Commit-Lines2","Recommit-Line"] {
            XCTAssertTrue(CopyDenylist.isClean(clean),clean)
        }
        XCTAssertTrue(CopyDenylist.isClean("Find the best move and take back a mistake."))
        XCTAssertTrue(CopyDenylist.isClean("Your verified moves are saved."))
    }
    func testThePrimaryInterfaceCopyIsClean(){
        var copy=UnifiedVerb.allCases.map(\.title)+Onboarding.Placement.allCases.map(\.title)
        copy+=[LearnerMode.standard.title,LearnerMode.standard.summary,LearnerProfile.defaultAdult().name]
        for text in copy {XCTAssertTrue(CopyDenylist.isClean(text),"\(text): \(CopyDenylist.violations(in:text))")}
    }
}
