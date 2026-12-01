import XCTest
@testable import CheckmateDomain

/// The first-run welcome (L-20): only for a learner with no saved progress, never for a test run that did not ask for it;
/// each placement starts at the beginning of a part of the course, the first move is made on a real board, and the voice
/// coach is offered only after the first lesson.
final class OnboardingTests:XCTestCase {
    func testItShowsOnlyOnATrueFirstRunOrWhenATestAsks(){
        XCTAssertTrue(Onboarding.shows(firstRun:true,silent:false,requested:false))
        XCTAssertFalse(Onboarding.shows(firstRun:false,silent:false,requested:false),"an existing save never sees it")
        XCTAssertFalse(Onboarding.shows(firstRun:true,silent:true,requested:false),"an automation or test run never sees it unasked")
        XCTAssertTrue(Onboarding.shows(firstRun:false,silent:true,requested:true),"a test that asks for it gets it")
    }
    func testTheWelcomeIsPlacementThenFirstMoveAndTheVoiceOfferStandsAlone(){
        XCTAssertEqual(Onboarding.Step.allCases,[.placement,.firstMove,.postLessonVoiceOffer])
        XCTAssertEqual(Onboarding.Step.firstRun,[.placement,.firstMove],"the voice coach is no longer part of the welcome")
        XCTAssertEqual(Onboarding.Step.placement.next,.firstMove);XCTAssertNil(Onboarding.Step.firstMove.next)
        XCTAssertNil(Onboarding.Step.placement.previous);XCTAssertEqual(Onboarding.Step.firstMove.previous,.placement)
        XCTAssertNil(Onboarding.Step.postLessonVoiceOffer.next);XCTAssertNil(Onboarding.Step.postLessonVoiceOffer.previous,"the voice offer is reached only after a lesson")
    }
    func testTheVoiceCoachIsOfferedOnlyAfterTheFirstLessonWhenItHelps(){
        XCTAssertFalse(Onboarding.offersVoice(completedLessons:0,voiceActive:false,silent:false),"never before a lesson is complete")
        XCTAssertTrue(Onboarding.offersVoice(completedLessons:1,voiceActive:false,silent:false))
        XCTAssertFalse(Onboarding.offersVoice(completedLessons:2,voiceActive:false,silent:false),"only once, right after the first lesson")
        XCTAssertFalse(Onboarding.offersVoice(completedLessons:1,voiceActive:true,silent:false),"not when the coach is already on")
        XCTAssertFalse(Onboarding.offersVoice(completedLessons:1,voiceActive:false,silent:true),"never in a silent run")
    }
    func testTheFirstMoveIsMadeByClickingAPieceThenASquare(){
        var move=Onboarding.FirstMove()
        XCTAssertEqual(move.pieces.count,32);XCTAssertEqual(move.pieces["e2"],"wp");XCTAssertEqual(move.pieces["g1"],"wn");XCTAssertEqual(move.pieces["e8"],"bk")
        XCTAssertEqual(move.targets(from:"e2"),["e3","e4"]);XCTAssertEqual(move.targets(from:"g1"),["f3","h3"]);XCTAssertEqual(move.targets(from:"b1"),["a3","c3"])
        XCTAssertEqual(move.targets(from:"e1"),[],"the king is boxed in");XCTAssertEqual(move.targets(from:"e7"),[],"Black does not move first");XCTAssertEqual(move.targets(from:"e4"),[])
        XCTAssertEqual(move.tap("e1"),.rejected);XCTAssertNil(move.selected)
        XCTAssertEqual(move.tap("e2"),.selected);XCTAssertEqual(move.selected,"e2")
        XCTAssertEqual(move.tap("e2"),.deselected,"a second click lets the piece go");XCTAssertNil(move.selected)
        XCTAssertEqual(move.tap("e2"),.selected);XCTAssertEqual(move.tap("d2"),.selected,"clicking another movable piece picks that one up");XCTAssertEqual(move.selected,"d2")
        XCTAssertEqual(move.tap("d5"),.rejected,"an unreachable square lets the piece go");XCTAssertNil(move.selected);XCTAssertFalse(move.moved)
        XCTAssertEqual(move.tap("e2"),.selected);XCTAssertEqual(move.tap("e4"),.moved)
        XCTAssertTrue(move.moved);XCTAssertEqual(move.made,"e2e4");XCTAssertNil(move.pieces["e2"]);XCTAssertEqual(move.pieces["e4"],"wp");XCTAssertEqual(move.pieces.count,32)
        XCTAssertEqual(move.targets(from:"d2"),[],"one move is enough");XCTAssertEqual(move.tap("d2"),.rejected)
        move.reset();XCTAssertEqual(move,Onboarding.FirstMove(),"Try Again sets the board up again")
    }
    func testTheFirstMoveCanBeDragged(){
        var move=Onboarding.FirstMove()
        XCTAssertEqual(move.drop(from:"e2",to:"e5"),.rejected);XCTAssertFalse(move.moved)
        XCTAssertEqual(move.drop(from:"g1",to:"g1"),.selected,"dropping a piece where it started picks it up, like a click");XCTAssertEqual(move.selected,"g1")
        XCTAssertEqual(move.drop(from:"g1",to:"f3"),.moved);XCTAssertEqual(move.made,"g1f3");XCTAssertEqual(move.pieces["f3"],"wn");XCTAssertNil(move.selected)
        XCTAssertEqual(move.drop(from:"e2",to:"e4"),.rejected,"one move is enough")
    }
    func testEachPlacementStartsAtTheBeginningOfItsPartOfTheCourse()throws {
        let library=try CourseLibrary(),firsts=Set(library.sections.compactMap(\.lessons.first))
        let indices=try Onboarding.Placement.allCases.map{try XCTUnwrap(Onboarding.lessonIndex($0,in:library),"\($0) names a lesson in the course")}
        for index in indices {XCTAssertTrue(firsts.contains(library.lessons[index].id),"\(library.lessons[index].id) begins a part of the course");XCTAssertFalse(library.lessons[index].isPractice)}
        XCTAssertEqual(indices.first,0,"a new learner starts at the very beginning")
        XCTAssertEqual(indices,indices.sorted());XCTAssertEqual(Set(indices).count,indices.count,"more experience starts later")
        XCTAssertEqual(Onboarding.Placement.allCases.first,.new,"the first choice, selected at the start, is the beginning")
    }
}
