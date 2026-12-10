import SwiftUI
import CheckmateCore

/// Everything the bottom control bar can do. One action has one meaning, and so one symbol (see `ControlBarItem`).
enum ControlBarAction:Hashable {
    case historyPrevious,historyNext,retryPuzzle
    case stepFromStart,previousStep,previousLesson,playPause,nextStep,nextLesson
    case resumeAttempt,attemptHint,attemptUndo,attemptRestart
    case newGame,takeBack,hint,tryMove,resumeGame,continueWithStockfish
    case previewPrevious,previewNext,tryAnotherMove,returnToGame
    case demoPrevious,demoPlayPause,demoNext
    case voiceConnect,voiceCancel,voiceMicrophone,voiceStop,voiceDisconnect
    case backFromMiniGame,miniUndo,miniNewGame
    case reviewFirst,reviewPrevious,reviewPlayPause,reviewNext,reviewLast,returnToOriginal
    case puzzleLibrary,nextPuzzle,puzzleHint,skipPuzzle
    case trainingHint,trainingTakeBack,trainingTryAgain,trainingNextExercise,trainingLibrary,backToTraining
    case discoveryTakeBack,discoveryReset,discoveryIntroduceKnight,discoveryFullBoard
    case boardTrainingBack,boardTrainingHint,boardTrainingRestart,boardTrainingNext,boardTrainingPrev,boardTrainingDiagram,boardTrainingResign,boardTrainingCheckmate,boardTrainingStalemate
    case offerDraw,acceptDraw,declineDraw,resign,flipBoard,reviewNetworkGame,more
}

/// One control: an icon button when `symbol` is set, otherwise a text button. `label` is what VoiceOver says and the
/// tooltip shows; a text button shows `label` itself.
struct ControlBarItem:Equatable,Identifiable {
    let action:ControlBarAction
    var symbol:AppSymbol?=nil
    let label:String
    var enabled=true
    /// A text button that recovers or moves on: drawn prominent.
    var prominent=false
    /// The main playback control, drawn with a larger symbol.
    var primary=false
    /// Voice: Disconnect is offered from this control's menu; More is only a menu.
    var menu:[ControlBarItem]=[]
    /// More to say than the label, shown as the tooltip (a connection's progress).
    var detail:String?=nil
    var id:ControlBarAction {action}
}

/// What the bar says about the state shown: plain text, whose turn it is, or that something is being worked out.
enum ControlBarStatus:Equatable {
    case text(String)
    case turn(side:String,label:String)
    case working(String)
}

/// The bar for one state of the app: status, leading actions, the centre group and trailing tools.
///
/// Playback stays in the center. The trailing edge holds the verbs for the displayed activity.
struct ControlBarModel:Equatable {
    var status:ControlBarStatus?=nil
    var statusInCentre=false
    var leading:[ControlBarItem]=[]
    /// Further leading groups, each drawn as its own group: a recovery (Resume) apart from the tools beside it, so its
    /// tinted glass never runs into theirs.
    var leadingGroups:[[ControlBarItem]]=[]
    var centre:[ControlBarItem]=[]
    var trailing:[ControlBarItem]=[]
    /// Further trailing groups, each drawn as its own group (voice beside the game's tools).
    var trailingGroups:[[ControlBarItem]]=[]
    /// The network game's two clocks show beside the status (B-2).
    var clocks=false

    var items:[ControlBarItem] {leading+leadingGroups.flatMap{$0}+centre+trailing+trailingGroups.flatMap{$0}}
    /// Whether any control leads the bar, in any group.
    var hasLeadingControls:Bool {!leading.isEmpty || leadingGroups.contains{!$0.isEmpty}}
    func item(_ action:ControlBarAction)->ControlBarItem? {items.first{$0.action==action}}
}

/// The voice coach as the bar shows it.
enum ControlBarVoice:Equatable {
    /// Not connected: Connect, or, when the coach cannot connect now, the plain reason why.
    case off(unavailable:VoiceUnavailability?)
    case connecting(String)
    case on(microphone:Bool,canStop:Bool)
}

extension ControlBarModel {
    enum Mode:CaseIterable {
        case today,lesson,exercise,puzzle,practice,review,miniGame,training,network,discovery

        var timeAxis:[ControlBarAction] {
            switch self {
            case .lesson,.exercise:return [.previousStep,.playPause,.nextStep]
            case .review:return [.reviewPrevious,.reviewPlayPause,.reviewNext]
            case .practice:return [.historyPrevious,.historyNext]
            default:return []
            }
        }

        var verbs:[(ControlBarAction,UnifiedVerb)] {
            switch self {
            case .practice:return [(.takeBack,.takeBack),(.newGame,.newGame)]
            case .exercise:return [(.attemptUndo,.takeBack),(.attemptRestart,.tryAgain)]
            case .puzzle:return [(.retryPuzzle,.tryAgain)]
            case .miniGame:return [(.miniUndo,.takeBack),(.miniNewGame,.newGame)]
            case .training:return [(.trainingTakeBack,.takeBack),(.trainingTryAgain,.tryAgain)]
            case .discovery:return [(.discoveryTakeBack,.takeBack),(.discoveryReset,.newGame)]
            default:return []
            }
        }
    }

    static func build(_ mode:Mode,status:ControlBarStatus?,playing:Bool=false,
                      enabled:(ControlBarAction)->Bool={_ in true})->ControlBarModel {
        let centre=mode.timeAxis.map { action in
            let symbol:AppSymbol
            let label:String
            switch action {
            case .previousStep,.reviewPrevious,.historyPrevious:
                symbol = .previous
                label=String(localized:"Previous Position",bundle:.checkmate)
            case .nextStep,.reviewNext,.historyNext:
                symbol = .next
                label=String(localized:"Next Position",bundle:.checkmate)
            default:
                symbol=playing ? .pause:.play
                label=playing ? String(localized:"Pause",bundle:.checkmate):String(localized:"Play",bundle:.checkmate)
            }
            return ControlBarItem(action:action,symbol:symbol,label:label,enabled:enabled(action),primary:symbol == .play || symbol == .pause)
        }
        let trailing=mode.verbs.map { action,verb in
            ControlBarItem(action:action,label:verb.title,enabled:enabled(action))
        }
        return ControlBarModel(status:status,centre:centre,trailing:trailing)
    }

    @MainActor static func make(session:GameSession,learning:LearningPlayer,review:ReviewController,
                                training:TrainingController?,network:NetworkGameController,
                                voice:ControlBarVoice,trainingVoice:Bool=false,historyPly:Int?=nil,
                                discovery:DiscoverySessionController?=nil,discoveryActive:Bool=false,
                                boardTraining:NativeModel.ActiveBoardTraining?=nil,
                                polgarCoordinator:PolgarTrainingCoordinator?=nil)->ControlBarModel {
        if session.activity.inReviewWorkspace {return build(.today,status:nil)}
        if review.active {
            let index=review.branch == nil ? review.document?.nodes[review.nodeID].ply ?? 0:review.branchPly
            let atEnd=review.branch.map{review.branchPly >= $0.moves.count} ?? (review.document?.nodes[review.nodeID].children.isEmpty == true)
            return build(.review,status:.text(String(localized:"Move \(index)",bundle:.checkmate)),playing:review.playing) { action in
                if action == .reviewPrevious {return index>0}
                return !atEnd || action == .reviewPlayPause && review.playing
            }
        }
        if session.mode == .network {return networkBar(network)}
        if let boardTraining,let polgarCoordinator {return boardTrainingBar(boardTraining,coordinator:polgarCoordinator)}
        if discoveryActive,let discovery {return discoveryBar(discovery)}
        if session.mode == .practice {
            let count=session.rules.history.count,index=historyPly ?? count
            let status:ControlBarStatus=session.fairness.engineHelpAllowed
                ? .text(String(localized:"Move \(index) · \(session.rules.status)",bundle:.checkmate)):.text(FairnessPolicy.practicePaused)
            return build(.practice,status:status) { action in
                switch action {
                case .historyPrevious:return session.displayView=="game" && index>0
                case .historyNext:return session.displayView=="game" && index<count
                case .takeBack:return session.canTakeBack && historyPly==nil
                default:return session.fairness.engineHelpAllowed
                }
            }
        }
        if learning.mini {
            return build(.miniGame,status:.text(learning.miniStatus)) { action in
                action != .miniUndo || learning.miniGame?.history.isEmpty == false
            }
        }
        if session.mode == .training {
            guard let training,case .training=session.activity.place,let exercise=training.exercise else{return ControlBarModel()}
            return build(.training,status:.text(exercise.definition.title)) { action in
                action == .trainingTakeBack ? canTakeBack(training,exercise):TrainingPanel.canRetry(exercise)
            }
        }
        if session.mode == .lesson {
            let count=learning.current.beats.count
            let status=String(localized:"Lesson \(learning.lessonIndex+1) · \(learning.step+1) of \(count)",bundle:.checkmate)
            return build(learning.attemptStep ? .exercise:.lesson,status:.text(status),playing:learning.playing) { action in
                switch action {
                case .previousStep:return learning.step>0
                case .nextStep:return learning.step+1<count
                case .attemptUndo,.attemptRestart:return learning.attempt.hasMoves
                default:return true
                }
            }
        }
        if let puzzle=learning.activePuzzle {return build(.puzzle,status:.text(puzzle.title))}
        return ControlBarModel()
    }

    /// Bottom control bar for active Stage 0–5 board training sessions running on `GameWindow.board`.
    @MainActor static func boardTrainingBar(_ mode:NativeModel.ActiveBoardTraining,coordinator:PolgarTrainingCoordinator)->ControlBarModel {
        var bar=ControlBarModel()
        switch mode {
        case .microDrill:
            bar.leading=[ControlBarItem(action:.boardTrainingBack,symbol:.microBack,label:String(localized:"Map",bundle:.checkmate))]
            if let micro=coordinator.microDrills {
                bar.status = .text(micro.currentDrill.caption)
                if micro.currentDrill.kind == .checkmateVsStalemate {
                    bar.centre=[
                        ControlBarItem(action:.boardTrainingCheckmate,label:String(localized:"Checkmate",bundle:.checkmate),prominent:true),
                        ControlBarItem(action:.boardTrainingStalemate,label:String(localized:"Draw",bundle:.checkmate))
                    ]
                }
                var trailing:[ControlBarItem]=[ControlBarItem(action:.boardTrainingRestart,label:UnifiedVerb.tryAgain.title)]
                if case .completed=micro.feedback {
                    trailing.append(ControlBarItem(action:.boardTrainingNext,label:String(localized:"Next",bundle:.checkmate),prominent:true))
                }
                bar.trailing=trailing
            }
        case .puzzleDrill:
            let drill=coordinator.polgarDrill
            bar.leading=[ControlBarItem(action:.boardTrainingBack,symbol:.microBack,label:String(localized:"Workbench",bundle:.checkmate))]
            if let puzzle=drill.currentPuzzle {
                bar.status = .text(String(localized:"Puzzle #\(puzzle.id)",bundle:.checkmate))
            } else {
                bar.status = .text(String(localized:"Error Card",bundle:.checkmate))
            }
            let solved:Bool={switch drill.status {case .solved,.revealed:return true;default:return false}}()
            bar.trailing=[
                ControlBarItem(action:.boardTrainingHint,label:drill.hintsUsed >= 2 ? String(localized:"Reveal",bundle:.checkmate) : String(localized:"Hint",bundle:.checkmate),enabled:!solved),
                ControlBarItem(action:.boardTrainingRestart,label:UnifiedVerb.tryAgain.title)
            ]
            if drill.hasNextPuzzle {
                bar.trailing.append(ControlBarItem(action:.boardTrainingNext,label:String(localized:"Next",bundle:.checkmate),prominent:solved))
            }
        case .miniature(_,let idx,let total):
            let mini=coordinator.miniatureGuess
            bar.leading=[ControlBarItem(action:.boardTrainingBack,symbol:.microBack,label:String(localized:"Workbench",bundle:.checkmate))]
            bar.status = .text(String(localized:"Game \(idx + 1) of \(total)",bundle:.checkmate))
            bar.centre=[
                ControlBarItem(action:.boardTrainingPrev,symbol:.previous,label:String(localized:"Previous Position",bundle:.checkmate),enabled:mini.playedMoves.count > 0),
                ControlBarItem(action:.boardTrainingDiagram,label:String(localized:"Diagram",bundle:.checkmate),enabled:mini.currentGame != nil),
                ControlBarItem(action:.boardTrainingNext,symbol:.next,label:String(localized:"Next Position",bundle:.checkmate),enabled:mini.playedMoves.count < mini.fullGameRecords.count)
            ]
        case .endgame(let title,let idx,let total):
            bar.leading=[ControlBarItem(action:.boardTrainingBack,symbol:.microBack,label:String(localized:"Workbench",bundle:.checkmate))]
            bar.status = .text(title)
            bar.trailing=[
                ControlBarItem(action:.boardTrainingRestart,label:UnifiedVerb.tryAgain.title),
                ControlBarItem(action:.boardTrainingNext,label:String(localized:"Next",bundle:.checkmate),enabled:idx + 1 < total)
            ]
        case .opening(let idx,let total):
            bar.leading=[ControlBarItem(action:.boardTrainingBack,symbol:.microBack,label:String(localized:"Workbench",bundle:.checkmate))]
            bar.status = .text(String(localized:"Position \(idx + 1) of \(total)",bundle:.checkmate))
            bar.trailing=[
                ControlBarItem(action:.boardTrainingNext,label:String(localized:"Next",bundle:.checkmate),enabled:idx + 1 < total,prominent:coordinator.openingSRS.solved)
            ]
        case .sparring(let title):
            let sparring=coordinator.sparring
            bar.leading=[ControlBarItem(action:.boardTrainingBack,symbol:.microBack,label:String(localized:"Workbench",bundle:.checkmate))]
            bar.status = .text(sparring.finishedResult.map {String(localized:"Result: \($0)",bundle:.checkmate)} ?? title)
            bar.trailing=[
                ControlBarItem(action:.boardTrainingResign,label:String(localized:"Resign",bundle:.checkmate),enabled:sparring.finishedResult == nil)
            ]
        }
        return bar
    }

    /// Discovery-First Studio Control Bar (<= 5 items: status, Take Back, New Game, and optional contextual verb).
    @MainActor static func discoveryBar(_ controller:DiscoverySessionController)->ControlBarModel {
        var bar=build(.discovery,status:.text(controller.statusText)) {action in
            action == .discoveryTakeBack ? controller.canTakeBack : !controller.isThinking
        }
        if let pill=controller.actionPill {
            switch pill {
            case .introduceKnight:
                bar.leading.append(ControlBarItem(action:.discoveryIntroduceKnight,label:String(localized:"Place a Knight",bundle:.checkmate),enabled:!controller.isThinking,prominent:true))
            case .advanceFullBoard:
                bar.leading.append(ControlBarItem(action:.discoveryFullBoard,label:String(localized:"Full Board",bundle:.checkmate),enabled:!controller.isThinking))
            case .resetBoard:
                bar.leading.append(ControlBarItem(action:.discoveryReset,label:UnifiedVerb.tryAgain.title,enabled:!controller.isThinking,prominent:true))
            }
        }
        return bar
    }

    /// Whether a training exercise can take a move back now: a movement drill once it has moved, a game while its
    /// own rule allows; never once the exercise is finished. The bar and ⌘Z both ask this.
    @MainActor static func canTakeBack(_ training:TrainingController,_ exercise:TrainingController.Exercise)->Bool {
        guard !exercise.finished else{return false}
        if exercise.scenario.drill != nil{return exercise.movesUsed>0}
        return exercise.task == .game && training.canUndo(exercise)
    }


}

// MARK: Drawing

/// Draws a `ControlBarModel`: status and leading actions at the leading edge, the centre group centred under the
/// board, tools at the trailing edge. When the sides do not fit beside the centre, the bar takes two rows (sides
/// above, centre below) and reports it, so the window gives it the height and the board stays square.
struct ControlBarView:View {
    let model:ControlBarModel
    let perform:(ControlBarAction)->Void
    /// Called with the number of rows the bar needs now (1 to 3).
    let rowsChanged:(Int)->Void
    /// Called with where each control (by action) and the status were laid out, in the bar's own coordinates; the
    /// layout acceptance checks them at every board size.
    var framesChanged:([String:CGRect])->Void={_ in}
    /// The network game whose clocks show when the model asks for them, and its low-time warning.
    var network:NetworkGameController?=nil
    var lowTime:NetworkLowTimeWarning?=nil
    @State private var widths:[Int:CGFloat]=[:]
    static let groupGap:CGFloat=14,itemGap:CGFloat=4,rowHeight:CGFloat=32
    /// The narrowest a leading status may become before the bar takes another row; longer status text is shortened
    /// with an ellipsis instead, so a step with a long lesson name never changes the bar's height.
    static let statusMinimum:CGFloat=72

    /// The room a leading status keeps when nothing else leads.
    private static func statusReserve(_ model:ControlBarModel)->CGFloat {(!model.statusInCentre && model.status != nil && !model.hasLeadingControls) ? statusMinimum:0}
    /// Whether the bar fits one row in `width`, given its groups' widths. Only controls decide: a leading status
    /// keeps a minimum of room only when nothing else leads, and otherwise takes what is left or hides, so neither a
    /// long status nor a recovery button (Resume, Back) changes the bar's height and resizes the board.
    static func fitsOneRow(_ model:ControlBarModel,leading:CGFloat,centre:CGFloat,trailing:CGFloat,width:CGFloat)->Bool {
        let reserve=statusReserve(model)
        return max(leading+reserve,trailing)*2+centre+groupGap*2<=width
    }
    /// The rows the bar needs: one when the sides fit beside the centre; two when the sides fit beside each other
    /// above it; three (leading, trailing, centre) when even they do not.
    static func rows(_ model:ControlBarModel,leading:CGFloat,centre:CGFloat,trailing:CGFloat,width:CGFloat)->Int {
        if fitsOneRow(model,leading:leading,centre:centre,trailing:trailing,width:width){return 1}
        let reserve=statusReserve(model)
        // The upper row is leading, a spacer and trailing, with a gap on each side of the spacer.
        return leading+reserve+trailing+groupGap*2<=width ? 2:3
    }
    var body:some View {
        GeometryReader {geometry in
            let inner=geometry.size.width-Metrics.padding*2
            let leadingButtons=widths[0] ?? 0,trailingWidth=widths[2] ?? 0,centre=widths[1] ?? 0
            let rows=Self.rows(model,leading:leadingButtons,centre:centre,trailing:trailingWidth,width:inner)
            let side=rows==1 ? (inner-centre)/2-Self.groupGap:rows==2 ? inner-trailingWidth-Self.groupGap:inner
            Group {
                switch rows {
                case 1:
                    ZStack {
                        HStack(spacing:0){leading(room:side-leadingButtons);Spacer(minLength:0);trailing.background(measure(2))}
                        centreGroup(room:inner).background(measure(1))
                    }
                case 2:
                    VStack(spacing:Metrics.smallGap) {
                        HStack(spacing:Self.groupGap){leading(room:side-leadingButtons);Spacer(minLength:0);trailing.background(measure(2))}
                        centreGroup(room:inner).background(measure(1))
                    }
                default:
                    VStack(spacing:Metrics.smallGap) {
                        HStack(spacing:0){leading(room:side-leadingButtons);Spacer(minLength:0)}
                        HStack(spacing:0){Spacer(minLength:0);trailing.background(measure(2))}
                        centreGroup(room:inner).background(measure(1))
                    }
                }
            }
            .padding(.horizontal,Metrics.padding)
            .frame(width:geometry.size.width,height:geometry.size.height)
            .coordinateSpace(name:Self.space)
            .onAppear{rowsChanged(rows)}
            .onChange(of:rows){_,count in rowsChanged(count)}
        }
        .onPreferenceChange(BarWidths.self){widths=$0}
        .onPreferenceChange(BarFrames.self){framesChanged($0)}
    }
    static let space="control-bar"
    private func place(_ key:String)->some View {GeometryReader{Color.clear.preference(key:BarFrames.self,value:[key:$0.frame(in:.named(Self.space))])}}
    private func measure(_ index:Int)->some View {GeometryReader{Color.clear.preference(key:BarWidths.self,value:[index:$0.size.width])}}
    /// Leading actions at their full size, a group gap between groups, then the status within `room`, shortened when
    /// it does not fit. Their measured width is every leading group's together.
    private func leading(room:CGFloat)->some View {
        HStack(spacing:Self.groupGap) {
            if model.hasLeadingControls {
                HStack(spacing:Self.groupGap) {
                    if !model.leading.isEmpty{HStack(spacing:Self.itemGap){ForEach(model.leading){button($0)}}.modifier(BarGlassGroup())}
                    ForEach(Array(model.leadingGroups.enumerated()),id:\.offset){_,group in HStack(spacing:Self.itemGap){ForEach(group){button($0)}}.modifier(BarGlassGroup())}
                }.fixedSize().background(measure(0))
            }
            let statusRoom=room-(model.hasLeadingControls ? Self.groupGap:0)
            if !model.statusInCentre,let status=model.status,statusRoom>=Self.statusMinimum{StatusPill(status:status).frame(maxWidth:statusRoom,alignment:.leading).background(place("status"))}
        }
    }
    /// The centre group at its natural width: centred statuses are short by construction (turn, thinking, connecting).
    private func centreGroup(room:CGFloat)->some View {
        HStack(spacing:Self.groupGap) {
            if model.statusInCentre,let status=model.status{StatusPill(status:status).background(place("status"))}
            if model.clocks,let network,let lowTime{NetworkBarClocks(game:network,warning:lowTime).background(place("clocks"))}
            if !model.centre.isEmpty{HStack(spacing:Self.itemGap){ForEach(model.centre){button($0)}}.modifier(BarGlassGroup()).accessibilityElement(children:.contain).accessibilityLabel("Playback")}
        }.fixedSize()
    }
    private var trailing:some View {
        HStack(spacing:Self.groupGap) {
            if !model.trailing.isEmpty{HStack(spacing:Self.itemGap){ForEach(model.trailing){button($0)}}.modifier(BarGlassGroup())}
            ForEach(Array(model.trailingGroups.enumerated()),id:\.offset){_,group in HStack(spacing:Self.itemGap){ForEach(group){button($0)}}.modifier(BarGlassGroup())}
        }.fixedSize()
    }
    /// Each control is identified by its action, whatever its label says now, so checks can follow one slot.
    private func button(_ item:ControlBarItem)->some View {control(item).accessibilityIdentifier("bar-\(item.action)").background(place("\(item.action)"))}
    @ViewBuilder private func control(_ item:ControlBarItem)->some View {
        if let symbol=item.symbol {
            if item.menu.isEmpty {
                Button{perform(item.action)}label:{icon(symbol,primary:item.primary)}
                    .modifier(BarButtonStyle()).controlSize(.large).disabled(!item.enabled).help(Self.tooltip(item)).accessibilityLabel(item.label)
            } else if item.action == .more {
                Menu{entries(item)}label:{icon(symbol,primary:false)}
                    .menuStyle(.button).modifier(BarButtonStyle()).controlSize(.large).fixedSize().disabled(!item.enabled).help(Self.tooltip(item)).accessibilityLabel(item.label)
            } else {
                Menu{entries(item)}label:{icon(symbol,primary:false)}primaryAction:{perform(item.action)}
                    .menuStyle(.button).modifier(BarButtonStyle()).controlSize(.large).fixedSize().disabled(!item.enabled).help(Self.tooltip(item)).accessibilityLabel(item.label)
            }
        } else {
            Button(item.label){perform(item.action)}.modifier(BarButtonStyle(prominent:item.prominent)).controlSize(.large).disabled(!item.enabled).help(Self.tooltip(item))
        }
    }
    private func entries(_ item:ControlBarItem)->some View {ForEach(item.menu){entry in Button(entry.label){perform(entry.action)}.disabled(!entry.enabled).help(Self.tooltip(entry))}}
    /// The tooltip: what the control does, then its menu shortcut when it has one (B-17).
    static func tooltip(_ item:ControlBarItem)->String {let text=item.detail ?? item.label;return shortcut(item.action).map{"\(text) (\($0))"} ?? text}
    /// The shortcut of the menu item that performs the same action.
    static func shortcut(_ action:ControlBarAction)->String? {
        switch action {
        case .takeBack,.attemptUndo,.trainingTakeBack,.miniUndo,.discoveryTakeBack:return UnifiedVerb.takeBack.shortcutDisplay
        case .hint,.attemptHint,.trainingHint:return "⇧⌘H"
        case .newGame,.miniNewGame,.discoveryReset:return UnifiedVerb.newGame.shortcutDisplay
        case .flipBoard:return "⇧⌘F"
        case .playPause,.reviewPlayPause,.demoPlayPause:return "⌥⌘P"
        case .previousStep,.previousLesson,.reviewPrevious,.demoPrevious,.previewPrevious:return "⌘["
        case .nextStep,.nextLesson,.reviewNext,.demoNext,.previewNext:return "⌘]"
        case .stepFromStart:return "⌘R"
        default:return nil
        }
    }
    /// Every icon sits in the same square, so swapping play for pause or one chevron for two never resizes a slot.
    private func icon(_ symbol:AppSymbol,primary:Bool)->some View {
        symbol.image.imageScale(primary ? .large:.medium).frame(width:primary ? 26:20,height:20)
    }
}

/// The bar's buttons in Liquid Glass on macOS 26 and later (D-35), and the bordered styles before it. The style draws
/// the button only: its action, label, identifier and hit area are the same in both.
struct BarButtonStyle:ViewModifier {
    var prominent=false
    @ViewBuilder func body(content:Content)->some View {
        if #available(macOS 26,*) {content.buttonStyle(BarGlassButton(prominent:prominent))}
        else if prominent {content.buttonStyle(.borderedProminent)} else {content.buttonStyle(.bordered)}
    }
    /// Whether a prominent button's words are black rather than white on a tint of this colour (linear sRGB): white
    /// stays, as the system draws it, until its contrast with the tint falls under 3:1 (WCAG's least for large text
    /// and controls), as on a yellow, orange or green accent.
    static func darkLabel(onLinearRed red:Double,green:Double,blue:Double)->Bool {
        let luminance=0.2126*red+0.7152*green+0.0722*blue
        return 1.05/(luminance+0.05)<3
    }
}
/// A glass capsule with the bordered button's footprint: 8 points either side of the label, 28 high. The system glass
/// button is 12 points wider, which wraps the practice bar into a second row at 600 points and shrinks the board.
/// Dimming goes on the label: the glass draws in its own layer, which an opacity outside it does not reach. A disabled
/// button keeps a plain capsule, as a disabled bordered button keeps its bezel, and loses the tint; its words take the
/// system's disabled control text colour, the one the Details pane's disabled buttons use, so the two read alike.
@available(macOS 26,*) private struct BarGlassButton:ButtonStyle {
    let prominent:Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.self) private var environment
    func makeBody(configuration:Configuration)->some View {
        let base=configuration.label
            .padding(.horizontal,Metrics.barButtonHorizontalPadding)
            .frame(minHeight:Metrics.barButtonMinHeight)
            .foregroundStyle(foreground)
            .opacity(enabled && configuration.isPressed ? 0.8:1)
        if reduceTransparency {
            base
                .background(reduceTransparencyFill,in:Capsule())
                .overlay(Capsule().strokeBorder(Color(nsColor:.separatorColor),lineWidth:1))
                .contentShape(.capsule)
        } else {
            base
                .glassEffect(!enabled ? .regular:prominent ? .regular.tint(.accentColor).interactive():.regular.interactive(),in:.capsule)
                .contentShape(.capsule)
        }
    }
    private var reduceTransparencyFill:AnyShapeStyle {
        guard enabled else{return AnyShapeStyle(Color(nsColor:.controlBackgroundColor))}
        return prominent ? AnyShapeStyle(Color.accentColor):AnyShapeStyle(Color(nsColor:.controlBackgroundColor))
    }
    private var foreground:AnyShapeStyle {
        guard enabled else{return AnyShapeStyle(Color(nsColor:.disabledControlTextColor))}
        guard prominent else{return AnyShapeStyle(.primary)}
        let tint=Color.accentColor.resolve(in:environment)
        return AnyShapeStyle(BarButtonStyle.darkLabel(onLinearRed:Double(tint.linearRed),green:Double(tint.linearGreen),blue:Double(tint.linearBlue)) ? Color.black:Color.white)
    }
}
/// One group of bar buttons shares a glass container on macOS 26 and later, so neighbouring glass blends as one
/// surface; before it (or under Reduce Transparency) the group is drawn as it is.
struct BarGlassGroup:ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder func body(content:Content)->some View {
        if #available(macOS 26,*),!reduceTransparency {GlassEffectContainer(spacing:ControlBarView.itemGap){content}} else {content}
    }
}

/// The status as a small labelled pill: a turn dot with its words, a spinner with what is being worked out, or text.
struct StatusPill:View {
    let status:ControlBarStatus
    private var text:String {switch status{case .turn(_,let label),.working(let label),.text(let label):return label}}
    var body:some View {
        HStack(spacing:6) {
            switch status {
            case .turn(let side,let label):TurnIndicator(side:side,label:label).fixedSize();Text(label)
            case .working(let label):ProgressView().controlSize(.small).fixedSize();Text(label)
            case .text(let label):Text(label)
            }
        }
        .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
        .help(text).accessibilityElement(children:.ignore).accessibilityLabel(text).accessibilityAddTraits(.updatesFrequently)
    }
}

private struct BarFrames:PreferenceKey {
    static var defaultValue:[String:CGRect]=[:]
    static func reduce(value:inout [String:CGRect],nextValue:()->[String:CGRect]){value.merge(nextValue()){$1}}
}
private struct BarWidths:PreferenceKey {
    static var defaultValue:[Int:CGFloat]=[:]
    static func reduce(value:inout [Int:CGFloat],nextValue:()->[Int:CGFloat]){value.merge(nextValue()){$1}}
}
