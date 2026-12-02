import CheckmateTestSupport
import XCTest
import AppKit
import Combine
@testable import CheckmateNative
import CheckmateCore
@testable import CheckmateDomain
@testable import CheckmateApplication

/// The first-run welcome (L-20): placement, then a first move on a real board, then the first lesson. The voice coach is
/// offered after that lesson, and set up only through the consent question.
@MainActor final class OnboardingFlowTests:XCTestCase {
    private var directory:URL!
    override func setUpWithError()throws{directory=try isolateDataDirectory()}
    func testTheStepsMoveBothWaysAndStartThePlacedLesson()throws {
        let model=try NativeModel();defer{model.shutdown()}
        var closed=0;let flow=OnboardingFlow(model:model){closed+=1}
        XCTAssertEqual(flow.step,.placement,"the welcome opens on where to start, not on the voice coach");XCTAssertEqual(flow.placement,.new)
        flow.back();XCTAssertEqual(flow.step,.placement,"the first step has nothing before it");flow.placement = .knowsMoves
        flow.next();XCTAssertEqual(flow.step,.firstMove);flow.next();XCTAssertEqual(flow.step,.firstMove,"the last step ends only by starting or skipping")
        flow.back();XCTAssertEqual(flow.step,.placement);flow.next()
        XCTAssertFalse(flow.canStart,"the lesson waits for the first move")
        flow.tap("e2");XCTAssertEqual(flow.lastOutcome,.selected);flow.tap("e4");XCTAssertEqual(flow.lastOutcome,.moved)
        XCTAssertTrue(flow.canStart);XCTAssertEqual(flow.firstMove.made,"e2e4")
        flow.start()
        XCTAssertEqual(closed,1)
        XCTAssertEqual(model.learning.lessonIndex,Onboarding.lessonIndex(.knowsMoves,in:model.learning.library),"the first move is made in the placed lesson")
    }
    func testSkippingClosesAndChangesNothing()throws {
        let model=try NativeModel();defer{model.shutdown()}
        let before=model.learning.lessonIndex,settings=model.session.state.settings
        var closed=0;let flow=OnboardingFlow(model:model){closed+=1}
        flow.next();flow.placement = .knowsRules;flow.skip()
        XCTAssertEqual(closed,1);XCTAssertEqual(model.learning.lessonIndex,before);XCTAssertEqual(model.session.state.settings,settings)
    }
    /// What the next launch decides, read from the data folder the way the app reads it before its model loads.
    private func welcomedOnLaunch()throws->Bool {Onboarding.shows(firstRun:try !StateStore(directory:directory).hasSavedProgress(),silent:false,requested:false)}
    func testStartingOrSkippingIsRememberedAtOnceAndAcrossLaunches()throws {
        for start in [true,false] {
            try? FileManager.default.removeItem(at:directory)
            XCTAssertTrue(try welcomedOnLaunch(),"an empty data folder is a first run")
            let model=try NativeModel();let flow=OnboardingFlow(model:model){}
            if start {flow.start()} else {flow.skip()}
            XCTAssertFalse(try welcomedOnLaunch(),"\(start ? "starting":"skipping") is saved at once, so even a force quit does not bring the welcome back")
            XCTAssertNil(model.storageError);model.shutdown()
            let again=try NativeModel();again.shutdown()
            XCTAssertFalse(try welcomedOnLaunch(),"a relaunch reading the same folder does not welcome the learner again")
        }
    }
    func testAnExistingLearnersOldSaveNeverShowsTheWelcome()throws {
        try StateStore(directory:directory).save(ApplicationState())
        XCTAssertFalse(try welcomedOnLaunch(),"a save from before the welcome existed means the learner has been here before")
        let model=try NativeModel();model.shutdown()
        XCTAssertFalse(try welcomedOnLaunch())
    }
    func testTheFirstMoveBoardAnswersEveryClickAndCanBeReset()throws {
        let model=try NativeModel();defer{model.shutdown()}
        let flow=OnboardingFlow(model:model,step:.firstMove){}
        var lines=[flow.firstMoveFeedback]
        flow.tap("e1");XCTAssertEqual(flow.lastOutcome,.rejected);lines.append(flow.firstMoveFeedback)
        flow.drop(from:"g1",to:"g1");XCTAssertEqual(flow.lastOutcome,.selected);lines.append(flow.firstMoveFeedback)
        flow.drop(from:"g1",to:"f3");XCTAssertTrue(flow.canStart);lines.append(flow.firstMoveFeedback)
        XCTAssertEqual(Set(lines).count,4,"each moment has its own line")
        for line in lines {XCTAssertTrue(CopyGuide.isShortFeedback(line),line);XCTAssertTrue(CopyDenylist.isClean(line),line)}
        flow.retryFirstMove();XCTAssertFalse(flow.canStart);XCTAssertNil(flow.lastOutcome);XCTAssertEqual(flow.firstMove,Onboarding.FirstMove())
    }
    func testTheFirstMoveBoardMapsPointsToSquaresWithWhiteAtTheBottom(){
        let side=FirstMoveBoard.side
        XCTAssertEqual(FirstMoveBoard.square(at:CGPoint(x:1,y:1)),"a8")
        XCTAssertEqual(FirstMoveBoard.square(at:CGPoint(x:side*8-1,y:side*8-1)),"h1")
        XCTAssertEqual(FirstMoveBoard.square(at:CGPoint(x:side*4.5,y:side*6.5)),"e2")
        XCTAssertNil(FirstMoveBoard.square(at:CGPoint(x:-1,y:10)));XCTAssertNil(FirstMoveBoard.square(at:CGPoint(x:10,y:side*8)),"off the board is no square")
    }
    func testTheVoiceOfferOpensOnceAfterTheFirstLessonOnly(){
        let completed=PassthroughSubject<Int,Never>()
        var shown=0,active=false
        let offer=PostLessonVoiceOffer(completedLessons:completed.eraseToAnyPublisher(),voiceActive:{active},silent:false){shown+=1}
        completed.send(0);XCTAssertEqual(shown,0,"never before a lesson is complete")
        completed.send(1);XCTAssertEqual(shown,1);XCTAssertTrue(offer.offered)
        completed.send(0);completed.send(1);XCTAssertEqual(shown,1,"only once")
        let busy=PostLessonVoiceOffer(completedLessons:completed.eraseToAnyPublisher(),voiceActive:{active},silent:false){shown+=1}
        active=true;completed.send(1);XCTAssertEqual(shown,1,"not when the coach is already on");XCTAssertFalse(busy.offered)
        active=false;completed.send(2);completed.send(1);XCTAssertEqual(shown,1,"past the first lesson the moment has gone");XCTAssertTrue(busy.finished)
        let silent=PostLessonVoiceOffer(completedLessons:completed.eraseToAnyPublisher(),voiceActive:{false},silent:true){shown+=1}
        completed.send(1);XCTAssertEqual(shown,1,"never in a silent run");XCTAssertFalse(silent.offered)
    }
    func testVoiceIsSetUpOnlyThroughTheConsentQuestion()throws {
        let model=try NativeModel();defer{model.shutdown()}
        var asked=0;model.askVoiceConsent={_,reply in asked+=1;reply(.cancel)}
        var closed=0;let flow=OnboardingFlow(model:model,step:.postLessonVoiceOffer){closed+=1}
        XCTAssertNil(flow.step.next);XCTAssertNil(flow.step.previous)
        flow.setUpVoice()
        XCTAssertEqual(asked,1,"setting up the voice coach asks the consent question first")
        XCTAssertFalse(model.session.state.settings.voiceConsent);XCTAssertFalse(model.voice.connected || model.voice.connecting,"Cancel connects nothing")
        flow.finishVoiceOffer();XCTAssertEqual(closed,1,"Not Now closes the offer")
    }
}
