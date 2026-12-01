import XCTest
import AppKit
@testable import CheckmateNative
import CheckmateCore
@testable import CheckmateDomain
@testable import CheckmateRules
@testable import CheckmateApplication
@testable import CheckmateMacPlatform

/// Wave 2 board and play: Flip Board everywhere (B-6), the Game menu's Hint and shortcuts (B-17), coordinates on two
/// edges (B-14), the check glow and last-move tint (B-15) and the New Game choices (B-18).
@MainActor final class BoardPlayTests:XCTestCase {
    override func setUpWithError()throws{try isolateDataDirectory()}

    /// B-6: Flip Board works in every mode, and a flip lasts while the same game, lesson or review is shown.
    func testFlipBoardWorksEverywhereAndLastsForWhatIsShown()throws {
        let model=try NativeModel(),game=GameWindow(model:model);defer{game.window?.delegate=nil;model.shutdown()}
        let flip=#selector(GameWindow.flipBoard)
        XCTAssertNil(GameWindow.networkItemEnabled(flip,network:false,game:model.network),"outside a network game the window decides")
        model.practice();model.session.cancelWork();game.refresh();XCTAssertFalse(game.board.blackAtBottom)
        XCTAssertTrue(game.validateMenuItem(NSMenuItem(title:"Flip Board",action:flip,keyEquivalent:"")),"Flip Board works in practice")
        game.flipBoard();XCTAssertTrue(game.board.blackAtBottom);game.flipBoard();XCTAssertFalse(game.board.blackAtBottom,"flipping twice turns it back")
        game.flipBoard();model.session.newGame(side:"w");model.session.cancelWork();game.refresh();XCTAssertFalse(game.board.blackAtBottom,"a new game starts from the learner's side")
        model.lesson(0);model.learning.pause();game.refresh();XCTAssertFalse(game.board.blackAtBottom)
        game.flipBoard();XCTAssertTrue(game.board.blackAtBottom,"Flip Board works in a lesson");model.learning.seek(step:1);game.refresh();XCTAssertTrue(game.board.blackAtBottom,"the flip lasts through the lesson")
    }
    /// B-17: Game ▸ Resign is offered only when resigning does something: once a move is played, until the game ends.
    func testResignIsOfferedOnlyWhenThereIsAGameToResign()throws {
        let model=try NativeModel(),game=GameWindow(model:model);defer{game.window?.delegate=nil;model.shutdown()}
        let resign={game.validateMenuItem(NSMenuItem(title:"Resign…",action:#selector(GameWindow.resign),keyEquivalent:""))}
        model.practice();model.session.cancelWork();game.refresh();XCTAssertFalse(resign(),"no move played yet")
        try model.session.playWhite(from:"e2",to:"e4");model.session.cancelWork();XCTAssertTrue(resign())
        model.session.resign();XCTAssertNotNil(model.session.state.practice.ending);XCTAssertFalse(resign(),"the game is over")
    }
    /// B-6: a review of the learner's own game opens from the learner's side; an imported game from White's.
    func testAReviewOpensFromTheLearnersSide()async throws {
        let model=try NativeModel(),game=GameWindow(model:model);defer{game.window?.delegate=nil;model.shutdown()}
        model.practice();model.session.newGame(side:"b");model.session.cancelWork()
        model.reviewCurrent();for _ in 0..<300 where !model.review.active{try await Task.sleep(for:.milliseconds(10))}
        let document=try XCTUnwrap(model.review.document);XCTAssertEqual(model.reviewLearnerSide(document),"b")
        game.refresh();XCTAssertTrue(game.board.blackAtBottom,"the learner played Black")
        game.flipBoard();XCTAssertFalse(game.board.blackAtBottom,"Flip Board works in a review")
        model.importReviewData(Data("[White \"Ana\"]\n[Black \"Ben\"]\n\n1. e4 e5 *\n".utf8))
        for _ in 0..<300 where model.review.document?.id==document.id || !model.review.active{try await Task.sleep(for:.milliseconds(10))}
        let imported=try XCTUnwrap(model.review.document);XCTAssertNil(model.reviewLearnerSide(imported));game.refresh();XCTAssertFalse(game.board.blackAtBottom,"an imported game opens from White's side")
    }
    /// B-6: the learner's side is saved with the review, so a saved review reopened after a restart opens from it.
    func testASavedReviewReopensFromTheLearnersSideAfterARestart()async throws {
        var model:NativeModel?=try NativeModel()
        model!.practice();model!.session.newGame(side:"b");model!.session.cancelWork()
        model!.reviewCurrent();for _ in 0..<300 where !model!.review.active{try await Task.sleep(for:.milliseconds(10))}
        let id=try XCTUnwrap(model!.review.document?.id);model!.saveCurrentReview()
        XCTAssertEqual(try model!.reviewStore.load(id).learnerSide,"b","the side is saved with the review");model!.shutdown();model=nil
        let restarted=try NativeModel(),game=GameWindow(model:restarted);defer{game.window?.delegate=nil;restarted.shutdown()}
        restarted.openSavedReview(id);for _ in 0..<300 where !restarted.review.active{try await Task.sleep(for:.milliseconds(10))}
        let document=try XCTUnwrap(restarted.review.document);XCTAssertEqual(restarted.reviewLearnerSide(document),"b")
        game.refresh();XCTAssertTrue(game.board.blackAtBottom,"the reopened review opens from Black's side")
    }
    /// B-6: the learner's side round-trips through the store, survives a cursor-only save, and a save written before
    /// the field existed (or with a value it cannot hold) reads as no side: White at the bottom, as before.
    func testTheReviewStoreKeepsTheLearnersSideAndReadsOldSaves()throws {
        let root=try scratchDirectory()
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let document=try PGNImporter.parse(Data("1. e4 e5 *".utf8))[0],store=ReviewStore(directory:root)
        try store.save(document,cursor:0,branches:[],learnerSide:"b");XCTAssertEqual(try ReviewStore(directory:root).load(document.id).learnerSide,"b")
        try store.save(document,cursor:1,branches:[],learnerSide:"b");let reread=try ReviewStore(directory:root).load(document.id);XCTAssertEqual(reread.learnerSide,"b");XCTAssertEqual(reread.cursor,1)
        try store.save(document,cursor:1,branches:[],learnerSide:"w");XCTAssertEqual(try ReviewStore(directory:root).load(document.id).learnerSide,"w","a changed side is written, not skipped as a cursor-only save")
        let url=root.appendingPathComponent(document.id.uuidString+".json")
        var old=try XCTUnwrap(JSONSerialization.jsonObject(with:try Data(contentsOf:url)) as? [String:Any]);old["learnerSide"]=nil
        try JSONSerialization.data(withJSONObject:old).write(to:url);XCTAssertNil(try ReviewStore(directory:root).load(document.id).learnerSide,"an old save has no side")
        old["learnerSide"]="x";try JSONSerialization.data(withJSONObject:old).write(to:url);XCTAssertNil(try ReviewStore(directory:root).load(document.id).learnerSide,"a value that is not a side is ignored")
    }
    /// B-17: Hint sits in the Game menu on ⇧⌘H, and Flip Board on ⇧⌘F; neither collides with another shortcut.
    func testTheGameMenuCarriesHintAndFlipShortcuts(){
        let menu=AppDelegate.makeGameMenu(target:nil)
        let hint=menu.items.first{$0.action == #selector(GameWindow.barHint)},flip=menu.items.first{$0.action == #selector(GameWindow.flipBoard)}
        XCTAssertEqual(hint?.title,"Hint");XCTAssertEqual(hint?.keyEquivalent,"h");XCTAssertEqual(hint?.keyEquivalentModifierMask,[.command,.shift])
        XCTAssertEqual(flip?.keyEquivalent,"f");XCTAssertEqual(flip?.keyEquivalentModifierMask,[.command,.shift])
        let keys=menu.items.filter{!$0.keyEquivalent.isEmpty}.map{"\($0.keyEquivalentModifierMask.rawValue)-\($0.keyEquivalent)"};XCTAssertEqual(keys.count,Set(keys).count,"no shortcut twice")
    }
    /// Coordinates sit inside the edge squares: file letters in the bottom-right of bottom-edge squares and rank numbers
    /// in the top-left of left-edge squares, with no outer coordinate gutter and theme-aware contrast.
    func testCoordinatesSitOnTwoEdgesCentredByMeasure(){
        let board=NSRect(x:0,y:0,width:400,height:400),size:(String)->NSSize={NSSize(width:$0=="f" ? 4:7,height:13)}
        let view=BoardView(frame:board)
        XCTAssertEqual(view.boardRect,board,"outer-margin coordinate gutter is removed")
        let labels=BoardView.coordinateLabels(board:board,blackAtBottom:false,margin:20,size:size)
        XCTAssertEqual(labels.map(\.text),["a","b","c","d","e","f","g","h","1","2","3","4","5","6","7","8"])
        for (i,label) in labels.prefix(8).enumerated(){
            let m=size(label.text),sqMinX=board.minX+CGFloat(i)*50,sqMaxX=sqMinX+50
            XCTAssertGreaterThanOrEqual(label.origin.x,sqMinX)
            XCTAssertLessThanOrEqual(label.origin.x+m.width,sqMaxX)
            XCTAssertGreaterThan(label.origin.x-sqMinX,sqMaxX-(label.origin.x+m.width),"file sits in bottom-right corner")
            XCTAssertGreaterThanOrEqual(label.origin.y,board.minY)
            XCTAssertLessThanOrEqual(label.origin.y+m.height,board.minY+50)
        }
        for (i,label) in labels.suffix(8).enumerated(){
            let m=size(label.text),sqMinY=board.minY+CGFloat(i)*50,sqMaxY=sqMinY+50
            XCTAssertGreaterThanOrEqual(label.origin.x,board.minX)
            XCTAssertLessThanOrEqual(label.origin.x+m.width,board.minX+50)
            XCTAssertLessThan(label.origin.x-board.minX,board.minX+50-(label.origin.x+m.width),"rank sits in top-left corner")
            XCTAssertGreaterThanOrEqual(label.origin.y,sqMinY)
            XCTAssertLessThanOrEqual(label.origin.y+m.height,sqMaxY)
            XCTAssertLessThan(sqMaxY-(label.origin.y+m.height),label.origin.y-sqMinY,"rank sits near top edge")
        }
        XCTAssertEqual(BoardView.coordinateLabels(board:board,blackAtBottom:true,margin:20,size:size).map(\.text),["h","g","f","e","d","c","b","a","8","7","6","5","4","3","2","1"])
    }

    func testEdgeSquareCoordinateContrastAcrossThemes(){
        func luminance(_ color:NSColor)->Double {
            let c=color.usingColorSpace(.sRGB)!;func linear(_ x:CGFloat)->Double {let v=Double(x);return v<=0.04045 ? v/12.92:pow((v+0.055)/1.055,2.4)}
            return 0.2126*linear(c.redComponent)+0.7152*linear(c.greenComponent)+0.0722*linear(c.blueComponent)
        }
        func contrast(_ a:NSColor,_ b:NSColor)->Double {let x=luminance(a),y=luminance(b);return (max(x,y)+0.05)/(min(x,y)+0.05)}
        for theme in AppSettings.themes.keys.sorted() {for dark in [false,true] {
            let p=BoardPalette.theme(theme,dark:dark)
            XCTAssertGreaterThanOrEqual(contrast(BoardView.coordinateColor(forLightSquare:true,palette:p),p.lightSquare),4.5,"\(theme) dark=\(dark) light square")
            XCTAssertGreaterThanOrEqual(contrast(BoardView.coordinateColor(forLightSquare:false,palette:p),p.darkSquare),4.5,"\(theme) dark=\(dark) dark square")
        }}
    }

    func testCriticallyDampedMotionAndWrongMoveCaption(){
        XCTAssertEqual(BoardOverlay.moveDuration,0.18,accuracy:0.0001)
        XCTAssertEqual(BoardOverlay.criticallyDamped(0),0,accuracy:0.0001)
        XCTAssertEqual(BoardOverlay.criticallyDamped(1),1,accuracy:0.0001)
        var previous=0.0
        for step in 1...10 {
            let t=Double(step)/10.0,value=BoardOverlay.criticallyDamped(t)
            XCTAssertGreaterThanOrEqual(value,previous)
            XCTAssertLessThanOrEqual(value,1.0)
            previous=value
        }
        let boardRect=NSRect(x:0,y:0,width:400,height:400)
        for sqRect in [NSRect(x:0,y:0,width:50,height:50),NSRect(x:350,y:350,width:50,height:50)] {
            let pill=BoardView.wrongMovePillRect(for:sqRect,in:boardRect,textSize:NSSize(width:120,height:16))
            XCTAssertTrue(boardRect.contains(pill),"pill stays inside the board")
        }
        let b=BoardView(frame:boardRect);b.position=["e2":"wp"]
        b.wrongMoveCaption=(square:"e4",text:"Pawns move one or two squares ahead")
        for theme in AppSettings.themes.keys.sorted() {
            b.theme=theme
            let rep=b.bitmapImageRepForCachingDisplay(in:b.bounds)
            XCTAssertNotNil(rep)
            if let rep {b.cacheDisplay(in:b.bounds,to:rep)}
        }
        let pt=b.squareRect("e2");b.mouseDown(with:mouseEvent(.leftMouseDown,NSPoint(x:pt.midX,y:pt.midY)))
        XCTAssertNil(b.wrongMoveCaption,"starting a new interaction clears the wrong-move pill")
    }

    func testPeekSpaceHoldThresholdOptionFallbackAndDoubleTap(){
        let b=BoardView(frame:NSRect(x:0,y:0,width:480,height:480))
        b.position=["e1":"wk","e2":"wp","d8":"bq"]
        var taps=0,starts=0,ends=0,doubleTaps=0
        b.onSpaceTap={taps+=1}
        b.onPeekHoldStart={starts+=1}
        b.onPeekHoldEnd={ends+=1}
        b.onDoubleTapBoard={doubleTaps+=1}

        func space(_ type:NSEvent.EventType,time:TimeInterval,repeat isRepeat:Bool=false)->NSEvent {
            NSEvent.keyEvent(with:type,location:.zero,modifierFlags:[],timestamp:time,windowNumber:0,context:nil,characters:" ",charactersIgnoringModifiers:" ",isARepeat:isRepeat,keyCode:49)!
        }
        // Quick Space tap (< 200ms) -> onSpaceTap only.
        b.keyDown(with:space(.keyDown,time:10.0))
        b.keyDown(with:space(.keyDown,time:10.05,repeat:true))
        b.keyUp(with:space(.keyUp,time:10.08))
        XCTAssertEqual(taps,1);XCTAssertEqual(starts,0);XCTAssertEqual(ends,0)

        // Held Space (>= 200ms) -> onPeekHoldStart, then onPeekHoldEnd on release.
        b.keyDown(with:space(.keyDown,time:20.0))
        b.keyDown(with:space(.keyDown,time:20.15,repeat:true))
        b.keyUp(with:space(.keyUp,time:20.25))
        XCTAssertEqual(taps,1);XCTAssertEqual(starts,1);XCTAssertEqual(ends,1)

        // Option fallback only fires when peekFallbackOption is true.
        func flags(_ mods:NSEvent.ModifierFlags)->NSEvent {
            NSEvent.keyEvent(with:.flagsChanged,location:.zero,modifierFlags:mods,timestamp:30.0,windowNumber:0,context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:58)!
        }
        b.flagsChanged(with:flags(.option));b.flagsChanged(with:flags([]))
        XCTAssertEqual(starts,1);XCTAssertEqual(ends,1)
        b.peekFallbackOption=true
        b.flagsChanged(with:flags(.option));XCTAssertTrue(b.isPeekHoldActive);XCTAssertEqual(starts,2)
        b.flagsChanged(with:flags([]));XCTAssertFalse(b.isPeekHoldActive);XCTAssertEqual(ends,2)

        // Double-tap / double-click triggers onDoubleTapBoard.
        let sq=b.squareRect("e2"),pt=NSPoint(x:sq.midX,y:sq.midY)
        b.mouseDown(with:NSEvent.mouseEvent(with:.leftMouseDown,location:pt,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:2,pressure:1)!)
        b.mouseUp(with:NSEvent.mouseEvent(with:.leftMouseUp,location:pt,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:2,pressure:1)!)
        XCTAssertEqual(doubleTaps,1)

        // Peek threat glow, rays, ghost pieces, and peek arrows render cleanly across themes.
        b.peekThreats=["e2","e4"]
        b.peekThreatRays=[("d8","e2")]
        b.peekGhostPieces=[(piece:"wn",square:"f3",alpha:BoardOverlay.ghostPieceAlpha)]
        b.peekArrows=[["g1","f3"]]
        for theme in AppSettings.themes.keys.sorted() {
            b.theme=theme
            let rep=b.bitmapImageRepForCachingDisplay(in:b.bounds)
            XCTAssertNotNil(rep)
            if let rep {b.cacheDisplay(in:b.bounds,to:rep)}
        }
    }
    /// B-15: the check glow is saturated and its ring stands out from the glow and the square; the last-move tint is
    /// a hue that is plainly visible, and pieces stay readable on it, in every board theme.
    func testCheckGlowAndLastMoveTintHaveContrastInEveryTheme(){
        func luminance(_ color:NSColor)->Double {
            let c=color.usingColorSpace(.sRGB)!;func linear(_ x:CGFloat)->Double {let v=Double(x);return v<=0.04045 ? v/12.92:pow((v+0.055)/1.055,2.4)}
            return 0.2126*linear(c.redComponent)+0.7152*linear(c.greenComponent)+0.0722*linear(c.blueComponent)
        }
        func contrast(_ a:NSColor,_ b:NSColor)->Double {let x=luminance(a),y=luminance(b);return (max(x,y)+0.05)/(min(x,y)+0.05)}
        func over(_ base:NSColor,_ top:NSColor,_ alpha:CGFloat)->NSColor {let b=base.usingColorSpace(.sRGB)!,t=top.usingColorSpace(.sRGB)!;return NSColor(srgbRed:b.redComponent*(1-alpha)+t.redComponent*alpha,green:b.greenComponent*(1-alpha)+t.greenComponent*alpha,blue:b.blueComponent*(1-alpha)+t.blueComponent*alpha,alpha:1)}
        func distance(_ a:NSColor,_ b:NSColor)->CGFloat {let x=a.usingColorSpace(.sRGB)!,y=b.usingColorSpace(.sRGB)!;return sqrt(pow(x.redComponent-y.redComponent,2)+pow(x.greenComponent-y.greenComponent,2)+pow(x.blueComponent-y.blueComponent,2))}
        XCTAssertGreaterThanOrEqual(BoardPalette.check.usingColorSpace(.sRGB)!.saturationComponent,0.8,"the check glow is saturated")
        XCTAssertGreaterThan(BoardOverlay.checkGlow,BoardOverlay.annotationFill,"stronger than an ordinary mark")
        // Studio Light, Studio Dark, High Contrast and High Contrast in a dark window.
        XCTAssertEqual(AppSettings.themes.keys.sorted(),["eink","studio"])
        for theme in AppSettings.themes.keys.sorted() {for dark in [false,true] {
            let p=BoardPalette.theme(theme,dark:dark),name="\(theme), dark \(dark)"
            for square in [p.lightSquare,p.darkSquare] {
                XCTAssertGreaterThanOrEqual(contrast(BoardPalette.checkRing,square),3,"\(name): the check ring against the square")
                XCTAssertGreaterThanOrEqual(contrast(BoardPalette.checkRing,over(square,BoardPalette.check,BoardOverlay.checkGlow)),3,"\(name): the check ring against its glow")
                let tinted=over(square,BoardPalette.lastMove,BoardOverlay.lastMoveTint)
                XCTAssertGreaterThanOrEqual(distance(tinted,square),0.15,"\(name): the last move is plainly tinted")
                XCTAssertGreaterThanOrEqual(contrast(BoardPalette.darkPiece,tinted),4.5,"\(name): a black piece stays readable on the tint")
                XCTAssertGreaterThanOrEqual(contrast(BoardPalette.pieceOutline,tinted),4.5,"\(name): a white piece's outline stays readable on the tint")
            }
        }}
    }
    /// The Studio kit: three sounds, each for one kind of move, every one audible and short; the owned-position chime is
    /// its own sound; and nothing plays in automation or with move sounds off.
    func testStudioSoundKitClassifiesMovesAndStaysSilentInAutomation(){
        func record(_ san:String,captured:String?=nil,flags:String="n")->MoveRecord {MoveRecord(color:"w",from:"e2",to:"e4",piece:"p",flags:flags,san:san,before:"",after:"",captured:captured,promotion:nil)}
        XCTAssertEqual(StudioSound.of(record("e4")),.place);XCTAssertEqual(StudioSound.of(record("O-O",flags:"k")),.place,"castling places")
        XCTAssertEqual(StudioSound.of(record("exd5",captured:"p",flags:"c")),.capture)
        XCTAssertEqual(StudioSound.of(record("Bb5+")),.check);XCTAssertEqual(StudioSound.of(record("Qxf7#",captured:"p",flags:"c")),.check,"check and mate outrank a capture")
        let kits=StudioSound.allCases.map(\.tones)+[StudioSound.undoTones,StudioSound.ownedChime]
        XCTAssertEqual(Set(kits.map{$0.map{"\($0.from)-\($0.wave)"}}).count,kits.count,"every sound is distinct")
        for tones in kits {
            XCTAssertFalse(tones.isEmpty);XCTAssertLessThanOrEqual(tones.map{$0.at+$0.duration}.max() ?? 0,1,"short")
            let data=NativeAudio.wave(tones),samples=stride(from:44,to:data.count-1,by:2).map{Int16(bitPattern:UInt16(data[$0])|UInt16(data[$0+1])<<8)}
            XCTAssertEqual(data.prefix(4),Data("RIFF".utf8));let peak=samples.map{abs(Int($0))}.max() ?? 0
            XCTAssertGreaterThan(peak,300,"audible");XCTAssertLessThan(peak,Int(Int16.max)/4,"well clear of clipping")
        }
        for wave in ["wood","chime"] {XCTAssertTrue((0..<2000).allSatisfy{abs(NativeAudio.sample(wave,phase:Double($0)*0.01,time:Double($0)/24000))<=1},"\(wave) stays in range")}
        var settings=AppSettings();settings.effectsVolume=1
        XCTAssertFalse(NativeAudio(automation:true,scores:[:]).playPositionOwnedChime(settings:settings),"automation never plays")
        settings.moveSounds=false;XCTAssertFalse(NativeAudio(automation:false,scores:[:]).playPositionOwnedChime(settings:settings),"sounds off")
        settings.moveSounds=true;settings.effectsVolume=0;XCTAssertFalse(NativeAudio(automation:false,scores:[:]).playPositionOwnedChime(settings:settings),"muted")
    }
    /// B-18: the New Game sheet offers White, Black or a random side, and the opponent strengths Settings offers.
    func testNewGameChoicesOfferRandomSideAndStrength(){
        XCTAssertEqual(NewGameChoices.sides.map(\.title),["Play as White","Play as Black","Random Side"])
        XCTAssertEqual(NewGameChoices.side(at:0){true},"w");XCTAssertEqual(NewGameChoices.side(at:1){true},"b")
        XCTAssertEqual(NewGameChoices.side(at:2){true},"w");XCTAssertEqual(NewGameChoices.side(at:2){false},"b")
        let titles=NewGameChoices.strengths.map(\.title),tags=NewGameChoices.strengths.map(\.tag)
        XCTAssertEqual(Array(tags.suffix(3)),["gentle","club","custom"]);XCTAssertEqual(Array(titles.suffix(3)),["Gentle","Club","Keep Custom Settings"])
        XCTAssertEqual(tags.contains("first_steps"),ReviewRolloutPolicy.beginnerOpponentEnabled)
        var settings=AppSettings();settings.opponentPreset="club";XCTAssertEqual(NewGameChoices.strengths[NewGameChoices.strengthIndex(settings)].tag,"club")
        settings.opponentPreset="first_steps";XCTAssertEqual(NewGameChoices.strengths[NewGameChoices.strengthIndex(settings)].tag,ReviewRolloutPolicy.beginnerOpponentEnabled ? "first_steps":"custom")
    }
}
