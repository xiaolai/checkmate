import XCTest
import AppKit
import SwiftUI
@testable import CheckmateNative
import CheckmateCore
@testable import CheckmateDomain
@testable import CheckmateRules
@testable import CheckmateApplication

/// The bottom control bar, state by state: what shows, where, and what each control is for.
@MainActor final class ControlBarModelTests:XCTestCase {
    override func setUpWithError()throws{try isolateDataDirectory()}
    private func index(_ model:NativeModel,_ id:String)throws -> Int {try XCTUnwrap(model.learning.library.lessons.firstIndex{$0.id==id})}

    func testEveryModeFitsFiveItemsWithOnlyTimeControlsAndUnifiedVerbs() {
        for mode in ControlBarModel.Mode.allCases {
            let bar=ControlBarModel.build(mode,status:.text("Position"))
            XCTAssertLessThanOrEqual(bar.items.count,5,"\(mode)")
            XCTAssertFalse(bar.statusInCentre)
            XCTAssertFalse(bar.hasLeadingControls)
            XCTAssertLessThanOrEqual(bar.trailing.count,2)
            XCTAssertTrue(bar.trailing.allSatisfy{$0.symbol==nil && UnifiedVerb.allCases.map(\.title).contains($0.label)})
            XCTAssertTrue(bar.centre.allSatisfy{$0.symbol == .previous || $0.symbol == .next || $0.symbol == .play})
        }
    }

    func testEveryLessonStepUsesTimeNavigationWithinThatLesson()throws {
        let model=try NativeModel();defer{model.shutdown()}
        let index=try index(model,"castling")
        model.lesson(index);model.learning.pause()
        for step in model.learning.current.beats.indices {
            model.learning.seek(step:step)
            let bar=model.testBar(),count=model.learning.current.beats.count
            XCTAssertLessThanOrEqual(bar.items.count,5)
            XCTAssertEqual(bar.centre.map(\.action),[.previousStep,.playPause,.nextStep])
            XCTAssertEqual(bar.item(.previousStep)?.enabled,step>0)
            XCTAssertEqual(bar.item(.nextStep)?.enabled,step+1<count)
            XCTAssertEqual(bar.status,.text("Lesson \(index+1) · \(step+1) of \(count)"))
            XCTAssertEqual(bar.trailing.map(\.label),model.learning.attemptStep ? ["Take Back","Try Again"]:[])
        }
    }

    func testPracticeAndReviewUseTheDisplayedTimeAxis()throws {
        let model=try NativeModel();defer{model.shutdown()}
        let practice=model.testBar(voice:.on(microphone:true,canStop:true))
        XCTAssertEqual(practice.trailing.map(ControlBarView.tooltip),["Take Back (⌘Z)","New Game (⌘N)"])
        XCTAssertEqual(practice.item(.historyPrevious)?.enabled,false)
        try model.session.playWhite(from:"e2",to:"e4");model.session.cancelWork()
        XCTAssertEqual(model.testBar().item(.historyPrevious)?.enabled,true)
        model.openReview(try PGNImporter.parse(Data("1. e4 e5 *".utf8))[0])
        XCTAssertEqual(model.testBar().centre.map(\.action),[.reviewPrevious,.reviewPlayPause,.reviewNext])
        XCTAssertTrue(model.testBar().trailing.isEmpty)
    }

    /// The row decision: the centre stays centred while both sides fit beside it; a long status never forces a
    /// second row, a leading status keeps its minimum only when nothing else leads, and wide sides take two rows.
    func testRowsDependOnControlsNotOnStatusLength(){
        let lesson=ControlBarModel(status:.text(String(repeating:"long lesson name ",count:20)),centre:[ControlBarItem(action:.playPause,label:"Play")])
        XCTAssertTrue(ControlBarView.fitsOneRow(lesson,leading:0,centre:170,trailing:0,width:568),"the status shortens instead")
        XCTAssertTrue(ControlBarView.fitsOneRow(lesson,leading:0,centre:170,trailing:0,width:400),"101 pt is room enough for the status's 72 pt minimum")
        XCTAssertFalse(ControlBarView.fitsOneRow(lesson,leading:0,centre:170,trailing:0,width:300),"51 pt is not")
        var resume=lesson;resume.leading=[ControlBarItem(action:.resumeAttempt,label:"Resume Your Attempt",prominent:true)]
        XCTAssertTrue(ControlBarView.fitsOneRow(resume,leading:150,centre:170,trailing:110,width:748),"Resume does not add a row")
        var grouped=lesson;grouped.leadingGroups=resume.leading.map{[$0]}
        XCTAssertTrue(ControlBarView.fitsOneRow(grouped,leading:150,centre:170,trailing:110,width:600),"a leading group leads as much as a leading control: the status keeps no minimum")
        let practice=ControlBarModel(status:.turn(side:"w",label:"White to move"),statusInCentre:true)
        XCTAssertTrue(ControlBarView.fitsOneRow(practice,leading:95,centre:120,trailing:230,width:728))
        XCTAssertFalse(ControlBarView.fitsOneRow(practice,leading:95,centre:120,trailing:230,width:560),"wide sides take two rows")
        XCTAssertEqual(ControlBarView.rows(practice,leading:95,centre:120,trailing:230,width:560),2,"the sides fit side by side above the centre")
        XCTAssertEqual(ControlBarView.rows(practice,leading:95,centre:120,trailing:230,width:288),3,"at the narrowest each side takes its own row")
        XCTAssertEqual(ControlBarView.rows(practice,leading:95,centre:120,trailing:230,width:340),3,"95 + 230 + two gaps is 353 pt")
        XCTAssertEqual(ControlBarView.rows(practice,leading:95,centre:120,trailing:230,width:353),2)
    }
    /// Glass draws the bar's buttons, but each keeps the bordered button's footprint (8 points either side of its
    /// label, 28 high): the system glass button is 12 wider, which wrapped the practice bar at 600 points and shrank
    /// the board.
    func testBarButtonsKeepTheBorderedFootprint(){
        func size(_ view:some View)->CGSize {NSHostingView(rootView:view).fittingSize}
        let icon=AppSymbol.hint.image.frame(width:20,height:20),word=Text("New Game")
        for prominent in [false,true] {
            XCTAssertEqual(size(Button{}label:{icon}.modifier(BarButtonStyle(prominent:prominent)).controlSize(.large)),CGSize(width:36,height:28),"icon, prominent \(prominent)")
            let text=size(Button{}label:{word}.modifier(BarButtonStyle(prominent:prominent)).controlSize(.large))
            XCTAssertEqual(text.width,size(word).width+16,"text, prominent \(prominent)");XCTAssertEqual(text.height,28,"text, prominent \(prominent)")
        }
    }
    /// A prominent button's words stay white on the accent tint unless white falls under 3:1 against it, as on a
    /// yellow, orange or green accent; then they turn black.
    func testProminentWordsStayLegibleOnTheAccent(){
        func dark(_ red:Double,_ green:Double,_ blue:Double)->Bool {BarButtonStyle.darkLabel(onLinearRed:red,green:green,blue:blue)}
        XCTAssertFalse(dark(0,0.195,1),"the blue accent keeps white words");XCTAssertFalse(dark(0.235,0.03,0.42),"purple");XCTAssertFalse(dark(0.84,0.11,0.11),"red")
        XCTAssertTrue(dark(1,0.565,0),"yellow");XCTAssertTrue(dark(0.93,0.223,0.011),"orange");XCTAssertTrue(dark(0.122,0.491,0.058),"green")
        XCTAssertFalse(dark(0.28,0.28,0.28),"white against this grey is 3.2:1");XCTAssertTrue(dark(0.32,0.32,0.32),"and 2.8:1 a little lighter")
    }
    /// The board-area title stays centred on the board and uses the room it has: twice its distance to the nearer
    /// edge of the title area and never wider than the board, with no fixed 300-point cap. Out of room it ends in an
    /// ellipsis: wrapped by words into its one-line frame, "Practice · White vs Stockfish" lost its last word unmarked.
    func testTheTitleUsesTheRoomCentredOnTheBoard(){
        func room(_ centre:CGFloat,_ span:CGFloat,board:CGFloat=800)->CGFloat {BoardTitleView.room(centre:centre,span:span,board:board)}
        XCTAssertEqual(room(327,654),654,"centred in a wide title area, the whole area")
        XCTAssertEqual(room(265,654),530,"off centre, twice the distance to the nearer edge");XCTAssertEqual(room(500,654),308)
        XCTAssertEqual(room(400,900,board:400),400-Metrics.padding*2,"never wider than the board");XCTAssertEqual(room(450,900,board:100),120,"a small board still has a readable title")
        XCTAssertEqual(room(-5,300),0,"outside the area there is no room");XCTAssertEqual(room(310,300),0)
        XCTAssertEqual(BoardTitleView(frame:.zero).label.lineBreakMode,.byTruncatingTail)
    }
}
