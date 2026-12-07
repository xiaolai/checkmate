import AppKit
import Combine
import SwiftUI
import CheckmateCore

/// The first-run welcome's state (L-20): where the learner chose to start, then a first move made on a real board. The
/// voice coach is offered later, after the first lesson (`PostLessonVoiceOffer`), and set up only through the model's
/// consent question, never connected from here directly.
@MainActor final class OnboardingFlow:ObservableObject {
    @Published private(set) var step:Onboarding.Step
    @Published var placement:Onboarding.Placement = .new
    @Published private(set) var firstMove=Onboarding.FirstMove()
    /// What the learner's last click or drag on the first-move board did; nil before the first one.
    @Published private(set) var lastOutcome:Onboarding.FirstMove.Outcome?
    let model:NativeModel
    private let close:()->Void
    init(model:NativeModel,step:Onboarding.Step = .placement,close:@escaping ()->Void){self.model=model;self.step=step;self.close=close}
    func next(){if let next=step.next{step=next}}
    func back(){if let previous=step.previous{step=previous}}
    func skip(){remember();close()}
    /// Closes the welcome and opens the placed lesson.
    func start(){
        remember();close()
        guard let index=Onboarding.lessonIndex(placement,in:model.learning.library) else{model.storageError=String(localized:"This lesson could not be opened. Nothing was changed.",bundle:.checkmate);return}
        model.lesson(index)
    }
    /// The welcome shows only while the data folder holds no saved progress, so answering it saves now rather than at
    /// quit: a force quit or crash after Skip must not bring it back.
    private func remember(){do{try model.store.save(model.session.state)}catch{NativeLog.storage.error("Saving after the welcome failed");model.storageError=NativeModel.progressSaveFailure}}
    /// A click on a square of the first-move board.
    func tap(_ square:String){lastOutcome=firstMove.tap(square)}
    /// A drag on the first-move board, from one square to another.
    func drop(from:String,to:String){lastOutcome=firstMove.drop(from:from,to:to)}
    /// Sets the first-move board up again.
    func retryFirstMove(){firstMove.reset();lastOutcome=nil}
    /// The lesson starts once the first move is made; Skip is always there.
    var canStart:Bool {firstMove.moved}
    /// One short line under the first-move board, following what the learner just did.
    var firstMoveFeedback:String {
        if firstMove.moved {return String(localized:"Nice move! Your first lesson is ready.",bundle:.checkmate)}
        switch lastOutcome {
        case .selected?:return String(localized:"Now click a highlighted square.",bundle:.checkmate)
        case .rejected?:return String(localized:"That piece can’t move yet. Try a pawn or a knight.",bundle:.checkmate)
        default:return String(localized:"Click a pawn or a knight, then a highlighted square.",bundle:.checkmate)
        }
    }
    /// The Settings pane's way in: the consent question first, then the connection.
    func setUpVoice(){model.connectVoice()}
    /// Closes the voice offer; declining it changes nothing.
    func finishVoiceOffer(){close()}
    var lessonTitle:String {Onboarding.lessonIndex(placement,in:model.learning.library).map{model.learning.library.lessons[$0].title} ?? ""}
    var voiceLanguage:Binding<String> {model.session.binding(\.voiceLanguage)}
}

struct OnboardingSheet:View {
    @ObservedObject var flow:OnboardingFlow
    @ObservedObject var voice:VoiceCoach
    var body:some View {
        VStack(alignment:.leading,spacing:Metrics.sectionGap) {
            switch flow.step {
            case .placement:
                Text("Welcome to Checkmate").sectionHeading(.title2.bold())
                Text("Where would you like to start?").font(.headline)
                Picker("Where to start",selection:$flow.placement){ForEach(Onboarding.Placement.allCases,id:\.self){Text($0.title).tag($0)}}.pickerStyle(.radioGroup).labelsHidden().accessibilityIdentifier("onboarding-placement")
                Text("You can open any lesson from the sidebar at any time.").font(.caption).foregroundStyle(.secondary)
            case .firstMove:
                Text("Your first move").sectionHeading(.title2.bold())
                FirstMoveBoard(flow:flow,theme:flow.model.session.state.settings.boardTheme)
                HStack {
                    Text(flow.firstMoveFeedback).fixedSize(horizontal:false,vertical:true).accessibilityIdentifier("onboarding-first-move-feedback")
                    Spacer(minLength:0)
                    if flow.firstMove.moved {Button(UnifiedVerb.tryAgain.title){flow.retryFirstMove()}.accessibilityIdentifier("onboarding-try-again")}
                }
                Text("Your first lesson: \(flow.lessonTitle)").accessibilityIdentifier("onboarding-first-lesson")
            case .postLessonVoiceOffer:
                Text("First lesson complete").sectionHeading(.title2.bold())
                Text("A voice coach can talk with you about your moves while you practice.").fixedSize(horizontal:false,vertical:true)
                Picker("Voice coach language",selection:flow.voiceLanguage){ForEach(AppSettings.languages.keys.sorted(),id:\.self){Text(AppSettings.languages[$0]!).tag($0)}}.accessibilityIdentifier("onboarding-voice-language")
                Text("It is optional. You can set it up later in Settings.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                if voice.connected || voice.connecting {Text(voice.status).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("onboarding-voice-status")}
                else {Button("Set Up the Voice Coach…"){flow.setUpVoice()}.accessibilityIdentifier("onboarding-voice-setup")}
            }
            HStack {
                if flow.step == .postLessonVoiceOffer {
                    Spacer()
                    if voice.connected || voice.connecting {Button("Done"){flow.finishVoiceOffer()}.keyboardShortcut(.defaultAction).accessibilityIdentifier("onboarding-voice-done")}
                    else {Button("Not Now"){flow.finishVoiceOffer()}.keyboardShortcut(.cancelAction).accessibilityIdentifier("onboarding-voice-later")}
                } else {
                    Button("Skip"){flow.skip()}.accessibilityIdentifier("onboarding-skip")
                    Spacer()
                    if flow.step.previous != nil {Button("Back"){flow.back()}.accessibilityIdentifier("onboarding-back")}
                    if flow.step.next != nil {Button("Continue"){flow.next()}.keyboardShortcut(.defaultAction).accessibilityIdentifier("onboarding-continue")}
                    else {Button("Start Lesson"){flow.start()}.keyboardShortcut(.defaultAction).disabled(!flow.canStart).accessibilityIdentifier("onboarding-start")}
                }
            }
        }.padding(Metrics.sheetGenerousPadding).frame(width:460,alignment:.leading)
    }
}

/// The welcome's board: the starting position, White to move. A click picks up a pawn or knight and a second click puts
/// it down; a drag does both. Each square is also a button for VoiceOver.
struct FirstMoveBoard:View {
    @ObservedObject var flow:OnboardingFlow
    let theme:String
    @Environment(\.colorScheme) private var scheme
    /// The piece being dragged: the square it left and where the pointer is.
    @State private var dragging:(from:String,location:CGPoint)?
    static let side:CGFloat=30
    /// A drag shorter than this is a click.
    static let clickTolerance:CGFloat=side/3
    /// The square under `point`, measured from the board's top-left corner with White at the bottom; nil off the board.
    static func square(at point:CGPoint)->String? {
        guard point.x>=0,point.y>=0 else{return nil}
        let file=Int(point.x/side),row=Int(point.y/side)
        guard file<8,row<8 else{return nil}
        return Onboarding.FirstMove.files[file]+String(8-row)
    }
    var body:some View {
        let palette=BoardPalette.theme(theme,dark:scheme == .dark),move=flow.firstMove
        let targets=(move.selected ?? dragging?.from).map{move.targets(from:$0)} ?? []
        Grid(horizontalSpacing:0,verticalSpacing:0){
            ForEach(0..<8,id:\.self){row in GridRow{ForEach(0..<8,id:\.self){file in
                cell(Onboarding.FirstMove.files[file]+String(8-row),light:(row+file)%2==0,palette:palette,targets:targets)
            }}}
        }
        .fixedSize()
        .overlay(alignment:.topLeading){
            if let dragging,let piece=move.pieces[dragging.from] {
                Image(nsImage:PieceArtwork.image(piece,side:Self.side)).position(dragging.location).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:0)
            .onChanged{value in
                guard let from=Self.square(at:value.startLocation),!flow.firstMove.targets(from:from).isEmpty,Self.distance(value.translation)>=Self.clickTolerance else{return}
                dragging=(from,value.location)
            }
            .onEnded{value in
                dragging=nil
                guard let from=Self.square(at:value.startLocation) else{return}
                if Self.distance(value.translation)<Self.clickTolerance {flow.tap(from)}
                else if let to=Self.square(at:value.location) {flow.drop(from:from,to:to)}
            })
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("onboarding-board")
    }
    private static func distance(_ size:CGSize)->CGFloat {(size.width*size.width+size.height*size.height).squareRoot()}
    private func cell(_ square:String,light:Bool,palette:BoardPalette,targets:[String])->some View {
        let move=flow.firstMove,piece=move.pieces[square]
        return ZStack{
            Rectangle().fill(Color(nsColor:light ? palette.lightSquare:palette.darkSquare))
            if move.selected == square {Rectangle().fill(Color.accentColor.opacity(0.35))}
            if targets.contains(square) {Circle().fill(Color.accentColor.opacity(0.6)).frame(width:Self.side*0.34,height:Self.side*0.34)}
            if let piece,dragging?.from != square {Image(nsImage:PieceArtwork.image(piece,side:Self.side))}
        }
        .frame(width:Self.side,height:Self.side)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(square)
        .accessibilityValue(piece.map{PieceName.listed(String($0.prefix(1)),String($0.suffix(1)))} ?? "")
        .accessibilityAddTraits(move.selected == square ? [.isButton,.isSelected]:.isButton)
        .accessibilityAction{flow.tap(square)}
        .accessibilityIdentifier("onboarding-square-"+square)
    }
}

/// Offers the voice coach once, right after the learner's first lesson is complete (`Onboarding.offersVoice`). It is
/// armed by the welcome and keeps itself alive until it has offered or the moment has passed.
@MainActor final class PostLessonVoiceOffer {
    private static var armed:[ObjectIdentifier:PostLessonVoiceOffer]=[:]
    private let voiceActive:()->Bool,silent:Bool,present:()->Void
    private var observation:AnyCancellable?
    private(set) var offered=false
    /// Set once the offer is made or withdrawn; nothing after that is considered.
    private(set) var finished=false
    init(completedLessons:AnyPublisher<Int,Never>,voiceActive:@escaping ()->Bool,silent:Bool,present:@escaping ()->Void){
        self.voiceActive=voiceActive;self.silent=silent;self.present=present
        observation=completedLessons.removeDuplicates().sink{[weak self] count in self?.lessonsCompleted(count)}
    }
    /// Decides on a new count of completed lessons; past the first lesson the offer is withdrawn for good.
    func lessonsCompleted(_ count:Int){
        guard !finished else{return}
        if Onboarding.offersVoice(completedLessons:count,voiceActive:voiceActive(),silent:silent) {offered=true;disarm();present()}
        else if count>1 {disarm()}
    }
    private func disarm(){finished=true;observation=nil;Self.armed[ObjectIdentifier(self)]=nil}
    /// Watches `model`'s course until the first lesson is complete. The offer is deferred to the next turn of the run loop,
    /// so it never opens in the middle of the change that completed the lesson.
    @discardableResult static func arm(model:NativeModel,silent:Bool,present:@escaping ()->Void)->PostLessonVoiceOffer {
        let completed=model.session.$state.map{$0.course.completed.count}.receive(on:RunLoop.main).eraseToAnyPublisher()
        let offer=PostLessonVoiceOffer(completedLessons:completed,voiceActive:{[weak model] in model.map{$0.voice.connected || $0.voice.connecting} ?? true},silent:silent,present:present)
        if !offer.finished {armed[ObjectIdentifier(offer)]=offer}
        return offer
    }
}

extension GameWindow {
    /// Shows the first-run welcome as a sheet on the game window; it closes itself when started or skipped. From here
    /// on the voice coach is offered once, after the first lesson.
    func showOnboarding(){
        presentOnboarding(step:.placement,title:String(localized:"Welcome to Checkmate",bundle:.checkmate))
        // A run that asked for the welcome may see the offer too; otherwise a silent run never does.
        PostLessonVoiceOffer.arm(model:model,silent:NativePolicy.silent && !CommandLine.arguments.contains("--onboarding")){[weak self] in self?.showVoiceOffer()}
    }
    /// Offers the voice coach as a sheet on the game window; Not Now closes it and changes nothing.
    func showVoiceOffer(){presentOnboarding(step:.postLessonVoiceOffer,title:String(localized:"Voice Coach",bundle:.checkmate))}
    private func presentOnboarding(step:Onboarding.Step,title:String){
        guard let window else{return}
        var sheet:NSWindow?
        let flow=OnboardingFlow(model:model,step:step){[weak window] in if let sheet{window?.endSheet(sheet)};sheet=nil}
        let host=NSHostingController(rootView:OnboardingSheet(flow:flow,voice:model.voice))
        let made=NSWindow(contentViewController:host);made.identifier=NSUserInterfaceItemIdentifier("onboarding");made.title=title
        sheet=made;window.beginSheet(made)
    }
}
