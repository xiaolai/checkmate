import SwiftUI
import CheckmateCore
/// The sidebar row for an activity. The workspace, an unsaved review and each saved review are separate rows, so
/// choosing Review game from an open review is a real selection change (RV-12).
enum SidebarSelection {
    static func tag(_ activity:Activity,saved:Set<UUID>,lessonIndex:Int)->String {
        if let visit=activity.review{guard let document=visit.document else{return "review"};return saved.contains(document) ? "review:"+document.uuidString:"review:draft"}
        switch activity.place {case .practice:return "practice";case .puzzleLibrary,.puzzle:return "puzzles";case .lesson:return "lesson:\(lessonIndex)";case .miniGame(let index,_,_):return index==nil ? "training":"lesson:\(lessonIndex)";case .trainingLibrary,.training:return "training";case .network:return "network"}
    }
    /// How many saved reviews the sidebar lists.
    static let recentLimit=8
    /// The most recent saved reviews, plus the one open when it is older, so the open review's row is always there.
    static func recentReviews(_ reviews:[ReviewIndexEntry],open:UUID?)->[ReviewIndexEntry] {
        let recent=Array(reviews.prefix(recentLimit))
        guard let open,!recent.contains(where:{$0.id==open}),let entry=reviews.first(where:{$0.id==open}) else{return recent}
        return recent+[entry]
    }
    /// Each mini-game whose lesson is in the course, in the course's order, with that lesson.
    static func miniGames(_ library:CourseLibrary)->[(kind:MiniGameKind,lesson:Int)] {
        library.lessons.indices.flatMap{index in MiniGameKind.available(lessonID:library.lessons[index].id).map{(kind:$0,lesson:index)}}
    }
    /// "Network game · your move" under Play on Network while the learner is elsewhere, Review included (LAN-play D9).
    @MainActor static func networkBadge(_ activity:Activity,_ network:NetworkGameController)->String? {activity == .at(.network) ? nil:network.badge}
}
struct SidebarContent:View {
    @ObservedObject var model:NativeModel

    static func lessonValue(status:String,here:Bool,closedReason:String?)->String {
        let value=here ? String(localized:"\(status), continue here",bundle:.checkmate,comment:"A lesson's status, then that the learner continues from it"):status
        return closedReason.map{String(localized:"\(value). \($0)",bundle:.checkmate,comment:"A lesson's status, then why it is closed")} ?? value
    }
    private var placeSelection:Binding<AppPlace?> {
        Binding(
            get:{model.placePage},
            set:{if let place=$0 {model.selectPlace(place)}}
        )
    }
    var body:some View {
        List(selection:placeSelection) {
            Section {
                ForEach(AppPlace.allCases) {place in
                    Button {model.selectPlace(place)} label: {
                        Label(place.title,symbol:place.symbol)
                            .frame(maxWidth:.infinity,alignment:.leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .tag(place)
                    .accessibilityIdentifier("sidebar-"+place.rawValue)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge:.top,spacing:0) {
            Button {model.profileSheetPresented=true} label: {
                HStack(spacing:Metrics.smallGap) {
                    AppSymbol.avatar(model.activeProfile.avatar).image
                        .font(.title3)
                        .foregroundStyle(model.activeProfile.mode == .kid ? Color.orange:Color.accentColor)
                        .accessibilityHidden(true)
                    VStack(alignment:.leading,spacing:1) {
                        Text(model.activeProfile.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(model.activeProfile.mode.title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength:Metrics.tightGap)
                    AppSymbol.profileSwitch.image.font(.caption2).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .padding(.horizontal,Metrics.controlHorizontalPadding)
                .padding(.vertical,Metrics.rowVerticalPadding)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityHint(String(localized:"Switch learner profile",bundle:.checkmate))
            .accessibilityIdentifier("sidebar-profile-switcher")
            .sheet(isPresented:$model.profileSheetPresented) {ProfileSwitcherSheet(model:model)}
        }
        .safeAreaInset(edge:.bottom,spacing:0) {
            VStack(alignment:.leading,spacing:Metrics.smallGap) {
                Button {model.openPlaySheet()} label: {
                    HStack(spacing:Metrics.compactGap) {
                        AppSymbol.play.image.accessibilityHidden(true)
                        Text("Play")
                    }
                    .frame(maxWidth:.infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.fairness.engineHelpAllowed)
                .accessibilityIdentifier("sidebar-play")

                Button {model.openPalette()} label: {
                    HStack {
                        Label(String(localized:"Command Palette",bundle:.checkmate),symbol:.search)
                        Spacer()
                        Text(verbatim:"⌘K").foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("sidebar-command-palette")
            }
            .padding(.horizontal,Metrics.cardPadding)
            .padding(.vertical,Metrics.cardPadding)
        }
        .overlay(alignment:.bottom) {
            if model.importingReview {
                VStack {
                    ProgressView("Loading review…")
                    Button("Cancel Import") {model.cancelReviewImport()}
                }
                .padding()
                .background(.regularMaterial)
            }
        }
    }
}
struct DetailContent:View {
    @ObservedObject var session:GameSession
    @ObservedObject var learning:LearningPlayer
    @ObservedObject var model:NativeModel
    @ObservedObject var voice:VoiceCoach
    @ObservedObject var relationships:RelationshipController
    let history:PracticeHistory
    let inspect:(RelationshipMode)->Void
    /// The practice drawer's heading, from the game shown: its result once it is over, Stockfish thinking, or whose move it is.
    @MainActor static func practiceHeading(_ s:GameSession)->String {practiceHeading(result:s.finished ? s.state.practice.ending?.result ?? s.rules.ending?.result ?? "*":nil,learner:s.humanSide,thinking:s.busyReason == .opponent,learnerToMove:s.rules.turn==s.humanSide)}
    /// `result` is the finished game's PGN result, nil while it is in play.
    static func practiceHeading(result:String?,learner:String,thinking:Bool,learnerToMove:Bool)->String {
        if let result {switch result {case "1/2-1/2":return String(localized:"Drawn game",bundle:.checkmate);case "1-0","0-1":return result==(learner=="w" ? "1-0":"0-1") ? String(localized:"You won",bundle:.checkmate):String(localized:"You lost",bundle:.checkmate);default:return String(localized:"Game over",bundle:.checkmate)}}
        return thinking ? String(localized:"Stockfish is thinking",bundle:.checkmate):learnerToMove ? String(localized:"Your move",bundle:.checkmate):String(localized:"Opponent's move",bundle:.checkmate)
    }
    /// A finished game's summary line: its result and how many moves were played, e.g. "1–0 · 23 moves".
    static func practiceSummary(result:String,plies:Int)->String {let moves=(plies+1)/2;return String(localized:"\(ReviewFormat.result(result)) · \(moves) moves",bundle:.checkmate,comment:"A game summary: its result, then how many moves it lasted")}
    /// Whether the relationship panel needs a separator after it: only when something follows that has none of its own.
    /// A shown report replaces the mode's content, and practice's voice card that then follows opens with its own divider.
    static func separatesRelationships(reportShown:Bool,network:Bool)->Bool {!reportShown || network}
    /// Runs a learner's practice action; one that cannot be done is said in the drawer, never dropped.
    @MainActor static func attempt(_ session:GameSession,_ action:() throws -> Void){do{try action()}catch{session.report(GameWindow.failureMessage(error))}}
    @State private var lessonGoalsShown=false
    private var detailScrollKey:String {session.mode == .lesson ? learning.current.id+(learning.mini ? ":"+learning.miniKind.rawValue:""):session.mode.rawValue}
    var body:some View {ScrollViewReader {proxy in ScrollView {VStack(alignment:.leading,spacing:Metrics.sectionGap) {
        Color.clear.frame(height:0).id("detail-top")
        if model.reviewWorkspace {WorkspaceInspector(library:model.library,theme:session.state.settings.boardTheme)} else if model.review.active{ReviewDetailContent(review:model.review,model:model)}else if let mode=model.activeBoardTraining,session.mode != .network {BoardTrainingInspectorView(model:model,coordinator:model.polgarCoordinator,mode:mode)}else if model.discoveryActive && session.mode != .network {discoveryDetail} else {
        if let label=relationships.selectedLabel{GroupBox {RelationshipContent(relationships:relationships,label:label,inspect:inspect).frame(maxWidth:.infinity,alignment:.leading)}}
        if session.mode == .network {NetworkDetail(model:model,game:model.network,assistant:model.networkAssistant,voice:voice)}
        else if session.mode == .practice {practiceDetail}
        else if relationships.report==nil {
            if learning.mini {miniDetail}
            else if learning.activePuzzle != nil || session.mode == .lesson {lessonOrPuzzleDetail}
            else if session.mode == .training,let training=model.training {
                if case .training=session.activity.place,training.exercise != nil {TrainingPanel(model:model,training:training)}
                else {Text("Training").sectionHeading(.title2.bold());Text("Choose an exercise from the library.")}
            } else {Text("Quick puzzles").sectionHeading(.title2.bold());Text("Choose an exercise from the library.")}
        }
    }
    }.frame(maxWidth:.infinity,alignment:.leading).padding(Metrics.sectionGap)}.softVerticalScrollEdge().onChange(of:detailScrollKey){_,_ in proxy.scrollTo("detail-top",anchor:.top)}}}
    @ViewBuilder private var discoveryDetail:some View {
        Text(verbatim:model.discovery.statusText).sectionHeading(.title2.bold())
        Text(String(localized:"\(model.discovery.mastery.masteredRules.count) of 18 rules discovered",bundle:.checkmate))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        if let caption=model.discovery.activeCaption {
            Text(verbatim:caption.text)
                .font(.body)
                .fixedSize(horizontal:false,vertical:true)
        }
    }
    @ViewBuilder private var practiceDetail:some View {
        if !model.fairness.engineHelpAllowed{Text(FairnessPolicy.practicePaused).foregroundStyle(.secondary).accessibilityIdentifier("practice-network-paused")}
        if relationships.report==nil {
        if !session.presentationHidden,let d=session.demonstration {
            Text(d.title).sectionHeading(.title2.bold());Text("Imagined line").foregroundStyle(.secondary)
            Picker("Line",selection:Binding(get:{d.line},set:{line in Self.attempt(session){try session.seekDemo(line:line,ply:0)}})){ForEach(d.lines.indices,id:\.self){i in Text(d.lines[i].label).tag(i)}}
            Text(d.lines[d.line].frames[d.ply].explanation)
            if session.rules.turn==session.opponentSide{Text("Stockfish waits while this demonstration is shown. Choose Game above or close it to continue.").font(.caption).foregroundStyle(.secondary)}
            Text("\(d.ply) / \(d.lines[d.line].frames.count-1)").foregroundStyle(.secondary)
        } else if !session.presentationHidden,let p=session.preview {
            Text("Try a move").sectionHeading(.title2.bold());Text("This does not change your game.").foregroundStyle(.secondary)
            if let candidate=p.candidate {Text(candidate.description)}else{Text("Select a piece, then a destination to test your idea.")}
            if let e=p.evaluation {Text(e.comparison);Picker("Continuation",selection:Binding(get:{p.line},set:{line in Self.attempt(session){try session.previewAt(ply:0,line:line)}})){Text("Your move").tag("candidate");Text("Engine suggestion").tag("recommended")};Text((p.line=="candidate" ? e.candidateFrames:e.recommendedFrames).dropFirst().map(\.san).joined(separator:" · "));Button("Play My Move"){Self.attempt(session){try session.playCandidate()}}}
            if p.status == .analyzing{ProgressView("Comparing moves…")};if let error=p.error{Text(error).foregroundStyle(.secondary)}
        } else {
            if session.explicitResumeRequired {Text("Game paused").sectionHeading(.title2.bold());Text(session.message);Text("Your game is paused because a saved review could not be restored.");Button("Resume Game"){model.resumeAfterFailedRestore()}}
            // A finished game sums itself up and offers its review (B-7), without taking Return from the board or the coach.
            else if session.finished,let result=session.state.practice.ending?.result ?? session.rules.ending?.result {VStack(alignment:.leading,spacing:Metrics.smallGap){
                Text(Self.practiceHeading(session)).sectionHeading(.title2.bold()).accessibilityIdentifier("practice-heading");Text(session.message)
                Text(Self.practiceSummary(result:result,plies:session.rules.history.count)).foregroundStyle(.secondary).monospacedDigit()
                Button("Review This Game"){model.reviewCurrent()}.buttonStyle(.borderedProminent).disabled(!model.canReviewCurrent).accessibilityIdentifier("practice-review-this-game")
            }.padding(Metrics.controlHorizontalPadding).background(ReviewCard(radius:Metrics.cornerRadius)).frame(maxWidth:.infinity,alignment:.leading)}
            else {Text(Self.practiceHeading(session)).sectionHeading(.title2.bold()).accessibilityIdentifier("practice-heading");Text(session.message)}
            if session.pausedOpponent {Text("The companion opponent disconnected.");Button("Continue with Stockfish"){model.companion.disable();session.continueWithStockfish()}}
            PracticeMaterial(session:session,history:history,orientation:model.boardOrientation)
            OpponentSettingsContent(session:session)
            PracticeMoveList(session:session,history:history)
        }
        }
        VoiceCoachCard(voice:voice,model:model)
        if let error=session.error {Text(error).foregroundStyle(Color(nsColor:NativeColors.error));Button("Retry Stockfish"){session.retryEngine()}}
    }
    @ViewBuilder private var miniDetail:some View {
        Text(learning.miniStatus).font(.title2.bold())
        if !learning.miniKind.solo {
            // Labels in one column and popups in the next, as practice's opponent settings are.
            Grid(alignment:.leading,horizontalSpacing:Metrics.smallGap,verticalSpacing:Metrics.smallGap){
                GridRow {Text("Opponent");Picker("Opponent",selection:Binding(get:{learning.miniGame?.computer ?? true},set:{learning.setMiniComputer($0)})){Text("Computer").tag(true);Text("Two players on this device").tag(false)}.labelsHidden().frame(maxWidth:.infinity)}
                // Per game, and only the levels this game offers. The game in progress keeps the level its run started
                // with, labelled below while it differs (also when that level is no longer offered).
                if MiniGameOffering.offersChoice(learning.miniKind) {
                    GridRow {Text("Difficulty");Picker("Difficulty",selection:Binding(get:{learning.miniPreferredLevel},set:{learning.setMiniLevel($0)})){ForEach(MiniGameOffering.levels(for:learning.miniKind),id:\.self){Text(MiniGameOffering.title($0)).tag($0)}}.labelsHidden().frame(maxWidth:.infinity).accessibilityIdentifier("mini-difficulty")}
                }
                // Only in games equal from both sides (L-23); like the level, the game in progress keeps its side.
                if learning.miniSideOffered {
                    GridRow {Text("Side");Picker("Side",selection:Binding(get:{learning.miniPreferredSide},set:{learning.setMiniSide($0)})){Text("White").tag("w");Text("Black").tag("b")}.labelsHidden().frame(maxWidth:.infinity).accessibilityIdentifier("mini-side")}
                }
            }
            if learning.miniNewLevelOffered,let level=learning.miniLevel {
                Text(learning.miniLevelWithdrawn ? String(localized:"This game continues at \(MiniGameOffering.title(level)), a level this game no longer offers.",bundle:.checkmate):String(localized:"This game continues at \(MiniGameOffering.title(level)).",bundle:.checkmate)).foregroundStyle(.secondary).accessibilityIdentifier("mini-level-continues")
                Button("Start a New Game at \(MiniGameOffering.title(learning.miniPreferredLevel))"){learning.restartMini()}.accessibilityIdentifier("mini-new-level")
            }
            if learning.miniNewSideOffered {
                Text(learning.miniLearnerSide=="b" ? String(localized:"This game continues with you as Black.",bundle:.checkmate):String(localized:"This game continues with you as White.",bundle:.checkmate)).foregroundStyle(.secondary).accessibilityIdentifier("mini-side-continues")
                Button(learning.miniPreferredSide=="b" ? String(localized:"Start a New Game as Black",bundle:.checkmate):String(localized:"Start a New Game as White",bundle:.checkmate)){learning.restartMini()}.accessibilityIdentifier("mini-new-side")
            }
            Text(learning.miniGame?.computer != true ? String(localized:"Take turns moving White and Black on this device.",bundle:.checkmate):learning.miniLearnerSide=="b" ? String(localized:"You play Black. The computer plays White and moves first. Select a piece, then its destination.",bundle:.checkmate):String(localized:"You play White. Select a piece, then its destination. The computer plays Black.",bundle:.checkmate))
        }
        if let record=learning.miniRecordText {Text(record).foregroundStyle(.secondary).accessibilityIdentifier("mini-record")}
        if learning.miniGame?.isFinished==true {Button {learning.restartMini()} label:{Label("Play again",symbol:.startOver)}.accessibilityIdentifier("mini-play-again");miniAdvice;MiniGameReviewSection(reviewer:learning.miniReview);MiniGameShownFact(learning:learning)}
        Text(learning.miniKind.rules).foregroundStyle(.secondary)
        if !learning.feedback.isEmpty{Text(learning.feedback)}
    }
    /// The step the learner's last `MiniGameRecord.streakLength` results at one level suggest (L-24), never taken unasked.
    @ViewBuilder private var miniAdvice:some View {
        switch learning.miniAdvice {
        case .stepUp(let level)?:Text("You won your last three games at \(MiniGameOffering.title(learning.miniPreferredLevel)). Ready for a stronger opponent?").accessibilityIdentifier("mini-advice");Button("Play at \(MiniGameOffering.title(level))"){learning.takeMiniAdvice()}.accessibilityIdentifier("mini-take-advice")
        case .stepDown(let level)?:Text("You lost your last three games at \(MiniGameOffering.title(learning.miniPreferredLevel)). An easier opponent may help you learn.").accessibilityIdentifier("mini-advice");Button("Play at \(MiniGameOffering.title(level))"){learning.takeMiniAdvice()}.accessibilityIdentifier("mini-take-advice")
        case nil:
            EmptyView()
        }
    }
    @ViewBuilder private var lessonOrPuzzleDetail:some View {
        if session.mode == .lesson {
            if learning.practiceAvailable {
                ForEach(MiniGameKind.available(lessonID:learning.current.id),id:\.self){kind in
                    Button {learning.startMini(kind)} label:{Label("Play \(kind.title)",symbol:.play)}
                        .controlSize(.large).accessibilityIdentifier("lesson-play-"+kind.rawValue)
                }
                ForEach(learning.library.practice(for:learning.lessonIndex),id:\.self){index in
                    Button {model.openPractice(index)} label:{Label("Practice: \(learning.localizedTitle(index:index))",symbol:.lesson)}
                        .controlSize(.large).accessibilityIdentifier("lesson-open-practice-"+learning.library.lessons[index].id)
                }
                // The exercise is played on the lesson's own invitation step; elsewhere in the lesson this leads there.
                if !learning.attemptStep,learning.invitationStep != nil,let practice=learning.current.practice {
                    Button {learning.goToAttempt()} label:{Label(learning.attemptInProgress ? String(localized:"Resume Your Attempt",bundle:.checkmate):String(localized:"Go to Your Turn",bundle:.checkmate),symbol:.play)}
                        .controlSize(.large).accessibilityIdentifier("lesson-go-to-attempt")
                    Text(practice.goal).foregroundStyle(.secondary)
                }
            }
            if learning.attemptStep {GroupBox {LessonAttemptPanel(learning:learning,continueLesson:{model.continueLesson()},restart:{model.requestRestartAttempt()}).frame(maxWidth:.infinity,alignment:.leading)}}
            Picker("Lesson Step",selection:Binding(get:{learning.step},set:{learning.seek(step:$0)})){ForEach(learning.current.beats.indices,id:\.self){i in Text("\(i+1). \(learning.localizedStepTitle(index:learning.lessonIndex,step:i))").tag(i)}}
                .labelsHidden()
            if let fallback=learning.fallbackMessage{Text(fallback).font(.caption).foregroundStyle(.secondary)}
            Text(learning.subtitle).textSelection(.enabled)
        } else {
            if let prompt=learning.exercise?.prompt {Text(prompt).font(.title2.bold())}
            Text(learning.activePuzzle?.context ?? learning.subtitle).textSelection(.enabled)
            ForEach(Array(learning.hintTexts.enumerated()),id:\.offset){index,hint in Text("Hint \(index+1): \(hint)").foregroundStyle(.secondary).accessibilityIdentifier("puzzle-hint-\(index+1)")}
        }
        if let e=learning.activePuzzle?.exercise {
            if e.kind=="choice" {ForEach(e.choices ?? [],id:\.self){choice in Button(choice){learning.choose(choice)}.disabled(learning.passed)}}
            if e.kind=="squares" {if e.answers?.count != 1{Button("Check My Answer"){learning.checkAnswer()}.disabled(learning.picked.isEmpty || learning.passed)};if e.allowNone==true{Button("No Squares"){learning.noSquares()}.disabled(learning.passed)}}
            if e.kind=="path"{Button("Restart Path"){learning.restartPath()}}
            HStack{Button(learning.puzzleHints==0 ? String(localized:"Hint",bundle:.checkmate,comment:"Noun: ask for a hint"):String(localized:"Another Hint",bundle:.checkmate)){learning.hint()}.disabled(!learning.canHint).accessibilityIdentifier("puzzle-hint");Button("Reveal Answer"){learning.reveal()}.disabled(learning.passed)}
        }
        if !learning.feedback.isEmpty{Text(learning.feedback).foregroundStyle(.secondary)}
        if session.mode == .lesson {
            // The title toggles too; by default only the chevron does.
            DisclosureGroup(isExpanded:$lessonGoalsShown){BulletedLines(lines:learning.teaches)} label:{Text("In this lesson").contentShape(Rectangle()).onTapGesture{lessonGoalsShown.toggle()}}
            if session.state.course.completed.contains(learning.current.id),let title=learning.checkYourselfTitle(index:learning.lessonIndex) {Button(title){model.checkYourself(learning.lessonIndex)}.disabled(!model.fairness.engineHelpAllowed).accessibilityIdentifier("lesson-check-yourself")}
            // On an exercise step the attempt panel carries the one Continue button.
            if !learning.attemptStep,session.state.course.completed.contains(learning.current.id),let next=learning.library.nextMainLesson(after:learning.lessonIndex) {Button("Continue to \(learning.localizedTitle(index:next))"){model.continueLesson()}}
            if CourseCompleteCard.shown(learning) {
                GroupBox {VStack(alignment:.leading,spacing:Metrics.smallGap){
                    Text(CourseCompleteCard.title).sectionHeading()
                    Text(CourseCompleteCard.message(trainingAvailable:model.training != nil)).foregroundStyle(.secondary)
                    HStack{ForEach(CourseCompleteCard.actions(trainingAvailable:model.training != nil),id:\.self){action in Button(action.title){switch action {case .puzzles:model.puzzles();case .training:model.trainingLibrary();case .game:model.practice()}}}}
                }.frame(maxWidth:.infinity,alignment:.leading)}.accessibilityElement(children:.contain).accessibilityIdentifier("course-complete")
            }
        } else {Button("Next Puzzle"){learning.next()}.disabled(!learning.passed)}
    }
}
/// Import, storage, export and practice-fork failures, rendered over the board area so they
/// are visible whichever drawers are open. Dismiss clears the message.
struct StorageErrorBanner:View {
    @ObservedObject var model:NativeModel
    /// A failed progress save asks the learner to export, so the banner offers File ▸ Export Progress… itself.
    static func offersProgressExport(_ message:String?)->Bool {message==NativeModel.progressSaveFailure}
    var body:some View {
        if let message=model.storageError {
            HStack(alignment:.top,spacing:Metrics.smallGap){
                AppSymbol.warning.image.foregroundStyle(Color(nsColor:NativeColors.error)).accessibilityHidden(true)
                Text(message).textSelection(.enabled).fixedSize(horizontal:false,vertical:true).accessibilityIdentifier("storage-error-message")
                Spacer(minLength:0)
                if model.restoreResumePending {Button("Resume Game"){model.resumeAfterFailedRestore()}}
                if Self.offersProgressExport(message) {Button("Export Progress…"){model.exportState()}.accessibilityIdentifier("storage-error-export")}
                Button("Dismiss"){model.dismissStorageError()}
            }
            .padding(Metrics.padding).background(.regularMaterial,in:RoundedRectangle(cornerRadius:Metrics.cornerRadius)).padding(Metrics.padding)
            .accessibilityElement(children:.contain).accessibilityLabel("Problem").accessibilityIdentifier("storage-error-banner")
        }
    }
}
extension View {
    /// A sidebar row closed during a network game: it cannot be selected, and its title and icon take the disabled text
    /// colour, since a disabled row in a sidebar list otherwise keeps its full-strength title and tinted icon.
    /// An open row keeps the sidebar's own colours, its tinted icon included.
    func closedRow(_ closed:Bool)->some View {selectionDisabled(closed).disabled(closed).modifier(ClosedRowStyle(closed:closed))}
}
struct ClosedRowStyle:ViewModifier {
    static let color=Color(nsColor:.disabledControlTextColor)
    let closed:Bool
    @ViewBuilder func body(content:Content)->some View {if closed{content.foregroundStyle(Self.color).listItemTint(Self.color)}else{content}}
}
/// Short lines as a left-aligned bulleted list, each line wrapping under its own text.
struct BulletedLines:View {
    let lines:[String]
    var body:some View {VStack(alignment:.leading,spacing:Metrics.tightGap){
        ForEach(Array(lines.enumerated()),id:\.offset){_,line in HStack(alignment:.firstTextBaseline,spacing:6){Text("•").foregroundStyle(.secondary).accessibilityHidden(true);Text(verbatim:line).fixedSize(horizontal:false,vertical:true)}}
    }.frame(maxWidth:.infinity,alignment:.leading)}
}
struct TurnIndicator:View {
    let side:String,label:String
    var body:some View {Circle().fill(Color(nsColor:side=="w" ? BoardPalette.lightPiece:BoardPalette.darkPiece)).overlay(Circle().stroke(Color(nsColor:NativeColors.secondaryText),lineWidth:Metrics.turnIndicatorOutline)).frame(width:Metrics.turnIndicatorSize,height:Metrics.turnIndicatorSize).help(label).accessibilityLabel(label)}
}
struct TransportContent:View {
    @ObservedObject var session:GameSession
    @ObservedObject var learning:LearningPlayer
    @ObservedObject var voice:VoiceCoach
    @ObservedObject var review:ReviewController
    /// The network game, whose bar carries its turn, clocks and actions (B-1).
    @ObservedObject var network:NetworkGameController
    let newGame:()->Void
    var showDetails:()->Void={} // Kept for existing transport callers.
    @ObservedObject var history=PracticeHistory()
    var stepHistory:(Int)->Void={_ in}
    /// Flip Board and Resign, which the window performs as its Game menu does (each asks first where it must).
    var gameCommand:(ControlBarAction)->Void={_ in}
    /// The network clock's low-time warning, held by the window so it sounds once per game (B-2).
    var lowTime:NetworkLowTimeWarning?=nil
    /// Hands Black back to Stockfish after the companion opponent disconnected.
    var continueWithStockfish:()->Void={}
    /// Explicit resume for a reply held after a failed review entry; always reachable with both drawers closed.
    var resumeGame:()->Void={}
    /// The training controller, when training is enabled, and the way back to its library.
    var training:TrainingController?=nil
    var discovery:DiscoverySessionController?=nil
    var discoveryActive:Bool=false
    var boardTraining:NativeModel.ActiveBoardTraining?=nil
    var polgarCoordinator:PolgarTrainingCoordinator?=nil
    var boardTrainingCommand:(ControlBarAction)->Void={_ in}
    var openTrainingLibrary:()->Void={}
    /// Opens the next main lesson and plays it, as the lesson panel's Continue does.
    var continueLesson:()->Void={}
    /// Restarts the lesson exercise, confirmed first as the drawer's Restart is (`NativeModel.requestRestartAttempt`).
    var restartAttempt:()->Void
    /// Opens the previous main lesson at its last transcript, the reverse of Continue.
    var previousLessonEnd:()->Void={}
    /// Leaves an imagined review branch for the imported game, saving the review as the drawer's button does.
    var returnToOriginal:()->Void={}
    /// Called with the rows the bar needs (1 or 2); the window sizes the bar and the board yields the height.
    var rowsChanged:(Int)->Void={_ in}
    /// Where the bar laid out each control, for the layout acceptance.
    var framesChanged:([String:CGRect])->Void={_ in}
    /// The bar's Connect, which asks for consent first (`NativeModel.connectPracticeVoice`).
    let connectVoice:()->Void
    var voiceState:ControlBarVoice {
        if voice.connecting{return .connecting(voice.status)}
        if voice.connected{return .on(microphone:session.state.settings.voiceMicrophone,canStop:voice.canStopTurn)}
        return .off(unavailable:session.mode == .training ? voice.trainingVoiceUnavailability:voice.practiceVoiceUnavailability)
    }
    /// The training game's coach is offered: its flag, and a game being played or a session open for it.
    var trainingVoice:Bool {voice.training != nil && (voice.trainingSession || voice.trainingVoiceAvailable)}
    /// The bar for what is shown now; the Lesson menu reads the same model, so menu and bar always agree.
    var barModel:ControlBarModel {ControlBarModel.make(session:session,learning:learning,review:review,training:training,network:network,voice:voiceState,trainingVoice:trainingVoice,historyPly:history.ply(in:.init(generation:session.gameGeneration,position:session.position,history:session.rules.history)),discovery:discovery,discoveryActive:discoveryActive,boardTraining:boardTraining,polgarCoordinator:polgarCoordinator)}
    var body:some View {ControlBarView(model:barModel,perform:perform,rowsChanged:rowsChanged,framesChanged:framesChanged,network:network,lowTime:lowTime)}
    /// What each control does; the model decides only which controls show and whether they can act.
    func perform(_ action:ControlBarAction){
        switch action {
        case .historyPrevious:stepHistory(-1)
        case .historyNext:stepHistory(1)
        case .retryPuzzle:if let puzzle=learning.activePuzzle {learning.openPuzzle(id:puzzle.id)}
        case .stepFromStart:learning.replay()
        case .previousStep:learning.seek(step:learning.step-1)
        case .previousLesson:previousLessonEnd()
        case .playPause:learning.playing ? learning.pause():learning.play()
        case .nextStep:learning.next()
        case .nextLesson:learning.complete();continueLesson()
        case .resumeAttempt:learning.attempt.resume()
        case .attemptHint:learning.attempt.hint()
        case .attemptUndo:learning.attempt.undo()
        case .attemptRestart:restartAttempt()
        case .newGame,.miniNewGame:newGame()
        case .takeBack:session.undo()
        case .hint:session.hint()
        case .tryMove,.tryAnotherMove:DetailContent.attempt(session){try session.beginPreview()}
        case .resumeGame:resumeGame()
        case .continueWithStockfish:continueWithStockfish()
        case .previewPrevious:if let p=session.preview{DetailContent.attempt(session){try session.previewAt(ply:max(0,p.ply-1),line:p.line)}}
        case .previewNext:
            if let p=session.preview{let frames=(p.line=="candidate" ? p.evaluation?.candidateFrames.count:p.evaluation?.recommendedFrames.count) ?? 0;DetailContent.attempt(session){try session.previewAt(ply:min(frames-1,p.ply+1),line:p.line)}}
        case .returnToGame:session.closePresentation()
        case .demoPrevious:if let d=session.demonstration{DetailContent.attempt(session){try session.seekDemo(line:d.line,ply:max(0,d.ply-1))}}
        case .demoPlayPause:if let d=session.demonstration{d.playing ? session.pauseDemo():session.playDemo()}
        case .demoNext:if let d=session.demonstration{DetailContent.attempt(session){try session.seekDemo(line:d.line,ply:min(d.lines[d.line].frames.count-1,d.ply+1))}}
        case .voiceConnect:connectVoice()
        case .voiceCancel,.voiceDisconnect:voice.disconnect()
        case .voiceMicrophone:var settings=session.state.settings;settings.voiceMicrophone.toggle();session.updateSettings(settings)
        case .voiceStop:voice.stopTurn()
        case .backFromMiniGame:learning.leaveMini()
        case .miniUndo:learning.undoMini()
        case .reviewFirst:review.first()
        case .reviewPrevious:review.step(-1)
        case .reviewPlayPause:review.playing ? review.pause():review.play()
        case .reviewNext:review.step(1)
        case .reviewLast:review.last()
        case .returnToOriginal:returnToOriginal()
        case .puzzleLibrary:learning.showPuzzleLibrary()
        case .nextPuzzle:learning.next()
        case .puzzleHint:learning.hint()
        case .skipPuzzle:learning.skip()
        case .trainingHint:training?.hint()
        case .trainingTakeBack:training?.undo()
        case .trainingTryAgain:training?.retry()
        case .trainingNextExercise:training?.next()
        case .trainingLibrary,.backToTraining:openTrainingLibrary()
        case .discoveryTakeBack:_ = discovery?.takeBack()
        case .discoveryReset:discovery?.resetCurrentWorld()
        case .discoveryIntroduceKnight:discovery?.performAction(.introduceKnight)
        case .discoveryFullBoard:discovery?.performAction(.advanceFullBoard)
        case .boardTrainingBack,.boardTrainingHint,.boardTrainingRestart,.boardTrainingNext,.boardTrainingPrev,.boardTrainingDiagram,.boardTrainingResign,.boardTrainingCheckmate,.boardTrainingStalemate:
            boardTrainingCommand(action)
        case .offerDraw:network.offerDraw()
        case .acceptDraw:network.answerDraw(accept:true)
        case .declineDraw:network.answerDraw(accept:false)
        case .resign,.flipBoard,.reviewNetworkGame:gameCommand(action)
        case .more:break
        }
    }
}
struct PlacePageContent:View {
    @ObservedObject var model:NativeModel
    var body:some View {
        switch model.placePage {
        case .today:TodayView(model:model.todayPlace)
        case .course:
            CoursePathView(model:model.coursePlace)
                .safeAreaInset(edge:.bottom,spacing:0) {
                    HStack(spacing:Metrics.smallGap) {
                        Button("Quick Puzzles"){model.puzzles()}
                        if model.training != nil {
                            Button(model.activeProfile.mode == .kid && TrainingRolloutPolicy.kidProfileEnabled ? String(localized:"Discovery Islands",bundle:.checkmate) : TrainingRolloutPolicy.workbenchHubEnabled ? String(localized:"Training Workbench",bundle:.checkmate) : String(localized:"Training",bundle:.checkmate)) {
                                model.trainingLibrary()
                            }
                            .accessibilityIdentifier("course-training-button")
                        }
                        Spacer(minLength:0)
                    }
                    .disabled(!model.fairness.engineHelpAllowed)
                    .padding(.horizontal,Metrics.sectionGap)
                    .padding(.vertical,Metrics.cardPadding)
                    .background(.bar)
                }
        case .games:
            GamesView(model:model.gamesPlace)
                .safeAreaInset(edge:.bottom,spacing:0) {
                    HStack(spacing:Metrics.smallGap) {
                        Spacer(minLength:0)
                        Button("Return to Game"){model.practice()}
                            .buttonStyle(.bordered)
                    }
                    .padding(.horizontal,Metrics.sectionGap)
                    .padding(.vertical,Metrics.cardPadding)
                    .background(.bar)
                }
        case nil:
            if model.session.activity == .at(.network) {ScrollView {NetworkDetail(model:model,game:model.network,assistant:model.networkAssistant,voice:model.voice).padding()}.softVerticalScrollEdge()}
        }
    }
}

/// Root sheet host mounted at full board-area size in `GameWindow` so modal sheets attach cleanly to the main window
/// rather than the 4pt playback progress strip.
struct ShellSheetHost:View {
    @ObservedObject var model:NativeModel
    var body:some View {
        Color.clear
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .allowsHitTesting(false)
            .sheet(item:$model.shellSheet,onDismiss:{if model.placePage == .today {model.todayPlace.refresh()}}) {sheet in
                switch sheet {
                case .play:if let play=model.playSheet {PlaySheetView(model:play)}
                case .palette:CommandPaletteView(model:model.palette) {if model.shellSheet == .palette {model.shellSheet=nil}}
                case .moment,.drill:DailyPositionContent(model:model,drill:model.polgarCoordinator.polgarDrill,moment:sheet == .moment ? model.moment:nil)
                }
            }
    }
}

struct LessonProgressContent:View {
    @ObservedObject var model:NativeModel
    @ObservedObject var review:ReviewController
    @ObservedObject var session:GameSession
    @ObservedObject var learning:LearningPlayer
    private var fraction:Double {if review.active{return review.progress};return learning.duration>0 ? min(1,max(0,learning.seconds/learning.duration)):0}
    var caption:String {
        guard !model.reviewWorkspace,!review.active,session.mode == .lesson,!learning.mini else{return ""}
        return learning.activeCaption
    }
    var body:some View {
        VStack(spacing:0) {
            if !caption.isEmpty {
                Text(verbatim:caption).font(.callout).multilineTextAlignment(.center)
                    .lineLimit(2).padding(.horizontal,Metrics.padding)
                    .accessibilityIdentifier("lesson-active-caption")
            } else if !model.reviewWorkspace,session.mode == .practice,model.restoreResumePending {
                Button("Resume Game"){model.resumeAfterFailedRestore()}
            }
            if !model.reviewWorkspace,(review.active || session.mode == .lesson && !learning.mini) {
                GeometryReader {geometry in
                    Rectangle().fill(Color.accentColor).frame(width:geometry.size.width*fraction)
                }.frame(height:Metrics.playbackLineHeight)
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(String(localized:"Playback",bundle:.checkmate))
                .accessibilityValue("\(Int(fraction*100)) percent")
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}

/// The daily position has its own rules board. A guess never plays a move in the practice game.
private struct DailyPositionContent:View {
    @ObservedObject var model:NativeModel
    @ObservedObject var drill:PolgarDrillSession
    let moment:YesterdayMoment?
    @State private var typedMove=""
    @State private var feedback=""
    @State private var missed=false
    @State private var busy=false
    @State private var solved=false
    @State private var picked:String?
    @State private var promotion:String?
    private var fen:String {moment?.fenBefore ?? drill.currentFEN}
    var body:some View {
        VStack(spacing:Metrics.padding) {
            Text(moment?.prompt ?? String(localized:"Find the Stronger Move",bundle:.checkmate)).sectionHeading()
            DailyBoard(board:TrainingMaterial.board(fen:fen) ?? [:],selected:picked,
                       flipped:(moment?.side ?? drill.sideToMove)=="b",choose:choose)
                .aspectRatio(1,contentMode:.fit)
            if let promotion {
                IconPromotionPickerView(side:moment?.side ?? drill.sideToMove) {choice in
                    self.promotion=nil
                    submit(promotion+choice)
                }
            }
            HStack {
                TextField("Your Move",text:$typedMove).onSubmit {submit(typedMove)}
                Button("Check Move"){submit(typedMove)}.disabled(typedMove.isEmpty || busy || solved)
            }
            Text(verbatim:feedback).accessibilityIdentifier("daily-position-feedback")
            Button("Done"){model.shellSheet=nil}.keyboardShortcut(.cancelAction)
        }
        .padding(Metrics.sheetPadding)
        .frame(
            minWidth:Metrics.dailySheetMinWidth,
            idealWidth:Metrics.dailySheetIdealWidth,
            minHeight:Metrics.dailySheetMinHeight,
            idealHeight:Metrics.dailySheetIdealHeight
        )
    }
    private func choose(_ square:String) {
        guard !solved,!busy,model.fairness.engineHelpAllowed,let board=TrainingMaterial.board(fen:fen) else{return}
        if let piece=board[square],piece.hasPrefix(moment?.side ?? drill.sideToMove) {
            picked=square
        } else if let picked {
            self.picked=nil
            let move=picked+square
            if board[picked]?.last=="p",square.last=="1" || square.last=="8" {promotion=move}
            else {submit(move)}
        }
    }
    private func submit(_ text:String) {
        guard !solved,!busy,model.fairness.engineHelpAllowed else{return}
        do {
            let rules=try ChessRules(fen:fen)
            let token=text.trimmingCharacters(in:.whitespacesAndNewlines)
            let move=try ChessRules.validUCI(token) ? rules.move(uci:token):rules.move(san:token)
            typedMove=""
            if let moment {
                if moment.isSolution(move.uci) {
                    _=try model.todayPlace.recordMomentSolved(id:moment.id,firstTry:!missed,hintsUsed:0)
                    solved=true
                } else {missed=true}
                feedback=solved ? String(localized:"You found it.",bundle:.checkmate):String(localized:"Try another move.",bundle:.checkmate)
            } else {
                busy=true
                Task {
                    defer {busy=false}
                    do {
                        let correct=try await drill.submitMove(uci:move.uci)
                        if case .solved=drill.status {solved=true}
                        feedback=correct ? String(localized:"Good move.",bundle:.checkmate):String(localized:"Try another move.",bundle:.checkmate)
                    } catch {feedback=GameWindow.failureMessage(error)}
                }
            }
        } catch {feedback=GameWindow.failureMessage(error)}
    }
}

private struct DailyBoard:NSViewRepresentable {
    let board:Position,selected:String?,flipped:Bool,choose:(String)->Void
    func makeNSView(context:Context)->BoardView {BoardView()}
    func updateNSView(_ view:BoardView,context:Context) {
        view.position=board
        view.blackAtBottom=flipped
        view.selected=selected
        view.activate=choose
        view.needsDisplay=true
    }
}

struct PuzzleLibraryContent:View {
    @ObservedObject var model:NativeModel
    @ObservedObject var learning:LearningPlayer
    @ObservedObject var session:GameSession
    private var topicPicker:some View {
        Picker("Topic",selection:$learning.topic){Text("All topics").tag(String?.none);ForEach(learning.topicGroups,id:\.title){group in Section(group.title){ForEach(group.topics,id:\.self){Text($0).tag(String?.some($0))}}}}
    }
    private var levelPicker:some View {
        Picker("Level",selection:$learning.level){Text("All levels").tag(String?.none);ForEach(learning.levels,id:\.self){Text($0).tag(String?.some($0))}}
    }
    private var statusPicker:some View {
        Picker("Status",selection:$learning.filter){ForEach(PuzzleStatusFilter.allCases,id:\.self){Text($0.title).tag($0)}}
    }
    var body:some View {let puzzles=learning.filteredPuzzles;VStack(alignment:.leading,spacing:Metrics.padding){Text("Quick puzzles").sectionHeading(.largeTitle.bold());Text(PuzzleRowFormat.heading(session.state.puzzles)).foregroundStyle(.secondary)
        // Both are offers, never reminders (L-11, L-29): each shows only when it has puzzles to play.
        let due=learning.dueCount,mix=learning.todayMix;if due>0 || !mix.isEmpty{HStack(spacing:Metrics.smallGap){if !mix.isEmpty{Button(TodayMix.title){learning.startTodayMix()}.help(TodayMix.detail).accessibilityIdentifier("puzzle-today-mix")};if due>0{Button(String(localized:"Review Due (\(due))",bundle:.checkmate,comment:"Opens the puzzles due for review; the number is how many")){learning.reviewDue()}.accessibilityIdentifier("puzzle-review-due")}}}
        if let summary=learning.setSummary {GroupBox {VStack(alignment:.leading,spacing:Metrics.smallGap){if learning.mixFinished {Text(TodayMix.finished).sectionHeading()} else {Text("You Reached the End of This Set").sectionHeading()};Text(summary.text);if summary.toReview>0{Button("Review Mistakes"){learning.reviewMistakes()}.accessibilityIdentifier("puzzle-review-mistakes")}}.frame(maxWidth:.infinity,alignment:.leading)}.accessibilityElement(children:.contain).accessibilityIdentifier("puzzle-set-summary")}
        LibrarySearchField(
            text:$learning.query,
            focusRequests:model.puzzleFindRequests,
            placeholder:String(localized:"Search exercises",bundle:.checkmate),
            identifier:"puzzle-search-field",
            accessibilityLabel:String(localized:"Search exercises",bundle:.checkmate)
        ).frame(height:24)
        ViewThatFits(in:.horizontal) {
            HStack(spacing:Metrics.smallGap) {topicPicker;levelPicker;statusPicker}
            VStack(alignment:.leading,spacing:Metrics.smallGap) {
                HStack(spacing:Metrics.smallGap) {topicPicker;levelPicker}
                statusPicker
            }
        }
        Text(String(localized:"\(puzzles.count) exercises",bundle:.checkmate)).foregroundStyle(.secondary)
        if puzzles.isEmpty{ContentUnavailableView{Label("No matching exercises",symbol:.search)}description:{Text("No exercises match these filters.")}actions:{Button("Clear Filters"){learning.clearFilters()}.disabled(!learning.filtersActive)}.accessibilityIdentifier("puzzle-library-empty")}
        else{List(puzzles,id:\.id){p in let row=PuzzleRowFormat(p,record:session.state.puzzles[p.id] ?? PuzzleProgress());Button{learning.openPuzzle(id:p.id)}label:{HStack{VStack(alignment:.leading){Text(row.title);Text(row.detail).font(.caption).foregroundStyle(.secondary)};Spacer();if row.review{AppSymbol.toReview.image.foregroundStyle(.secondary).help("To review").accessibilityHidden(true)};if let mark=row.mark,let help=row.markHelp{mark.symbol.image.foregroundStyle(Color(nsColor:NativeColors.success)).help(help).accessibilityHidden(true)}}}.buttonStyle(.plain)
            .accessibilityValue(row.accessibilityValue)}.softVerticalScrollEdge()}
    }.padding(Metrics.sectionGap)}
}
extension PuzzleStatusFilter {var title:String{switch self{case .all:return String(localized:"All",bundle:.checkmate);case .unsolved:return String(localized:"Unsolved",bundle:.checkmate);case .review:return String(localized:"To review",bundle:.checkmate);case .due:return String(localized:"Review due",bundle:.checkmate)}}}
