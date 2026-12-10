import AppKit
import SwiftUI
import Combine
import QuartzCore
import ScreenCaptureKit
import CheckmateCore
final class BoardWindow:NSWindow {
    /// Arrow keys nothing focused handled step through the practice moves (`GameWindow.historyArrow`).
    override func keyDown(with event:NSEvent){if (windowController as? GameWindow)?.historyKey(event)==true{return};super.keyDown(with:event)}
    /// Edit ▸ Undo (⌘Z): a text field in focus handles it first; otherwise the window would answer it with its own
    /// empty undo manager and the game never heard it. It goes to the game window instead, which follows
    /// `NativeModel.undoAction`: a just-deleted review's restore, or the game's take back and undo turn.
    @objc func undo(_ sender:Any?){(windowController as? GameWindow)?.undo(sender)}
    override func validateMenuItem(_ item:NSMenuItem)->Bool {
        if item.action == #selector(undo(_:)),let controller=windowController as? GameWindow{return controller.validateMenuItem(item)}
        return super.validateMenuItem(item)
    }
    /// File ▸ Close (⌘W) and the close button ask the delegate here: AppKit's own performClose plays the alert sound
    /// when the close is refused, and a refusal here only means Quit's questions were answered with Cancel.
    override func performClose(_ sender:Any?){if delegate?.windowShouldClose?(self)==false{return};close()}
    var drawerViewport:NSRect?,drawerOrigins:ClosedRange<CGFloat>?
    override func setFrame(_ frameRect:NSRect,display flag:Bool){var frame=frameRect;if let available=drawerViewport{frame.origin.x=max(available.minX,min(available.maxX-frame.width,frame.minX));frame.origin.y=max(available.minY,min(available.maxY-frame.height,frame.minY))};if let range=drawerOrigins{frame.origin.x=max(range.lowerBound,min(range.upperBound,frame.minX))};super.setFrame(frame,display:flag)}
}
/// Drawers have fixed widths and open only from their toolbar buttons. A dragged divider would collapse one
/// behind the controller's back: its toggle then needed two clicks and the board moved instead of the window edge.
/// The system's sidebar and inspector toggles (View menu, toolbar) drive the window's drawers, whose state is the
/// window's `desiredLeft`/`desiredRight` (D-5, D-6): the split items themselves never collapse.
final class DrawerSplitViewController:NSSplitViewController {
    var drawerOpen:(_ sidebar:Bool)->Bool={_ in false},toggleDrawer:(_ sidebar:Bool)->Void={_ in}
    override func splitView(_ splitView:NSSplitView,effectiveRect proposedEffectiveRect:NSRect,forDrawnRect drawnRect:NSRect,ofDividerAt dividerIndex:Int)->NSRect {.zero}
    override func toggleSidebar(_ sender:Any?){toggleDrawer(true)}
    override func toggleInspector(_ sender:Any?){toggleDrawer(false)}
    override func validateUserInterfaceItem(_ item:any NSValidatedUserInterfaceItem)->Bool {
        let sidebar=item.action == #selector(toggleSidebar(_:))
        guard sidebar || item.action == #selector(toggleInspector(_:)) else{return super.validateUserInterfaceItem(item)}
        (item as? NSMenuItem)?.title=GameWindow.drawerTitle(sidebar:sidebar,open:drawerOpen(sidebar));return true
    }
}
/// The board-area title in the toolbar, centred on the board wherever the toolbar places it. The toolbar item is at
/// least 300 points wide and may grow into the free toolbar space, so a long title is not held to a fixed width.
final class BoardTitleView:NSView {
    weak var board:NSView?
    let label=textLabel(String(localized:"Practice · White vs Stockfish",bundle:.checkmate),.title3,.semibold),tabs=NSSegmentedControl(labels:[String(localized:"Game",bundle:.checkmate),String(localized:"Demonstration",bundle:.checkmate)],trackingMode:.selectOne,target:nil,action:nil)
    override init(frame:NSRect){
        super.init(frame:frame);addSubview(label);addSubview(tabs);label.alignment = .center;label.lineBreakMode = .byTruncatingTail;tabs.isHidden=true
        let minimum=widthAnchor.constraint(greaterThanOrEqualToConstant:300),maximum=widthAnchor.constraint(lessThanOrEqualToConstant:10_000);NSLayoutConstraint.activate([minimum,maximum])
    }
    required init?(coder:NSCoder){fatalError()}
    override var mouseDownCanMoveWindow:Bool {true}
    override var intrinsicContentSize:NSSize {NSSize(width:NSView.noIntrinsicMetric,height:28)}
    override func layout(){super.layout();syncCenter()}
    func syncCenter(){guard let board=board,let boardWindow=board.window,let ownWindow=window else{return};let screen=boardWindow.convertToScreen(NSRect(origin:board.convert(NSPoint(x:board.bounds.midX,y:0),to:nil),size:.zero)).origin;let center=convert(ownWindow.convertFromScreen(NSRect(origin:screen,size:.zero)).origin,from:nil).x;let labelWidth=Self.room(centre:center,span:bounds.width,board:board.bounds.width),tabWidth=min(280,labelWidth);label.frame=NSRect(x:center-labelWidth/2,y:4,width:labelWidth,height:20);tabs.frame=NSRect(x:center-tabWidth/2,y:0,width:tabWidth,height:28)}
    /// The title's width when centred at `centre` in a title area `span` wide: twice the distance to the nearer edge,
    /// so it stays centred on the board and inside the area, and never wider than the board (120 points at least).
    static func room(centre:CGFloat,span:CGFloat,board:CGFloat)->CGFloat {min(2*max(0,min(centre,span-centre)),max(120,board-Metrics.padding*2))}
}
/// Non-hit-testing full-size hosting view for root modal sheets so clicks and AX pass through to the board.
private final class PassThroughHostingView<Content:View>:NSHostingView<Content> {
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    override func accessibilityChildren()->[Any]? {[]}
}
@MainActor final class GameWindow:NSWindowController,NSWindowDelegate,NSToolbarDelegate,NSMenuItemValidation {
    let relationships=RelationshipController(),history=PracticeHistory()
    let model:NativeModel,board=BoardView(),split=DrawerSplitViewController(),main=NSViewController()
    var navigation:NSViewController!,inspector:NSViewController!
    let titleView=BoardTitleView(frame:NSRect(x:0,y:0,width:300,height:28))
    private(set) var controlsHeight:NSLayoutConstraint!
    /// Where the bar last laid out each control and its status, in the bar's coordinates (layout acceptance).
    private(set) var barFrames:[String:CGRect]=[:]
    var sidebarItem:NSSplitViewItem!,boardItem:NSSplitViewItem!,inspectorItem:NSSplitViewItem!,controls:NSHostingView<TransportContent>!,placeView:NSHostingView<PlacePageContent>!,puzzles:NSHostingView<PuzzleLibraryContent>!
    private(set) var playbackLineView:NSHostingView<LessonProgressContent>?
    private var shellSheetHostView:NSHostingView<ShellSheetHost>?
    private var playbackHeight:NSLayoutConstraint!
    private(set) var reviewWorkspaceView:NSHostingView<ReviewWorkspaceContent>!
    private var workspaceAboveControls:NSLayoutConstraint!,workspaceFill:NSLayoutConstraint!
    private(set) var trainingLibraryView:NSHostingView<TrainingLibraryHost>!
    var leftExtent:CGFloat {Metrics.left+split.splitView.dividerThickness}
    var rightExtent:CGFloat {Metrics.right+split.splitView.dividerThickness}
    /// How far the open drawers reach left of the board: the sidebar's width, or in a right-to-left layout, where
    /// AppKit puts the sidebar on the right, the inspector's. The board keeps its place by moving the window that far.
    func extentLeftOfBoard(sidebar:Bool,inspector:Bool)->CGFloat {split.splitView.userInterfaceLayoutDirection == .rightToLeft ? (inspector ? rightExtent:0):(sidebar ? leftExtent:0)}
    private var openExtentLeftOfBoard:CGFloat {extentLeftOfBoard(sidebar:!sidebarItem.isCollapsed,inspector:!inspectorItem.isCollapsed)}
    var availableFrameOverride:NSRect?
    private var fullscreen=false,fullscreenTransition=false
    private var normalCoreFrame:NSRect?
    private var fullscreenWidth:NSLayoutConstraint?
    var desiredLeft=false,desiredRight=false,animating=false,fixedBoardWidth:NSLayoutConstraint?,settings:SettingsWindow?
    private var observations:Set<AnyCancellable>=[]
    /// Several publishers change in one tick; they share one queued `refresh()`, cleared when it runs.
    private var refreshScheduled=false
    /// Shows a promotion menu at a point of a view and returns whether an item was chosen; tests answer it without a
    /// modal menu loop.
    var presentPromotionMenu:(NSMenu,NSPoint,NSView)->Bool={menu,point,view in menu.popUp(positioning:menu.items.first,at:point,in:view)}
    private var coreFrame:NSRect?
    private var fittedLayout=false
    /// Where the window last stood when fitting or the learner placed it: while fitted, a move from here is the learner's
    /// and carries the preferred frame with it, so a later drawer change or relaunch keeps it.
    private var fittedOrigin:NSPoint?
    private var announcedReviewIdentity=""
    private(set) var errorBanner:NSHostingView<StorageErrorBanner>?
    func setCoreFrame(_ frame:NSRect){coreFrame=frame;fittedOrigin=nil;fixedBoardWidth?.constant=frame.width;fixedBoardWidth?.isActive=true;window?.setFrame(frame,display:true);fittedOrigin=window?.frame.origin;window?.contentView?.layoutSubtreeIfNeeded()}
    private let titleID=NSToolbarItem.Identifier("checkmate.title")
    init(model:NativeModel){self.model=model
        let w=BoardWindow(contentRect:NSRect(x:0,y:0,width:Metrics.core,height:Metrics.core),styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
        super.init(window:w);w.title=String(localized:"Checkmate",bundle:.checkmate);w.isMovableByWindowBackground=true;w.titleVisibility = .hidden;w.titlebarSeparatorStyle = .none;w.titlebarAppearsTransparent=true;w.isReleasedWhenClosed=false;w.isRestorable=false;w.delegate=self;w.autorecalculatesKeyViewLoop=true;w.identifier=NSUserInterfaceItemIdentifier("main");w.collectionBehavior=[.fullScreenPrimary];w.tabbingMode = .disallowed
        main.view=BackgroundView();navigation=NSHostingController(rootView:SidebarContent(model:model));inspector=ToolbarInsetHostingController(rootView:DetailContent(session:model.session,learning:model.learning,model:model,voice:model.voice,relationships:relationships,history:history,inspect:{[weak self] mode in self?.toggleRelationship(mode)}))
        split.drawerOpen={[unowned self] in $0 ? desiredLeft:desiredRight};split.toggleDrawer={[unowned self] in $0 ? toggleLeft():toggleRight()}
        _ = split.view;split.splitView.autoresizingMask=[.width,.height];split.splitView.isVertical=true;split.splitView.dividerStyle = .thin
        sidebarItem=NSSplitViewItem(sidebarWithViewController:navigation);boardItem=NSSplitViewItem(viewController:main);inspectorItem=NSSplitViewItem(inspectorWithViewController:inspector)
        for (item,width) in [(sidebarItem!,Metrics.left),(inspectorItem!,Metrics.right)] {item.minimumThickness=width;item.maximumThickness=width;item.automaticMaximumThickness=width;item.preferredThicknessFraction=NSSplitViewItem.unspecifiedDimension;item.holdingPriority = .defaultHigh;item.canCollapse=true;item.canCollapseFromWindowResize=false;item.allowsFullHeightLayout=true;item.collapseBehavior = .preferResizingSplitViewWithFixedSiblings;item.titlebarSeparatorStyle = .none;item.isCollapsed=true}
        boardItem.minimumThickness=Metrics.minimum;boardItem.titlebarSeparatorStyle = .none;split.addSplitViewItem(sidebarItem);split.addSplitViewItem(boardItem);split.addSplitViewItem(inspectorItem);w.contentViewController=split
        let leftLimit=navigation.view.widthAnchor.constraint(lessThanOrEqualToConstant:Metrics.left),rightLimit=inspector.view.widthAnchor.constraint(lessThanOrEqualToConstant:Metrics.right);leftLimit.priority=NSLayoutConstraint.Priority(999);rightLimit.priority=NSLayoutConstraint.Priority(999);NSLayoutConstraint.activate([leftLimit,rightLimit])
        let toolbar=NSToolbar(identifier:"Checkmate.Native.Toolbar");toolbar.delegate=self;toolbar.displayMode = .iconOnly;toolbar.allowsUserCustomization=false;w.toolbar=toolbar;w.toolbarStyle = .unified
        installBoardCallbacks();buildBoardArea();observeModel()
        let restored=WindowGeometry.restored(model.session.state.window.frame,screens:NSScreen.screens.map(\.visibleFrame),size:Double(Metrics.core),minimum:Double(Metrics.minimum))
        fixedBoardWidth=main.view.widthAnchor.constraint(equalToConstant:restored.width);fixedBoardWidth!.isActive=true
        coreFrame=restored;w.setFrame(restored,display:false);refresh()
        desiredLeft=model.session.state.window.left;desiredRight=model.session.state.window.right
        DispatchQueue.main.async{self.boardItem.minimumThickness=Metrics.minimum;self.animateDrawers();self.model.session.reply()}
    }
    required init?(coder:NSCoder){fatalError()}
    /// Board input and the model's navigation and import callbacks.
    private func installBoardCallbacks(){
        // A lesson or review just opened starts clean, with its guidance showing.
        let opened={[weak self] in guard let self else{return};self.relationships.dismiss();self.board.cancelAnimation();self.refresh()}
        model.learning.onLessonOpened=opened;model.onReview=opened
        model.onFlipBoard={[weak self] in self?.flipBoard()}
        model.onOpenSettings={[weak self] in self?.showSettings()}
        board.peekFallbackOption=true
        board.onPeekHoldStart={[weak self] in self?.beginBoardPeek()}
        board.onPeekHoldEnd={[weak self] in
            guard let self,!self.board.isPeekHoldActive else{return}
            self.endBoardPeek()
        }
        board.onSpaceTap={[weak self] in
            guard let self else{return}
            if self.model.review.active,self.model.review.branch==nil {
                self.go(.playPause)
            } else if self.model.session.mode == .lesson,!self.model.review.active,!self.model.learning.mini {
                self.controls.rootView.perform(.playPause)
            } else {self.select(self.board.focus)}
        }
        board.onDoubleTapBoard={[weak self] in self?.explainBoard()}
        model.lessonPeek.objectWillChange.sink {[weak self] in self?.scheduleRefresh()}.store(in:&observations)
        // The review's key model (R-8): ←/→ along the line shown, ↑/↓ between alternatives, Home/End to its ends. Space
        // plays the original game; in an imagined line it chooses the focused square, as Return does.
        board.reviewKey={[weak self] key in guard key != 49,let self=self,self.model.review.active else{return false};guard let command=ReviewGo(key:key,imagined:self.model.review.branch != nil) else{return false};self.go(command);return true}
        board.dropReview={[weak self] data in self?.model.importReviewData(data)};board.dropRejected={[weak self] reason in self?.model.storageError=reason}
        model.review.objectWillChange.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        // The evaluation bar and best-move arrow follow the whole-game analysis as it fills in (R-17).
        model.reviewAnalyzer.objectWillChange.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        model.reviewRetry.objectWillChange.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        model.discovery.objectWillChange.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        model.$discoveryActive.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        model.$activeBoardTraining.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        model.$boardTrainingSelectedSquare.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        model.$boardTrainingBusy.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        model.polgarCoordinator.objectWillChange.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        model.discovery.onIllegalBounce={[weak self] from,legalDests,_ in
            let dropPoint=self?.lastDiscoveryDropPoint
            self?.lastDiscoveryDropPoint=nil
            self?.board.triggerIllegalBounce(from:from,droppedAt:dropPoint,legalDestinations:legalDests)
        }
        board.handleDiscoveryDrop={[weak self] from,to,point in
            guard let self else{return false}
            if self.model.activeBoardTraining == .microDrill {
                self.handleMicroDrillDrop(from:from,to:to,point:point)
                return true
            }
            guard self.model.discoveryActive else{return false}
            self.lastDiscoveryDropPoint=point
            Task { @MainActor [weak self] in
                await self?.model.discovery.handleDrop(from:from,to:to)
                self?.lastDiscoveryDropPoint=nil
                self?.refresh()
            }
            return true
        }
        history.choose={[weak self] index in self?.showPracticeMove(index)};history.objectWillChange.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        model.onImport={[weak self] in guard let self=self else{return};self.desiredLeft=self.model.session.state.window.left;self.model.session.state.window.right=self.desiredRight;self.animateDrawers()};board.onLayout={[weak self] in self?.titleView.needsLayout=true;self?.titleView.syncCenter()};board.activate={[weak self] square in self?.select(square)};board.canDrag={[weak self] square in self?.dragMoves(square) ?? false};model.movePlacedDirectly={[weak self] move in self?.board.isDropped(move) ?? false};board.inspectRelationship={[weak self] mode in self?.toggleRelationship(mode)};board.dismissRelationships={[weak self] in guard let self=self else{return false};let dismissed=self.relationships.dismiss();if dismissed{self.refresh()};return dismissed};board.clearSelection={[weak self] in guard let self=self else{return};if self.model.review.active{self.model.review.clearSelection();self.refresh()}else if self.model.activeBoardTraining != nil{self.model.boardTrainingSelectedSquare=nil;self.refresh()}else if self.model.discoveryActive{if let sel=self.model.discovery.selectedSquare{self.model.discovery.selectSourceSquare(sel);self.refresh()}}else if self.model.session.mode == .network{self.model.network.clearSelection();self.refresh()}else if self.model.session.mode == .practice{self.model.session.clearSelection()}else if let training=self.model.training,self.model.shownTrainingExercise != nil{training.clearSelection();self.refresh()}else{self.model.learning.clearSelection()}};titleView.board=board;titleView.tabs.target=self;titleView.tabs.action=#selector(selectTab)
    }
    private func showBoardCue(_ text:String) {
        guard !text.isEmpty,!model.reviewWorkspace,!model.discoveryActive else{return}
        // Refresh first so a source change cannot clear the new position's feedback.
        refresh()
        let sentence=text.range(of:". ").map{String(text[..<$0.lowerBound])+"."} ?? text
        board.wrongMoveCaption=(board.focus,sentence)
    }

    private var heldBoard:Position?
    private var heldActivity:Activity?
    private var heldSource:String?
    private var diagramMove:[String]?
    private var lastDiscoveryDropPoint:NSPoint?
    private func beginBoardPeek(explanationOnly:Bool=false) {
        let session=model.session,learning=model.learning
        guard model.fairness.engineHelpAllowed,!board.isHidden,!model.reviewWorkspace,!model.discoveryActive,
              session.mode != .network,shownHistoryPly==nil,!model.reviewRetry.hidesAnswer,
              !session.peekSnapshot.isActive,!model.lessonPeek.snapshot.isActive else{return}
        diagramMove=nil
        do {
            if session.mode == .practice,!model.review.active {
                try session.beginPeek(authoredLine:explanationOnly ? []:nil)
            } else {
                let side:String
                let fen:String
                var line:[String]?
                var engine:(any EngineService)?
                if let reviewFen=model.review.displayFEN,model.review.active {
                    fen=reviewFen
                    side=model.review.displayRules?.turn ?? "w"
                    engine=session.engine
                    model.review.pause()
                } else if learning.attemptStep {
                    fen=learning.attempt.rules.fen
                    side="w"
                    engine=session.engine
                } else {
                    // A teaching diagram can omit kings. Its authored move still illustrates the gesture.
                    if session.mode == .lesson,learning.playing {learning.pauseNarration()}
                    let moves=learning.activePuzzle?.exercise.kind=="move"
                        ? learning.activePuzzle?.exercise.referenceAnswer:board.arrows.first
                    side=moves?.first.flatMap{board.position[$0]}.map{String($0.prefix(1))}
                        ?? model.shownTrainingExercise?.scenario.learner ?? (learning.mini ? learning.miniLearnerSide:"w")
                    let standardStart=side=="w" && board.position==Onboarding.FirstMove.startingPieces
                    fen=standardStart ? NetworkStart.standard:Self.diagramFEN(board.position,side:side)
                    if let moves,moves.count==2,board.position[moves[0]] != nil {
                        if board.position.values.contains("wk"),board.position.values.contains("bk") {
                            line=[moves.joined()]
                        } else if !explanationOnly {
                            diagramMove=moves
                        }
                    } else if standardStart,session.mode == .lesson,!learning.mini {
                        engine=session.engine
                    }
                }
                try model.lessonPeek.beginPeek(fen:fen,learnerSide:side,authoredLine:explanationOnly ? []:line,engine:engine)
            }
            heldBoard=board.position
            heldSource=board.displaySource
            heldActivity=session.activity
            syncPeek()
        } catch {
            // Busy, suspended and hypothetical practice positions cannot start a Peek.
            endBoardPeek()
        }
    }

    private static func diagramFEN(_ board:Position,side:String)->String {
        let ranks=(1...8).reversed().map {rank in
            var row="",empty=0
            for file in Onboarding.FirstMove.files {
                guard let piece=board[file+String(rank)],let kind=piece.last else{empty+=1;continue}
                if empty>0 {row+=String(empty);empty=0}
                row+=piece.first=="w" ? kind.uppercased():kind.lowercased()
            }
            if empty>0 {row+=String(empty)}
            return row
        }
        return ranks.joined(separator:"/")+" "+side+" - - 0 1"
    }

    private func endBoardPeek() {
        heldActivity=nil
        heldSource=nil
        diagramMove=nil
        heldBoard=nil
        model.session.endPeek()
        model.lessonPeek.endPeek()
        syncPeek()
    }

    private func syncPeek() {
        let session=model.session
        let snapshot=session.peekSnapshot.isActive ? session.peekSnapshot:model.lessonPeek.snapshot
        if snapshot.isActive {
            guard model.fairness.engineHelpAllowed,!board.isHidden,heldActivity==session.activity,
                  heldSource==board.displaySource,heldBoard==board.position,shownHistoryPly==nil else{endBoardPeek();return}
        }
        board.peekThreats=snapshot.threats.map(\.targetSquare)
        board.peekThreatRays=snapshot.threats.map{($0.attackerSquare,$0.targetSquare)}
        var arrows=snapshot.ghostLine.map{[$0.from,$0.to]}
        if snapshot.isActive,arrows.isEmpty,let diagramMove {arrows=[diagramMove]}
        board.peekArrows=arrows
        var pieces=heldBoard ?? [:]
        board.peekGhostPieces=arrows.compactMap {arrow in
            guard let piece=pieces.removeValue(forKey:arrow[0]) else{return nil}
            pieces[arrow[1]]=piece
            return (piece,arrow[1],BoardOverlay.ghostPieceAlpha)
        }
    }

    private func explainBoard() {
        guard model.fairness.engineHelpAllowed,!model.discoveryActive else{return}
        let alreadyPeeking=model.lessonPeek.snapshot.isActive || model.session.peekSnapshot.isActive
        if !alreadyPeeking {beginBoardPeek(explanationOnly:true)}
        let text:String
        if model.lessonPeek.snapshot.isActive {text=model.lessonPeek.doubleTapExplanation()}
        else if model.session.peekSnapshot.isActive {text=model.session.doubleTapExplanation()}
        else{return}
        if !alreadyPeeking {endBoardPeek()}
        showBoardCue(text)
    }

    /// Board, place pages, activity controls and the shared sheet presenter.
    private func buildBoardArea(){
        controls=VisibleHostingView(rootView:TransportContent(session:model.session,learning:model.learning,voice:model.voice,review:model.review,network:model.network,newGame:{[weak self] in self?.newGame()},history:history,stepHistory:{[weak self] delta in _=self?.stepHistory(delta)},gameCommand:{[weak self] action in switch action{case .resign:self?.resign();case .flipBoard:self?.flipBoard();case .reviewNetworkGame:self?.model.reviewNetworkGame();default:break}},lowTime:NetworkLowTimeWarning{[weak model] in guard let model else{return};model.audio.lowTime(settings:model.session.state.settings)},continueWithStockfish:{[weak model] in model?.companion.disable();model?.session.continueWithStockfish()},resumeGame:{[weak model] in model?.resumeAfterFailedRestore()},training:model.training,discovery:model.discovery,discoveryActive:model.discoveryActive,boardTraining:model.activeBoardTraining,polgarCoordinator:model.polgarCoordinator,boardTrainingCommand:{[weak self] action in self?.handleBoardTrainingCommand(action)},openTrainingLibrary:{[weak model] in model?.trainingLibrary()},continueLesson:{[weak self] in guard let self else{return};self.model.continueLesson();self.announceLesson()},restartAttempt:{[weak model] in model?.requestRestartAttempt()},previousLessonEnd:{[weak self] in guard let self else{return};self.model.previousLessonEnd();self.announceLesson()},returnToOriginal:{[weak model] in guard let model else{return};model.review.clearBranch();model.saveReview()},rowsChanged:{[weak self] rows in self?.setControlRows(rows)},framesChanged:{[weak self] frames in self?.barFrames=frames},connectVoice:{[weak model] in model?.connectPracticeVoice()}));placeView=VisibleHostingView(rootView:PlacePageContent(model:model));placeView.sizingOptions=[];puzzles=VisibleHostingView(rootView:PuzzleLibraryContent(model:model,learning:model.learning,session:model.session))
        reviewWorkspaceView=VisibleHostingView(rootView:ReviewWorkspaceContent(model:model))
        // The workspace fills the board area through its constraints; its list would otherwise feed a size back into them
        // that changes with every layout pass (an endless Update Constraints loop).
        reviewWorkspaceView.sizingOptions=[];trainingLibraryView=VisibleHostingView(rootView:TrainingLibraryHost(model:model))
        for v in [board,controls!,placeView!,puzzles!,reviewWorkspaceView!,trainingLibraryView!] {main.view.addSubview(v);v.translatesAutoresizingMaskIntoConstraints=false}
        controlsHeight=controls.heightAnchor.constraint(equalToConstant:Metrics.header)
        NSLayoutConstraint.activate([controls.leadingAnchor.constraint(equalTo:main.view.leadingAnchor),controls.trailingAnchor.constraint(equalTo:main.view.trailingAnchor),controls.bottomAnchor.constraint(equalTo:main.view.safeAreaLayoutGuide.bottomAnchor),controlsHeight])
        // Errors sit above the board area, which yields its top to the banner while one shows: a banner that
        // overlaid the board swallowed clicks on the eighth rank. The board stays square, only smaller.
        let banner=VisibleHostingView(rootView:StorageErrorBanner(model:model));errorBanner=banner;banner.isHidden=model.storageError==nil
        main.view.addSubview(banner);banner.translatesAutoresizingMaskIntoConstraints=false
        NSLayoutConstraint.activate([banner.leadingAnchor.constraint(equalTo:main.view.safeAreaLayoutGuide.leadingAnchor),banner.trailingAnchor.constraint(equalTo:main.view.safeAreaLayoutGuide.trailingAnchor),banner.topAnchor.constraint(equalTo:main.view.safeAreaLayoutGuide.topAnchor)])
        model.$storageError.removeDuplicates().receive(on:RunLoop.main).sink{[weak self] message in guard let self=self else{return};self.errorBanner?.isHidden=message==nil;if let message=message{self.announce(message,on:self.errorBanner)}}.store(in:&observations)
        let sheetHost=PassThroughHostingView(rootView:ShellSheetHost(model:model))
        sheetHost.sizingOptions=[]
        shellSheetHostView=sheetHost
        main.view.addSubview(sheetHost);sheetHost.translatesAutoresizingMaskIntoConstraints=false
        NSLayoutConstraint.activate([sheetHost.leadingAnchor.constraint(equalTo:main.view.leadingAnchor),sheetHost.trailingAnchor.constraint(equalTo:main.view.trailingAnchor),sheetHost.topAnchor.constraint(equalTo:main.view.topAnchor),sheetHost.bottomAnchor.constraint(equalTo:main.view.bottomAnchor)])
        let playbackLine=VisibleHostingView(rootView:LessonProgressContent(model:model,review:model.review,session:model.session,learning:model.learning))
        playbackLineView=playbackLine
        main.view.addSubview(playbackLine);playbackLine.translatesAutoresizingMaskIntoConstraints=false
        playbackHeight=playbackLine.heightAnchor.constraint(equalToConstant:Metrics.playbackLineHeight)
        NSLayoutConstraint.activate([playbackLine.leadingAnchor.constraint(equalTo:main.view.leadingAnchor),playbackLine.trailingAnchor.constraint(equalTo:main.view.trailingAnchor),playbackLine.bottomAnchor.constraint(equalTo:controls.topAnchor),playbackHeight])
        // The transport is hidden while the workspace shows, so the workspace then runs down to the window's bottom edge
        // instead of keeping the transport's height empty.
        workspaceFill=reviewWorkspaceView.bottomAnchor.constraint(equalTo:main.view.safeAreaLayoutGuide.bottomAnchor,constant:-Metrics.smallGap)
        for v in [board,placeView!,puzzles!,reviewWorkspaceView!,trainingLibraryView!] {let top=v.topAnchor.constraint(equalTo:main.view.safeAreaLayoutGuide.topAnchor,constant:Metrics.smallGap);top.priority = .defaultHigh;NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo:main.view.safeAreaLayoutGuide.leadingAnchor,constant:Metrics.padding),v.trailingAnchor.constraint(equalTo:main.view.safeAreaLayoutGuide.trailingAnchor,constant:-Metrics.padding),top,v.topAnchor.constraint(greaterThanOrEqualTo:banner.bottomAnchor)]);let bottom=v.bottomAnchor.constraint(equalTo:playbackLine.topAnchor,constant:-Metrics.smallGap);bottom.isActive=true;if v===reviewWorkspaceView{workspaceAboveControls=bottom}}
    }
    /// Model changes refresh the window; moves animate and are announced.
    private func observeModel(){
        model.objectWillChange.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        model.network.objectWillChange.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        // The agreed hint's arrow follows the assistant (assistance plan A6). The inspector follows the agreed level
        // through the model, which redraws on every participation change.
        model.networkAssistant.objectWillChange.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        // The squares the network game's coach is speaking about (A10) light up as it speaks, and go when it stops.
        model.voice.$networkFocus.removeDuplicates().dropFirst().receive(on:RunLoop.main).sink{[weak self] _ in self?.refresh()}.store(in:&observations)
        // The training coach's spoken squares and highlights (mini-game plan WI-021) light up on the training board.
        model.voice.$trainingFocus.removeDuplicates().dropFirst().receive(on:RunLoop.main).sink{[weak self] _ in self?.refresh()}.store(in:&observations)
        model.trainingVoice?.$marks.removeDuplicates().dropFirst().receive(on:RunLoop.main).sink{[weak self] _ in self?.refresh()}.store(in:&observations)
        // VoiceOver hears the network game's moves, offers, result and clocks (LAN-play plan D10).
        model.network.announce={[weak self] text in self?.announce(text)}
        // Voice failures and the coach's answers reach VoiceOver (V-21); a failure's button opens its Settings pane (V-27).
        model.voiceHelp.announce={[weak self] text in self?.announce(text)};model.voiceHelp.showSettings={[weak self] category in self?.openSettings(category:category)}
        // D11: the permission help appears only on the two denial signals, and goes once access comes back.
        model.network.$permissionHelp.removeDuplicates().receive(on:RunLoop.main).sink{[weak self] shown in self?.syncPermissionHelp(shown)}.store(in:&observations)
        model.session.objectWillChange.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        model.learning.objectWillChange.sink{[weak self] _ in self?.scheduleRefresh()}.store(in:&observations)
        model.session.$error.removeDuplicates().receive(on:RunLoop.main).sink {[weak self] text in
            guard let self,let text,self.model.session.error==text else{return}
            self.showBoardCue(text)
        }.store(in:&observations)
        model.session.$preview.map{$0?.error}.removeDuplicates().receive(on:RunLoop.main).sink {[weak self] text in
            guard let self,let text,self.model.session.preview?.error==text else{return}
            self.showBoardCue(text)
        }.store(in:&observations)
        model.session.$message.removeDuplicates().receive(on:RunLoop.main).sink {[weak self] text in
            guard let self,!self.model.review.active,self.model.session.mode == .practice,
                  self.model.session.hintStep>0,self.model.session.message==text else{return}
            self.showBoardCue(text)
        }.store(in:&observations)
        let attemptCue={ [weak model] ()->String? in
            guard let model,!model.review.active,model.learning.attemptStep,let attempt=model.learning.attempt else{return nil}
            return attempt.notice ?? attempt.hints.last ?? attempt.judgement?.feedback
        }
        model.learning.$frame.map{_ in attemptCue()}.removeDuplicates().receive(on:RunLoop.main).sink { [weak self] text in
            guard let text,attemptCue()==text else{return}
            self?.showBoardCue(text)
        }.store(in:&observations)
        model.learning.$feedback.removeDuplicates().receive(on:RunLoop.main).sink {[weak self] text in
            guard let self,!text.isEmpty,self.model.learning.feedback==text,self.model.learning.activePuzzle != nil || self.model.learning.attemptStep else{return}
            self.showBoardCue(text)
        }.store(in:&observations)
        model.voice.$connection.removeDuplicates().receive(on:RunLoop.main).sink {[weak self] state in
            guard let self,state==self.model.voice.connection,case .failed(let reason)=state else{return}
            self.showBoardCue(reason)
        }.store(in:&observations)
        let undone=model.session.onUndo;model.session.onUndo={[weak self] in undone?();self?.board.cancelAnimation()}
        let sound=model.session.onMove;model.session.onMove={[weak self] move in sound?(move);guard let self=self else{return};self.board.animate(move,duration:Double(self.model.session.state.settings.pieceDuration)/1000);self.announce(move)}
        let miniSound=model.learning.onMiniMove;model.learning.onMiniMove={[weak self] move in miniSound?(move);guard let self else{return};self.board.animate(move,landing:self.model.learning.miniGame?.board,duration:Double(self.model.session.state.settings.pieceDuration)/1000);if self.model.learning.miniGame?.computer==true,move.color != self.model.learning.miniLearnerSide{self.announce(String(localized:"The computer played \(move.san).",bundle:.checkmate))}}
        let attemptSound=model.learning.onAttemptMove;model.learning.onAttemptMove={[weak self] move in attemptSound?(move);guard let self else{return};self.board.animate(move,landing:self.model.learning.attempt.board,duration:Double(self.model.session.state.settings.pieceDuration)/1000);self.announce(self.attemptAnnouncement(for:move))}
        let trainingSound=model.training?.onMove;model.training?.onMove={[weak self] move in trainingSound?(move);guard let self else{return};self.board.animate(move,duration:Double(self.model.session.state.settings.pieceDuration)/1000);self.announce(self.trainingAnnouncement(for:move))}
        if let training=model.training {
            training.$exercise.map { $0.map { $0.hintText ?? $0.feedback } ?? "" }
                .removeDuplicates().receive(on:RunLoop.main).sink {[weak self] text in
                    guard let self,!text.isEmpty,let exercise=self.model.shownTrainingExercise,
                          text==(exercise.hintText ?? exercise.feedback) else{return}
                    self.showBoardCue(text)
                }.store(in:&observations)
        }
        let attemptReset=model.learning.onAttemptReset;model.learning.onAttemptReset={[weak self] in attemptReset?();self?.board.cancelAnimation()}
        board.refusedDrop={[weak self] from,to in guard let self,self.model.learning.attemptStep,!self.model.review.active else{return};self.model.learning.attempt.refused(from:from,to:to)}
        let miniReset=model.learning.onMiniReset;model.learning.onMiniReset={[weak self] in miniReset?();self?.board.cancelAnimation()}
        model.learning.miniReview.onChangeDeferred{[weak self] in self?.syncMiniReviewSheet()}.store(in:&observations)
        // A network mini-game's review (protocol 1.3) uses the same sheet, opened from the network pane.
        model.network.miniReview.onChangeDeferred{[weak self] in self?.syncMiniReviewSheet()}.store(in:&observations)
    }
    /// The finished mini-game's review sheet follows its reviewer: shown when a result arrives, gone when it is
    /// dismissed or the review ends (restart, undo, leaving the game).
    private var miniReviewSheet:NSWindow?
    private func syncMiniReviewSheet(){
        // The lesson's or library's game, or the network game's: at most one of them asks for the sheet at a time.
        let reviewer=model.network.miniReview.sheetOpen ? model.network.miniReview:model.learning.miniReview
        if reviewer.sheetOpen,let review=reviewer.review {
            guard miniReviewSheet==nil,let window else{return}
            // Show on Board only for the lesson's or library's game: the network game's board is not the learning one.
            let learning=reviewer===model.learning.miniReview ? model.learning:nil
            let sheet=MiniGameReviewSheet.window(MiniGameReviewSheet(review:review,voice:model.voice,read:{[weak model] in model?.readMiniReviewAloud()},close:{[weak reviewer] in reviewer?.dismissSheet()},show:learning.map{learning in {[weak learning] in learning?.showMiniFact($0)}}))
            miniReviewSheet=sheet;window.beginSheet(sheet)
        } else if let sheet=miniReviewSheet {miniReviewSheet=nil;window?.endSheet(sheet)}
    }
    /// The open mini-game review sheet's content, for the acceptance scenario.
    var miniReviewSheetShown:Bool {miniReviewSheet?.sheetParent != nil}
    func toolbarDefaultItemIdentifiers(_ t:NSToolbar)->[NSToolbarItem.Identifier]{[.flexibleSpace,.toggleSidebar,.sidebarTrackingSeparator,.flexibleSpace,titleID,.flexibleSpace,.inspectorTrackingSeparator,.toggleInspector,.flexibleSpace]}
    func toolbarAllowedItemIdentifiers(_ t:NSToolbar)->[NSToolbarItem.Identifier]{toolbarDefaultItemIdentifiers(t)}
    func toolbar(_ t:NSToolbar,itemForItemIdentifier id:NSToolbarItem.Identifier,willBeInsertedIntoToolbar:Bool)->NSToolbarItem? {
        if id == .sidebarTrackingSeparator{return NSTrackingSeparatorToolbarItem(identifier:id,splitView:split.splitView,dividerIndex:0)};if id == .inspectorTrackingSeparator{return NSTrackingSeparatorToolbarItem(identifier:id,splitView:split.splitView,dividerIndex:1)}
        let item=NSToolbarItem(itemIdentifier:id)
        // AppKit builds the system toggles itself; this is only a fallback with the same action.
        if id == .toggleSidebar || id == .toggleInspector{item.action=id == .toggleSidebar ? #selector(NSSplitViewController.toggleSidebar(_:)):#selector(NSSplitViewController.toggleInspector(_:));item.target=split;item.isBordered=true;label(toolbarItem:item);return item}
        if id==titleID{item.view=titleView;item.isBordered=false;item.label=String(localized:"Current activity",bundle:.checkmate);return item}
        return nil
    }
    /// One noun per drawer, "Sidebar" and "Details", in the View menu, the toolbar and Help (D-6).
    static func drawerTitle(sidebar:Bool,open:Bool)->String {sidebar ? open ? String(localized:"Hide Sidebar",bundle:.checkmate):String(localized:"Show Sidebar",bundle:.checkmate):open ? String(localized:"Hide Details",bundle:.checkmate):String(localized:"Show Details",bundle:.checkmate)}
    /// The system toggle items keep their own action, which reaches the split controller; their label, image
    /// description and tooltip name the drawer, and the tooltip says whether it will open or close, as the View menu does.
    func label(toolbarItem item:NSToolbarItem){
        let sidebar=item.itemIdentifier == .toggleSidebar,label=sidebar ? String(localized:"Sidebar",bundle:.checkmate):String(localized:"Details",bundle:.checkmate),action=Self.drawerTitle(sidebar:sidebar,open:sidebar ? desiredLeft:desiredRight),shortcut=sidebar ? "⌃⌘S":"⌥⌘I",tip=String(localized:"\(action) (\(shortcut))",bundle:.checkmate,comment:"A toolbar tooltip: the action, then its keyboard shortcut")
        if item.label != label{item.label=label;item.paletteLabel=label};if item.toolTip != tip{item.toolTip=tip}
        if item.image?.accessibilityDescription != label{item.image=NSImage(systemSymbolName:sidebar ? "sidebar.left":"sidebar.right",accessibilityDescription:label)}
    }
    /// The system toolbar toggles reach the window controller too when the window itself is first responder.
    @objc func toggleSidebar(_ sender:Any?){split.toggleSidebar(sender)}
    @objc func toggleInspector(_ sender:Any?){split.toggleInspector(sender)}
    func toolbarWillAddItem(_ notification:Notification){if let item=notification.userInfo?["item"] as? NSToolbarItem,item.itemIdentifier == .toggleSidebar || item.itemIdentifier == .toggleInspector{label(toolbarItem:item)}}
    private func syncDrawerToggles(){for item in window?.toolbar?.items ?? [] where item.itemIdentifier == .toggleSidebar || item.itemIdentifier == .toggleInspector{label(toolbarItem:item)}}
    /// The board-area label: the activity, then what it shows. Its parts stay apart, so a translation can order them.
    static func boardLabel(title:String,subtitle:String)->String {subtitle.isEmpty ? title:String(localized:"\(title) · \(subtitle)",bundle:.checkmate,comment:"The board-area title: the activity, then what it shows")}
    /// The window's own title and subtitle are the board-area label's parts, for the Window menu, Mission Control and
    /// VoiceOver (D-10); the title bar stays hidden, so the centred label is the only one drawn.
    private func setTitle(_ title:String,subtitle:String=""){titleView.label.stringValue=Self.boardLabel(title:title,subtitle:subtitle);if window?.title != title{window?.title=title};if window?.subtitle != subtitle{window?.subtitle=subtitle}}
    @objc func toggleLeft(){desiredLeft.toggle();rememberPanes();animateDrawers()}
    @objc func toggleRight(){desiredRight.toggle();rememberPanes();animateDrawers();refresh()}
    private func rememberPanes(){model.session.state.window.left=desiredLeft;model.session.state.window.right=desiredRight;model.session.emit(semantic:false,save:true)}

    func animateDrawers(){
        guard !animating,!fullscreenTransition,let window=window else{return}
        let changeLeft=sidebarItem.isCollapsed==desiredLeft,changeRight=inspectorItem.isCollapsed==desiredRight
        guard changeLeft || changeRight else{return};animating=true
        let width=fixedBoardWidth ?? main.view.widthAnchor.constraint(equalToConstant:main.view.frame.width);fixedBoardWidth=width
        let available=availableFrameOverride ?? window.screen?.visibleFrame ?? window.frame
        let core=coreFrame ?? window.frame,left=desiredLeft ? leftExtent:0,right=desiredRight ? rightExtent:0
        var target=NSRect(x:core.minX-extentLeftOfBoard(sidebar:desiredLeft,inspector:desiredRight),y:core.minY,width:core.width+left+right,height:core.height)
        fittedLayout=fullscreen || !available.contains(target)
        if !fullscreen {
            target.size.width=min(target.width,available.width);target.origin.x=max(available.minX,min(available.maxX-target.width,target.minX));target.size.height=min(target.height,available.height);target.origin.y=max(available.minY,min(available.maxY-target.height,target.minY))
        }
        // Drawers too wide for the screen never squeeze the board below its fitted floor; the window then runs past the screen.
        let targetCore=fullscreen ? max(1,split.view.bounds.width-left-right):max(Metrics.minimumFitted,target.width-left-right)
        if !fullscreen{target.size.width=targetCore+left+right}
        let targetWidth=fullscreen ? split.view.bounds.width:target.width
        boardItem.minimumThickness=min(Metrics.minimum,max(Metrics.minimumFitted,targetCore))
        let outward = !fullscreen && !fittedLayout && abs(main.view.frame.width-core.width)<1
        sidebarItem.collapseBehavior = fullscreen ? .preferResizingSiblingsWithFixedSplitView:.preferResizingSplitViewWithFixedSiblings
        inspectorItem.collapseBehavior=sidebarItem.collapseBehavior
        sidebarItem.preferredThicknessFraction=outward ? NSSplitViewItem.unspecifiedDimension:Metrics.left/targetWidth
        inspectorItem.preferredThicknessFraction=outward ? NSSplitViewItem.unspecifiedDimension:Metrics.right/targetWidth
        // Keep the center explicit in fullscreen too: AppKit otherwise restores
        // its sidebar autosave size and squeezes the board to its minimum.
        width.isActive = true
        if !fullscreen,let native=window as? BoardWindow{native.drawerViewport=available;native.drawerOrigins=min(window.frame.minX,target.minX)...max(window.frame.minX,target.minX)}
        NSAnimationContext.runAnimationGroup{context in
            context.allowsImplicitAnimation=true;context.duration=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0:Metrics.drawerAnimation;context.timingFunction=CAMediaTimingFunction(name:.easeInEaseOut)
            width.constant=targetCore
            if changeLeft{sidebarItem.animator().isCollapsed = !desiredLeft}
            if changeRight{inspectorItem.animator().isCollapsed = !desiredRight}
        } completionHandler:{[weak self] in MainActor.assumeIsolated{guard let self=self else{return};self.window?.contentView?.layoutSubtreeIfNeeded();self.titleView.syncCenter();(self.window as? BoardWindow)?.drawerOrigins=nil;(self.window as? BoardWindow)?.drawerViewport=nil;self.fittedOrigin=self.window?.frame.origin;self.animating=false;self.animateDrawers()}}
    }

    @objc func selectTab(){model.session.selectPresentation(titleView.tabs.selectedSegment==1)}
    func select(_ sq:String){
        guard !model.reviewWorkspace,!model.session.peekSnapshot.isActive,!model.lessonPeek.snapshot.isActive else{return}
        if model.review.active,model.reviewRetry.hidesAnswer{retry(sq);return}
        if model.review.active{if let from=model.review.selected,model.review.displayRules?.moves(from).contains(where:{$0.to==sq && $0.promotion != nil})==true{let shown=reviewPromotionKey;showPromotionMenu(at:sq,action:#selector(promoteReview(_:))){ReviewPromotion(from:from,to:sq,piece:$0,shown:shown)};return};do{try model.review.selectSquare(sq)}catch{showError(error)};refresh();return}
        if let mode=model.activeBoardTraining,model.session.mode != .network {
            selectBoardTraining(sq,mode:mode)
            return
        }
        if model.discoveryActive {
            // P0-2: Select source squares synchronously on @MainActor so BoardView.mouseDragged sees `board.selected == press.square`.
            if model.discovery.selectSourceSquare(sq) {
                refresh()
                return
            }
            if let from=model.discovery.selectedSquare {
                Task { @MainActor [weak self] in
                    await self?.model.discovery.handleDrop(from:from,to:sq)
                    self?.refresh()
                }
            }
            return
        }

        let s=model.session
        // The network game takes its own input (LAN-play plan D9): no practice or lesson handling, and the piece
        // inspector only at the level both players agreed (assistance plan A1).
        if s.mode == .network {
            let game=model.network
            // Board insight (assistance plan A1): while inspecting, a click picks the piece to inspect, except a dot of
            // the selected piece, which leaves inspection and plays, as in practice.
            if relationships.mode != nil{let plays=game.canMove && game.selected != sq && game.destinations.contains(sq);if plays{relationships.dismiss()}else{game.click(sq);relationships.select(board.position[sq] == nil ? nil:sq);refresh();return}}
            if let from=game.selected,game.destinations.contains(sq),game.needsPromotion(from:from,to:sq){let shown=game.revision;showPromotionMenu(at:sq,action:#selector(promoteNetwork(_:))){NetworkPromotion(from:from,to:sq,piece:$0,revision:shown)};return}
            game.click(sq);refresh();return
        }
        // Inspection hides the move dots but not the move: a playable destination of the inspected piece leaves
        // inspection and plays, so P or A pressed by accident can never make a legal move unplayable.
        if s.mode == .practice,shownHistoryPly != nil{refuseHistoryMove();return}
        let attempt=model.learning.attemptStep ? model.learning.attempt:nil
        if relationships.mode != nil{let plays=s.mode == .practice && s.selected != sq && s.inspection?.legalNow==true && s.destinations.contains(sq) || attempt.map{$0.selected != sq && $0.destinations.contains(sq)} == true;if plays{relationships.dismiss()}else{if s.mode == .practice{do{try s.inspectPiece(sq)}catch{showError(error)}};relationships.select(board.position[sq] == nil ? nil:sq);refresh();return}}
        if s.mode == .practice {
        if let from=s.selected,s.inspection?.legalNow==true,s.destinations.contains(sq),(s.presentationHidden || s.preview==nil && s.demonstration==nil) {let promotion=s.rules.moves(from).contains{$0.to==sq && $0.promotion != nil};if promotion {let shown=practiceGame;showPromotionMenu(at:sq,action:#selector(promote(_:))){PracticePromotion(from:from,to:sq,piece:$0,game:shown)};return}}
        do{try s.select(sq)}catch{showError(error)}
    }else if let training=model.training,model.shownTrainingExercise != nil{training.click(sq);askTrainingPromotion(training,reaching:sq)}
    else if model.learning.attemptStep,let from=model.learning.attempt.selected,model.learning.attempt.destinations.contains(sq),model.learning.attempt.needsPromotion(from:from,to:sq) {let shown=model.learning.attempt.identity;showPromotionMenu(at:sq,action:#selector(promoteAttempt(_:))){AttemptPromotion(from:from,to:sq,piece:$0,identity:shown)};return}
    else{model.learning.click(sq)};refresh()}
    /// A lesson exercise's promotion, bound to the attempt and move it was offered for: a choice made after the attempt
    /// moved on (an undo, a restart, another step) does nothing.
    struct AttemptPromotion {let from:String,to:String,piece:String,identity:String}
    @objc func promoteAttempt(_ item:NSMenuItem){guard let choice=item.representedObject as? AttemptPromotion,!model.review.active,!model.reviewWorkspace,model.learning.attemptStep,model.learning.attempt.identity==choice.identity else{refresh();return};model.learning.attempt.play(from:choice.from,to:choice.to,promotion:choice.piece);refresh()}
    /// A network-game promotion, bound to the position the menu was opened over: one answered meanwhile does nothing.
    struct NetworkPromotion {let from:String,to:String,piece:String,revision:Int}
    @objc func promoteNetwork(_ item:NSMenuItem){guard let choice=item.representedObject as? NetworkPromotion,model.session.mode == .network,!model.review.active,model.network.revision==choice.revision else{refresh();return};model.network.play(from:choice.from,to:choice.to,promotion:choice.piece);refresh()}
    /// The exercise shown on the board, if a training exercise (not the library or a library mini-game) is open.
    /// Dragging applies where selecting a piece and then a square plays a move; marking and route exercises stay
    /// click-only, and in practice only the learner's own pieces drag.
    func dragMoves(_ square:String)->Bool {
        guard !model.reviewWorkspace,relationships.mode==nil else{return false}
        if model.review.active{return true}
        if let mode=model.activeBoardTraining,model.session.mode != .network {
            return canDragBoardTraining(square,mode:mode)
        }
        if model.discoveryActive {
            return !model.discovery.isThinking && board.position[square]?.hasPrefix(model.discovery.boardEngine.turn) == true
        }
        let l=model.learning,s=model.session
        if s.mode == .network{return model.network.canDrag(square)}
        if s.mode == .practice{return shownHistoryPly==nil && board.position[square]?.first.map(String.init)==s.humanSide}
        // Selecting squares is click-only; a piece the learner moves may be dragged.
        if let exercise=model.shownTrainingExercise{return !exercise.finished && (exercise.task == .move || exercise.task == .game && model.training?.games.thinking == false) && board.position[square]?.first.map(String.init)==exercise.scenario.learner}
        if l.attemptStep{return l.attempt.learnerToMove && board.position[square]?.first=="w"}
        return l.mini || l.activePuzzle != nil && l.exercise?.kind=="move"
    }
    /// The promotion choices at a square; each item carries `payload(piece)` for its action. Returns whether one was chosen.
    @discardableResult private func showPromotionMenu(at sq:String,action:Selector,payload:(String)->Any)->Bool {
        let menu=NSMenu()
        // Each piece answers to its letter alone (B-13); Queen opens under the pointer, highlighted.
        for (title,piece,tip) in [(String(localized:"Queen",bundle:.checkmate),"q",String(localized:"Promote to a queen",bundle:.checkmate)),(String(localized:"Rook",bundle:.checkmate),"r",String(localized:"Promote to a rook",bundle:.checkmate)),(String(localized:"Bishop",bundle:.checkmate),"b",String(localized:"Promote to a bishop",bundle:.checkmate)),(String(localized:"Knight",bundle:.checkmate),"n",String(localized:"Promote to a knight",bundle:.checkmate))]{let item=NSMenuItem(title:title,action:action,keyEquivalent:piece);item.keyEquivalentModifierMask=[];item.target=self;item.image=promotionImage(piece);item.toolTip=tip;item.representedObject=payload(piece);menu.addItem(item)}
        return presentPromotionMenu(menu,board.squareRect(sq).origin,board)
    }
    /// A training promotion, bound to the attempt, its saved revision and the move the menu was opened for: a choice
    /// made after any of them changed (an agent's action, a restart, a cancel) does nothing.
    struct TrainingPromotion {let from:String,to:String,piece:String,attempt:String,revision:Int}
    /// Whether `pending` is still the shown exercise's open promotion, for the attempt and revision it was offered on.
    private func trainingPromotionOpen(from:String,to:String,attempt:String,revision:Int)->Bool {
        guard let exercise=model.shownTrainingExercise,!exercise.finished,let pending=exercise.pendingPromotion else{return false}
        return pending.from==from && pending.to==to && exercise.snapshot.id==attempt && exercise.snapshot.revision==revision
    }
    /// A move to the last rank asks for its piece through the board's menu, as practice does; closing the menu without
    /// a choice cancels the promotion, which counts nothing. Only the click that reached the promotion square asks; one
    /// left open by an agent keeps the drawer's chooser.
    private func askTrainingPromotion(_ training:TrainingController,reaching sq:String){
        guard let exercise=model.shownTrainingExercise,!exercise.finished,let pending=exercise.pendingPromotion,pending.to==sq else{return}
        let attempt=exercise.snapshot.id,revision=exercise.snapshot.revision
        let chosen=showPromotionMenu(at:pending.to,action:#selector(promoteTraining(_:))){TrainingPromotion(from:pending.from,to:pending.to,piece:$0,attempt:attempt,revision:revision)}
        if !chosen,trainingPromotionOpen(from:pending.from,to:pending.to,attempt:attempt,revision:revision){training.cancelPromotion()}
    }
    @objc func promoteTraining(_ item:NSMenuItem){guard let choice=item.representedObject as? TrainingPromotion,!model.review.active,let training=model.training,trainingPromotionOpen(from:choice.from,to:choice.to,attempt:choice.attempt,revision:choice.revision) else{refresh();return};training.attempt(from:choice.from,to:choice.to,promotion:choice.piece);refresh()}
    private func promotionImage(_ piece:String)->NSImage {
        let symbol=["q":"♛","r":"♜","b":"♝","n":"♞"][piece] ?? ""
        let size=NSSize(width:Metrics.promotionIconSize,height:Metrics.promotionIconSize)
        let image=NSImage(size:size,flipped:false){rect in
            (symbol as NSString).draw(in:rect,withAttributes:[.font:NSFont.systemFont(ofSize:rect.height),.foregroundColor:NSColor.black]);return true
        };image.isTemplate=true;return image
    }
    /// The review position a promotion menu was opened over; the menu's run loop lets an agent move the review meanwhile.
    private var reviewPromotionKey:String {model.review.identity+":\(model.review.branchPly)"}
    /// A choice applies only to the position and piece the menu was opened for; one changed meanwhile is ignored.
    /// A square for retry mode (R-18); a promotion asks for its piece first.
    private func retry(_ sq:String,promotion:String?=nil){
        if promotion==nil,let from=model.review.selected,model.review.displayRules?.moves(from).contains(where:{$0.to==sq && $0.promotion != nil})==true{let shown=reviewPromotionKey;showPromotionMenu(at:sq,action:#selector(promoteReview(_:))){ReviewPromotion(from:from,to:sq,piece:$0,shown:shown)};return}
        let retry=model.reviewRetry;Task{@MainActor [weak self] in do{try await retry.choose(sq,promotion:promotion ?? "q")}catch{self?.showError(error)};self?.refresh()};refresh()
    }
    /// A review promotion, bound to the piece selected and the review position (`reviewPromotionKey`) it was offered over.
    struct ReviewPromotion {let from:String,to:String,piece:String,shown:String}
    @objc func promoteReview(_ item:NSMenuItem){guard let choice=item.representedObject as? ReviewPromotion,model.review.active,model.review.selected==choice.from,reviewPromotionKey==choice.shown else{refresh();return};if model.reviewRetry.hidesAnswer{retry(choice.to,promotion:choice.piece);return};do{try model.review.selectSquare(choice.to,promotion:choice.piece)}catch{showError(error)};refresh()}
    /// A practice promotion chosen from the menu, bound to the exact game position the menu was opened over.
    struct PracticePromotion {let from:String,to:String,piece:String,game:(generation:Int,position:Int,history:[String])}
    /// The menu's run loop lets an agent replace the game meanwhile; an identical position in another game is not this one.
    @objc func promote(_ item:NSMenuItem){guard let choice=item.representedObject as? PracticePromotion,stillShowing(choice.game,exactly:true) else{refresh();return};do{try model.session.playWhite(from:choice.from,to:choice.to,promotion:choice.piece)}catch{showError(error)};refresh()}
    func toggleRelationship(_ mode:RelationshipMode){guard !model.review.active,!model.reviewWorkspace,!model.discoveryActive,model.session.mode != .network || model.network.inspectable,model.shownTrainingExercise==nil,let selected=board.selected,board.position[selected] != nil else{return};relationships.toggle(mode,selected:selected);refresh()}
    @objc func showProtection(){toggleRelationship(.protected)}
    @objc func showAttacks(){toggleRelationship(.attacked)}
    @objc func dismissInspection(){relationships.dismiss();refresh()}
    /// VoiceOver hears every practice move as it lands, with check, mate or a draw, as sighted players see it.
    private func announce(_ move:MoveRecord){if let text=announcement(for:move){announce(text)}}
    /// What VoiceOver hears for a move that just landed; nil outside practice or during review.
    func announcement(for move:MoveRecord)->String? {
        let s=model.session;guard s.mode == .practice,!model.review.active else{return nil}
        let played=move.color==s.humanSide ? String(localized:"You played \(move.san).",bundle:.checkmate):move.color=="w" ? String(localized:"White played \(move.san).",bundle:.checkmate):String(localized:"Black played \(move.san).",bundle:.checkmate)
        let mine=move.color==s.humanSide
        let after=s.rules.checkmate ? (mine ? String(localized:"Checkmate. You win.",bundle:.checkmate):String(localized:"Checkmate.",bundle:.checkmate)):s.rules.check ? (mine ? String(localized:"Check.",bundle:.checkmate):String(localized:"Your king is in check.",bundle:.checkmate)):s.rules.draw ? String(localized:"The game is drawn.",bundle:.checkmate):""
        return Sentences.join(played,after)
    }
    /// What VoiceOver hears when a lesson exercise move lands: the move, check or mate, and the exercise's outcome.
    func attemptAnnouncement(for move:MoveRecord)->String {
        let attempt=model.learning.attempt!,rules=attempt.rules
        let played=move.color=="w" ? String(localized:"You played \(move.san).",bundle:.checkmate):String(localized:"The computer played \(move.san).",bundle:.checkmate)
        let after=rules.checkmate ? String(localized:"Checkmate.",bundle:.checkmate):rules.check ? (move.color=="w" ? String(localized:"Check.",bundle:.checkmate):String(localized:"Your king is in check.",bundle:.checkmate)):rules.draw ? String(localized:"The game is drawn.",bundle:.checkmate):""
        let feedback=attempt.judgement?.feedback ?? ""
        switch attempt.phase {case .achieved?:return Sentences.join(played,after,String(localized:"Well done!",bundle:.checkmate),feedback);case .offTrack?,.failed?:return Sentences.join(played,after,feedback);default:return Sentences.join(played,after)}
    }
    /// What VoiceOver hears when a training move lands: who played it, and check or mate from its notation. The
    /// exercise's result is in its feedback, which the drawer and the bar show.
    func trainingAnnouncement(for move:MoveRecord)->String {
        let learner=move.color==model.shownTrainingExercise?.scenario.learner
        let played=learner ? String(localized:"You played \(move.san).",bundle:.checkmate):String(localized:"The opponent played \(move.san).",bundle:.checkmate)
        let after=move.san.hasSuffix("#") ? String(localized:"Checkmate.",bundle:.checkmate):move.san.hasSuffix("+") ? (learner ? String(localized:"Check.",bundle:.checkmate):String(localized:"Your king is in check.",bundle:.checkmate)):""
        return Sentences.join(played,after)
    }
    /// The bar takes a second row when its sides no longer fit beside the centre group; the board yields the height.
    private func setControlRows(_ rows:Int){let height=Metrics.header+CGFloat(max(0,rows-1))*(ControlBarView.rowHeight+Metrics.smallGap);if controlsHeight.constant != height{controlsHeight.constant=height}}
    /// An arrow that crossed into another lesson says where the learner now is.
    private func announceLesson(){announce(String(localized:"Now in \(model.learning.localizedTitle(index:model.learning.lessonIndex)).",bundle:.checkmate))}
    func announce(_ text:String,on element:Any?=nil){NSAccessibility.post(element:element ?? board as Any,notification:.announcementRequested,userInfo:[.announcement:text,.priority:NSAccessibilityPriorityLevel.high.rawValue])}
    private func scheduleRefresh(){if refreshScheduled{return};refreshScheduled=true;DispatchQueue.main.async{[weak self] in self?.refresh()}}
    func refresh(){refreshScheduled=false;defer{syncPeek()};syncDrawerToggles();syncMenus();let s=model.session,l=model.learning
        // The learner's own side sits nearest them in practice, training and a review of their own game; lessons and
        // other reviews keep White at the bottom. Flip Board turns what is shown over until something else is (B-6);
        // the network game keeps its own flip. A mini-game played from Black against the computer puts Black nearest.
        let natural:Bool
        if model.review.active {
            natural=model.review.document.flatMap(model.reviewLearnerSide)=="b"
        } else if let mode=model.activeBoardTraining,s.mode != .network {
            natural=boardTrainingBlackAtBottom(mode)
        } else {
            natural=(model.discoveryActive && s.mode != .network) ? false:s.mode == .practice && s.humanSide=="b" || model.shownTrainingExercise?.scenario.learner=="b" || s.mode == .network && model.network.blackAtBottom || l.mini && l.miniGame?.computer==true && l.miniLearnerSide=="b"
        }
        board.blackAtBottom = !model.reviewWorkspace && natural != (s.mode != .network && flipped==boardSubject)
        model.boardOrientation.show(blackAtBottom:board.blackAtBottom)
        board.reviewNavigation=model.review.active
        board.evaluation=model.review.active && !model.reviewWorkspace ? model.review.evaluationShare:nil
        // The same score in words: nil with the bar, and nil while engine help is withheld (shownScore is then nil).
        board.evaluationLabel=board.evaluation==nil ? nil:model.review.shownScore.flatMap(ReviewFormat.evaluationLabel)
        let showsCaption = !model.reviewWorkspace && !model.review.active && !model.discoveryActive && model.activeBoardTraining == nil && (s.mode == .lesson && !l.mini || s.mode == .practice && model.restoreResumePending)
        let stripHeight=showsCaption ? Metrics.captionStripHeight:Metrics.playbackLineHeight
        if playbackHeight.constant != stripHeight {playbackHeight.constant=stripHeight}
        controls.rootView.boardTraining=model.activeBoardTraining
        controls.rootView.polgarCoordinator=model.polgarCoordinator
        placeView.isHidden=(model.placePage == nil && !showsNetworkLobby) || model.activeBoardTraining != nil
        reviewWorkspaceView.isHidden = !model.reviewWorkspace || model.placePage != nil;controls.isHidden=model.reviewWorkspace;if workspaceFill.isActive != model.reviewWorkspace{workspaceAboveControls.isActive=false;workspaceFill.isActive=model.reviewWorkspace;workspaceAboveControls.isActive = !model.reviewWorkspace}

        trainingLibraryView.isHidden=true
        if model.reviewWorkspace{clearDiscoveryBoardOverlaysIfNeeded();board.isHidden=true;puzzles.isHidden=true;setTitle(model.placePage?.title ?? String(localized:"Game review",bundle:.checkmate));titleView.label.isHidden=false;titleView.tabs.isHidden=true;return}
        board.theme=s.state.settings.boardTheme
        if model.review.active{clearDiscoveryBoardOverlaysIfNeeded();let review=model.review;applyBoard(reviewPresentation(review));board.relationshipMode=nil;board.relationshipConnectors=[]
            if announcedReviewIdentity != review.identity{announcedReviewIdentity=review.identity;let node=review.document?.nodes[review.nodeID];let announcement=review.branch==nil ? (node?.san).map{String(localized:"Review, \(node?.fullmove ?? 1), \(PieceName.side(node?.side=="b" ? "b":"w")), \($0)",bundle:.checkmate,comment:"Announced when a review opens: move number, side, move")} ?? String(localized:"Review, \(node?.fullmove ?? 1), \(PieceName.side(node?.side=="b" ? "b":"w")), starting position",bundle:.checkmate,comment:"Announced when a review opens at the start: move number, side"):String(localized:"Imagined line, move \(review.branchPly)",bundle:.checkmate);announce(announcement)}
            board.isHidden=false;puzzles.isHidden=true;setTitle(String(localized:"Review",bundle:.checkmate),subtitle:review.branch==nil ? String(localized:"Original game",bundle:.checkmate):String(localized:"Imagined line",bundle:.checkmate));titleView.label.isHidden=false;titleView.tabs.isHidden=true;board.needsDisplay=true;return}

        if let mode=model.activeBoardTraining,s.mode != .network {
            controls.rootView.discoveryActive=false
            applyBoardTraining(mode)
            return
        }

        if model.discoveryActive,s.mode != .network {
            controls.rootView.discoveryActive=true
            let p=discoveryPresentation()
            applyBoard(p)
            board.elasticIllegalBounceEnabled=true
            board.checkThreatRays=model.discovery.threatRays.map {(from:$0.from,to:$0.to)}
            if let cap=model.discovery.activeCaption {
                board.wrongMoveCaption=(cap.anchorSquare ?? board.focus,cap.text)
            } else {
                board.wrongMoveCaption=nil
            }
            board.relationshipMode=nil
            board.relationshipConnectors=[]
            board.isHidden=false
            puzzles.isHidden=true
            trainingLibraryView.isHidden=true
            setTitle(model.discovery.statusText)
            titleView.label.isHidden=false
            titleView.tabs.isHidden=true
            board.needsDisplay=true
            return
        }
        clearDiscoveryBoardOverlaysIfNeeded()

        // An exercise's own presentation replaces the activity's before relationships read the selection; it offers no inspection.
        var shown=s.mode == .network ? networkPresentation():model.shownTrainingExercise.map(trainingPresentation) ?? activityPresentation()
        if model.shownTrainingExercise != nil{relationships.dismiss()}
        // The network board offers inspection only at board insight or more (assistance plan A1), from its own position.
        let network=s.mode == .network,inspectable=network && model.network.inspectable
        if network && !inspectable{relationships.dismiss()}
        relationships.update(board:shown.position,fen:network ? model.network.fen:s.mode == .practice ? s.displayFen:l.attemptStep ? l.attempt.rules.fen:nil,selected:model.shownTrainingExercise==nil && (!network || inspectable) ? shown.selected:nil,identity:network ? model.network.identity:s.displayIdentity)
        if let report=relationships.report{shown.selected=report.square;shown.destinations=[];shown.attacked=[];shown.arrows=[];shown.guards=[];shown.highlights.removeAll{$0.kind != "check" && $0.kind != "no"}}
        applyBoard(shown)
        board.relationshipMode=relationships.report?.mode
        board.relationshipConnectors=relationships.report?.relations.map{RelationshipConnector(source:$0.square,target:relationships.report!.square,limited:$0.limited)} ?? []
        board.needsDisplay=true
        let library=s.mode == .puzzles && l.activePuzzle==nil
        let trainingLibrary=model.training != nil && s.activity.place == .trainingLibrary
        board.isHidden=library || trainingLibrary || showsNetworkLobby
        puzzles.isHidden = !library
        trainingLibraryView.isHidden = !trainingLibrary
        // A network game's notice follows its title ("Ana vs Ben · You're watching"), so it is seen with the details drawer closed too.
        if s.mode == .network{setTitle(model.network.title,subtitle:model.network.notice ?? "")}
        else if s.mode == .practice{setTitle(String(localized:"Practice",bundle:.checkmate),subtitle:s.humanSide=="b" ? String(localized:"Black vs Stockfish",bundle:.checkmate):String(localized:"White vs Stockfish",bundle:.checkmate))}
        else if s.mode == .puzzles{setTitle(String(localized:"Quick puzzles",bundle:.checkmate))}
        else if l.mini{setTitle(l.miniKind.title)}
        else if s.mode == .training{setTitle(model.shownTrainingExercise?.definition.title ?? String(localized:"Training",bundle:.checkmate))}
        else {setTitle(l.localizedTitle(index:l.lessonIndex),subtitle:l.attemptStatus ?? "")}
        let temporary=s.preview != nil || s.demonstration != nil;titleView.label.isHidden=temporary;titleView.tabs.isHidden = !temporary;titleView.tabs.setLabel(s.demonstration != nil ? String(localized:"Demonstration",bundle:.checkmate):String(localized:"Try a Move",bundle:.checkmate),forSegment:1);titleView.tabs.selectedSegment=s.presentationHidden ? 0:1;titleView.needsLayout=true
    }
    /// Everything the board shows for one activity. Each builder sets every field, so nothing from the previous
    /// activity survives a switch; `applyBoard` is the one place the board receives it.
    /// `source` names what the board shows (a review, its preview, a lesson, a demonstration, which practice game or
    /// mini-game run…), independent of the position: an animation belongs to one source, so switching to another with the
    /// same pieces (a new game from the start position included) still ends it.
    private struct BoardPresentation {var source:String,position:Position,selected:String?=nil,destinations:[String]=[],playable:Bool=true,dropsAnywhere:Bool=false,attacked:[String]=[],highlights:[Highlight]=[],arrows:[[String]]=[],guards:[[String]]=[],counts:[String]=[],motion:PieceMotion?=nil}
    /// The last move's two squares, then the king in check, if any.
    private static func moveHighlights(last move:(from:String,to:String)?,check rules:(any NetworkBoardModel)?=nil)->[Highlight] {
        let king=rules.flatMap{$0.check ? TrainingGeometry.square(of:$0.turn+"k",on:$0.board):nil}
        return (move.map{[Highlight(sq:$0.from,kind:"last"),Highlight(sq:$0.to,kind:"last")]} ?? [])+(king.map{[Highlight(sq:$0,kind:"check")]} ?? [])
    }
    private func clearDiscoveryBoardOverlaysIfNeeded() {
        controls.rootView.discoveryActive=false
        if board.elasticIllegalBounceEnabled || !board.starSquares.isEmpty || !board.lavaZones.isEmpty || !board.lavaRays.isEmpty || !board.checkThreatRays.isEmpty || board.blindfoldHideMotion {
            board.elasticIllegalBounceEnabled=false
            board.starSquares=[]
            board.lavaZones=[]
            board.lavaRays=[]
            board.checkThreatRays=[]
            board.blindfoldHideMotion=false
            board.wrongMoveCaption=nil
        }
    }

    // MARK: - Stage 0–5 Interactive Board Training Runners

    private struct BoardTrainingPromotion {
        let mode:NativeModel.ActiveBoardTraining
        let from:String
        let to:String
        let piece:String
    }

    private func boardTrainingBlackAtBottom(_ mode:NativeModel.ActiveBoardTraining)->Bool {
        let c=model.polgarCoordinator
        switch mode {
        case .microDrill:return false
        case .puzzleDrill:return c.polgarDrill.sideToMove == "b"
        case .miniature:return c.miniatureGuess.currentGame?.sideToMove == "b"
        case .endgame:return c.endgameLab.learnerSide == "b"
        case .opening:return c.openingSRS.activeNode?.side == "b"
        case .sparring:return c.sparring.learnerSide == "b"
        }
    }

    private func canDragBoardTraining(_ square:String,mode:NativeModel.ActiveBoardTraining)->Bool {
        guard !model.boardTrainingBusy else{return false}
        let c=model.polgarCoordinator
        switch mode {
        case .microDrill:
            guard let micro=c.microDrills else{return false}
            if micro.currentDrill.kind == .starCapture || micro.currentDrill.kind == .dangerAvoidance {
                return square == micro.activeSquare
            }
            if micro.currentDrill.kind == .checkmateVsStalemate {return false}
            return !micro.destinations(from:square).isEmpty
        case .puzzleDrill:
            let drill=c.polgarDrill
            guard drill.status == .solving || {if case .refuting=drill.status {return true};return false}() else{return false}
            return drill.board[square]?.hasPrefix(drill.currentTurn) == true
        case .miniature:
            let mini=c.miniatureGuess
            guard case .awaitingGuess=mini.phase else{return false}
            return mini.board[square]?.hasPrefix(mini.currentTurn) == true
        case .endgame:
            let end=c.endgameLab
            guard end.status == .playing,end.currentTurn == end.learnerSide else{return false}
            return end.board[square]?.hasPrefix(end.learnerSide) == true
        case .opening:
            let op=c.openingSRS
            guard !op.solved else{return false}
            return op.board[square]?.hasPrefix(op.currentTurn) == true
        case .sparring:
            let spar=c.sparring
            guard spar.finishedResult == nil,spar.currentTurn == spar.learnerSide else{return false}
            return spar.board[square]?.hasPrefix(spar.learnerSide) == true
        }
    }

    private func handleMicroDrillDrop(from:String,to:String,point:NSPoint) {
        guard let micro=model.polgarCoordinator.microDrills else{return}
        if micro.requiresPromotion(from:from,to:to) {
            let shownMode=NativeModel.ActiveBoardTraining.microDrill
            showPromotionMenu(at:to,action:#selector(promoteBoardTraining(_:))){BoardTrainingPromotion(mode:shownMode,from:from,to:to,piece:$0)}
            return
        }
        let fb=micro.attemptMove(from:from,to:to)
        model.boardTrainingSelectedSquare=nil
        applyMicroDrillFeedback(fb,from:from,droppedAt:point)
        refresh()
    }

    private func applyMicroDrillFeedback(_ fb:MicroDrillSession.StepFeedback,from:String,droppedAt point:NSPoint?) {
        let settings=model.session.state.settings
        switch fb {
        case .starCollected:
            model.audio.playMicroSFX(.starCollect,settings:settings)
        case .completed:
            model.audio.playMicroSFX(.islandClear,settings:settings)
            model.polgarCoordinator.refreshSummary()
        case .illegalBounce(let sq,let dests):
            model.audio.playMicroSFX(.elasticBounce,settings:settings)
            board.triggerIllegalBounce(from:sq,droppedAt:point,legalDestinations:dests)
        case .lavaRefutation(_,let caught):
            model.audio.playMicroSFX(.lavaOops,settings:settings)
            if let micro=model.polgarCoordinator.microDrills {
                board.triggerIllegalBounce(from:from,droppedAt:point,legalDestinations:micro.destinations(from:from))
            }
            board.wrongMoveCaption=(caught,String(localized:"Danger square!",bundle:.checkmate))
        case .wrongMoveRefutation(_,let target):
            model.audio.playMicroSFX(.lavaOops,settings:settings)
            board.wrongMoveCaption=(target,String(localized:"Try another move.",bundle:.checkmate))
        default:
            break
        }
    }

    private func selectBoardTraining(_ sq:String,mode:NativeModel.ActiveBoardTraining) {
        guard !model.boardTrainingBusy else{return}
        let c=model.polgarCoordinator
        switch mode {
        case .microDrill:
            guard let micro=c.microDrills else{return}
            if micro.currentDrill.kind == .checkmateVsStalemate {return}
            if micro.currentDrill.kind == .starCapture || micro.currentDrill.kind == .dangerAvoidance {
                guard let active=micro.activeSquare else{return}
                if sq == active {
                    model.boardTrainingSelectedSquare=active
                    refresh()
                    return
                }
                let fb=micro.attemptMove(from:active,to:sq)
                model.boardTrainingSelectedSquare=nil
                applyMicroDrillFeedback(fb,from:active,droppedAt:nil)
                refresh()
                return
            }
            if let from=model.boardTrainingSelectedSquare,from != sq {
                let legal=micro.destinations(from:from)
                if legal.contains(sq) {
                    if micro.requiresPromotion(from:from,to:sq) {
                        showPromotionMenu(at:sq,action:#selector(promoteBoardTraining(_:))){BoardTrainingPromotion(mode:mode,from:from,to:sq,piece:$0)}
                        return
                    }
                    let fb=micro.attemptMove(from:from,to:sq)
                    model.boardTrainingSelectedSquare=nil
                    applyMicroDrillFeedback(fb,from:from,droppedAt:nil)
                    refresh()
                    return
                }
            }
            if !micro.destinations(from:sq).isEmpty {
                model.boardTrainingSelectedSquare=sq
            } else {
                model.boardTrainingSelectedSquare=nil
            }
            refresh()

        case .puzzleDrill:
            let drill=c.polgarDrill
            if case .refuting=drill.status {drill.clearRefutation()}
            guard drill.status == .solving else{return}
            if let from=model.boardTrainingSelectedSquare,from != sq,(drill.commitLineMode || drill.legalDestinations(from:from).contains(sq)) {
                if !drill.commitLineMode,drill.requiresPromotion(from:from,to:sq) {
                    showPromotionMenu(at:sq,action:#selector(promoteBoardTraining(_:))){BoardTrainingPromotion(mode:mode,from:from,to:sq,piece:$0)}
                    return
                }
                submitBoardTrainingMove(mode:mode,from:from,to:sq,promotion:"q")
                return
            }
            if drill.commitLineMode ? drill.board[sq] != nil : drill.board[sq]?.hasPrefix(drill.currentTurn) == true {
                model.boardTrainingSelectedSquare=sq
            } else {
                model.boardTrainingSelectedSquare=nil
            }
            refresh()

        case .miniature:
            let mini=c.miniatureGuess
            guard case .awaitingGuess=mini.phase else{return}
            if let from=model.boardTrainingSelectedSquare,from != sq,mini.legalDestinations(from:from).contains(sq) {
                if mini.requiresPromotion(from:from,to:sq) {
                    showPromotionMenu(at:sq,action:#selector(promoteBoardTraining(_:))){BoardTrainingPromotion(mode:mode,from:from,to:sq,piece:$0)}
                    return
                }
                submitBoardTrainingMove(mode:mode,from:from,to:sq,promotion:"q")
                return
            }
            if mini.board[sq]?.hasPrefix(mini.currentTurn) == true {
                model.boardTrainingSelectedSquare=sq
            } else {
                model.boardTrainingSelectedSquare=nil
            }
            refresh()

        case .endgame:
            let end=c.endgameLab
            guard end.status == .playing,end.currentTurn == end.learnerSide else{return}
            if let from=model.boardTrainingSelectedSquare,from != sq,end.legalDestinations(from:from).contains(sq) {
                if end.requiresPromotion(from:from,to:sq) {
                    showPromotionMenu(at:sq,action:#selector(promoteBoardTraining(_:))){BoardTrainingPromotion(mode:mode,from:from,to:sq,piece:$0)}
                    return
                }
                submitBoardTrainingMove(mode:mode,from:from,to:sq,promotion:"q")
                return
            }
            if end.board[sq]?.hasPrefix(end.learnerSide) == true {
                model.boardTrainingSelectedSquare=sq
            } else {
                model.boardTrainingSelectedSquare=nil
            }
            refresh()

        case .opening:
            let op=c.openingSRS
            guard !op.solved else{return}
            if let from=model.boardTrainingSelectedSquare,from != sq,op.legalDestinations(from:from).contains(sq) {
                if op.requiresPromotion(from:from,to:sq) {
                    showPromotionMenu(at:sq,action:#selector(promoteBoardTraining(_:))){BoardTrainingPromotion(mode:mode,from:from,to:sq,piece:$0)}
                    return
                }
                submitBoardTrainingMove(mode:mode,from:from,to:sq,promotion:"q")
                return
            }
            if op.board[sq]?.hasPrefix(op.currentTurn) == true {
                model.boardTrainingSelectedSquare=sq
            } else {
                model.boardTrainingSelectedSquare=nil
            }
            refresh()

        case .sparring:
            let spar=c.sparring
            guard spar.finishedResult == nil,spar.currentTurn == spar.learnerSide else{return}
            if let from=model.boardTrainingSelectedSquare,from != sq,spar.legalDestinations(from:from).contains(sq) {
                if spar.requiresPromotion(from:from,to:sq) {
                    showPromotionMenu(at:sq,action:#selector(promoteBoardTraining(_:))){BoardTrainingPromotion(mode:mode,from:from,to:sq,piece:$0)}
                    return
                }
                submitBoardTrainingMove(mode:mode,from:from,to:sq,promotion:"q")
                return
            }
            if spar.board[sq]?.hasPrefix(spar.learnerSide) == true {
                model.boardTrainingSelectedSquare=sq
            } else {
                model.boardTrainingSelectedSquare=nil
            }
            refresh()
        }
    }

    @objc func promoteBoardTraining(_ item:NSMenuItem) {
        guard let choice=item.representedObject as? BoardTrainingPromotion,model.activeBoardTraining == choice.mode else{refresh();return}
        if case .microDrill=choice.mode,let micro=model.polgarCoordinator.microDrills {
            let fb=micro.attemptMove(from:choice.from,to:choice.to,promotion:choice.piece)
            model.boardTrainingSelectedSquare=nil
            applyMicroDrillFeedback(fb,from:choice.from,droppedAt:nil)
            refresh()
            return
        }
        submitBoardTrainingMove(mode:choice.mode,from:choice.from,to:choice.to,promotion:choice.piece)
    }

    private func submitBoardTrainingMove(mode:NativeModel.ActiveBoardTraining,from:String,to:String,promotion:String) {
        let c=model.polgarCoordinator
        model.boardTrainingSelectedSquare=nil
        switch mode {
        case .microDrill:
            break
        case .puzzleDrill:
            model.boardTrainingBusy=true
            Task { @MainActor [weak self] in
                guard let self else{return}
                defer {self.model.boardTrainingBusy=false;self.refresh()}
                do {
                    let ok=try await c.polgarDrill.submitMove(from:from,to:to,promotion:promotion)
                    if ok,case .solved=c.polgarDrill.status {
                        c.refreshSummary()
                    }
                } catch {
                    self.showError(error)
                }
            }
        case .miniature:
            let needsPromo=c.miniatureGuess.requiresPromotion(from:from,to:to)
            let uci=from + to + (needsPromo ? promotion : "")
            c.perform {_ = try c.miniatureGuess.submitGuess(uci:uci)}
            refresh()
        case .endgame:
            let needsPromo=c.endgameLab.requiresPromotion(from:from,to:to)
            let uci=from + to + (needsPromo ? promotion : "")
            model.boardTrainingBusy=true
            Task { @MainActor [weak self] in
                guard let self else{return}
                defer {self.model.boardTrainingBusy=false;self.refresh()}
                do {
                    try await c.endgameLab.playLearnerMove(uci:uci)
                } catch {
                    self.showError(error)
                }
            }
        case .opening:
            let needsPromo=c.openingSRS.requiresPromotion(from:from,to:to)
            let uci=from + to + (needsPromo ? promotion : "")
            model.boardTrainingBusy=true
            Task { @MainActor [weak self] in
                guard let self else{return}
                defer {self.model.boardTrainingBusy=false;self.refresh()}
                do {
                    _ = try await c.openingSRS.submitMove(uci:uci)
                } catch {
                    self.showError(error)
                }
            }
        case .sparring:
            let needsPromo=c.sparring.requiresPromotion(from:from,to:to)
            let uci=from + to + (needsPromo ? promotion : "")
            model.boardTrainingBusy=true
            Task { @MainActor [weak self] in
                guard let self else{return}
                defer {self.model.boardTrainingBusy=false;self.refresh()}
                do {
                    try await c.sparring.playLearnerMove(uci:uci)
                    if c.sparring.finishedResult != nil {
                        c.refreshSummary()
                    }
                } catch {
                    self.showError(error)
                }
            }
        }
    }

    private func handleBoardTrainingCommand(_ action:ControlBarAction) {
        guard let mode=model.activeBoardTraining else{return}
        let c=model.polgarCoordinator
        switch action {
        case .boardTrainingBack:
            model.exitBoardTraining(returnToHub:true)
        case .boardTrainingHint:
            if case .puzzleDrill=mode {
                _ = c.polgarDrill.requestHint()
            }
        case .boardTrainingRestart:
            model.boardTrainingSelectedSquare=nil
            switch mode {
            case .microDrill:c.microDrills?.restartCurrentDrill()
            case .puzzleDrill:c.perform {try c.polgarDrill.restartCurrentPuzzle()}
            case .endgame:c.perform {try c.endgameLab.restartCurrentEndgame()}
            default:break
            }
        case .boardTrainingNext:
            model.boardTrainingSelectedSquare=nil
            switch mode {
            case .microDrill:_ = c.microDrills?.advanceToNextDrill()
            case .puzzleDrill:c.perform {_ = try c.polgarDrill.nextPuzzle()}
            case .miniature:c.perform {try c.miniatureGuess.seek(index:min(c.miniatureGuess.fullGameRecords.count,c.miniatureGuess.playedMoves.count + 1))}
            case .endgame:model.advanceEndgame(delta:1)
            case .opening:model.advanceOpeningNode(delta:1)
            default:break
            }
        case .boardTrainingPrev:
            if case .miniature=mode {
                c.perform {try c.miniatureGuess.seek(index:max(0,c.miniatureGuess.playedMoves.count - 1))}
            }
        case .boardTrainingDiagram:
            if case .miniature=mode {
                c.perform {try c.miniatureGuess.jumpToDiagram()}
            }
        case .boardTrainingResign:
            if case .sparring=mode {
                c.perform {try c.sparring.resign()}
            }
        case .boardTrainingCheckmate:
            if case .microDrill=mode,let micro=c.microDrills {
                let fb=micro.submitStatus("checkmate")
                applyMicroDrillFeedback(fb,from:micro.checkKingSquare ?? "e1",droppedAt:nil)
            }
        case .boardTrainingStalemate:
            if case .microDrill=mode,let micro=c.microDrills {
                let fb=micro.submitStatus("stalemate")
                applyMicroDrillFeedback(fb,from:micro.checkKingSquare ?? "e1",droppedAt:nil)
            }
        default:
            break
        }
        refresh()
    }

    private func applyBoardTraining(_ mode:NativeModel.ActiveBoardTraining) {
        let c=model.polgarCoordinator
        board.relationshipMode=nil
        board.relationshipConnectors=[]
        board.isHidden=false
        puzzles.isHidden=true
        trainingLibraryView.isHidden=true
        titleView.label.isHidden=false
        titleView.tabs.isHidden=true

        switch mode {
        case .microDrill:
            guard let micro=c.microDrills else{return}
            let selected:String?=model.boardTrainingSelectedSquare ?? micro.activeSquare
            let dests=selected.map {micro.destinations(from:$0)} ?? []
            var highlights:[Highlight]=[]
            if let king=micro.checkKingSquare {
                highlights.append(Highlight(sq:king,kind:"check"))
            }
            let p=BoardPresentation(
                source:"micro:\(micro.currentDrill.id)",
                position:micro.board,
                selected:selected,
                destinations:dests,
                playable:true,
                dropsAnywhere:true,
                highlights:highlights
            )
            applyBoard(p)
            board.starSquares=micro.remainingStars
            board.lavaZones=micro.lavaZones
            board.lavaRays=micro.lavaRays.map {(from:$0.from,to:$0.to)}
            board.checkThreatRays=micro.checkThreatRays.map {(from:$0.from,to:$0.to)}
            board.elasticIllegalBounceEnabled=true
            board.blindfoldHideMotion=false
            setTitle(micro.currentIsland.title,subtitle:micro.currentDrill.caption)

        case .puzzleDrill(let title):
            let drill=c.polgarDrill
            let selected=model.boardTrainingSelectedSquare
            let dests=selected.map {drill.legalDestinations(from:$0)} ?? []
            var highlights:[Highlight]=[]
            if let last=drill.playedHistory.last {
                highlights.append(Highlight(sq:last.from,kind:"last"))
                highlights.append(Highlight(sq:last.to,kind:"last"))
            }
            if let hintSq=drill.hintHighlightSquare {
                highlights.append(Highlight(sq:hintSq,kind:"hint"))
            }
            if let checkSq=drill.inCheckSquare {
                highlights.append(Highlight(sq:checkSq,kind:"check"))
            }
            var arrows:[[String]]=[]
            if case .refuting(let ref)=drill.status,let first=ref.movesUci.first,first.count >= 4 {
                arrows.append([String(first.prefix(2)),String(first.dropFirst(2).prefix(2))])
            }
            let p=BoardPresentation(
                source:"puzzle-drill:\(drill.currentPuzzle?.id ?? 0):\(drill.currentErrorCard?.id ?? "")",
                position:drill.board,
                selected:selected,
                destinations:dests,
                playable:drill.status == .solving,
                dropsAnywhere:drill.commitLineMode,
                highlights:highlights,
                arrows:arrows
            )
            applyBoard(p)
            board.starSquares=[]
            board.lavaZones=[]
            board.lavaRays=[]
            board.checkThreatRays=[]
            board.elasticIllegalBounceEnabled=false
            board.blindfoldHideMotion=drill.blindfoldMode
            if case .refuting(let ref)=drill.status {
                board.wrongMoveCaption=(ref.threatSquare ?? board.focus,ref.reason)
            } else {
                board.wrongMoveCaption=nil
            }
            let subtitle=drill.currentPuzzle.map {String(localized:"Puzzle #\($0.id)",bundle:.checkmate)} ?? ""
            setTitle(title,subtitle:subtitle)

        case .miniature(let groupTitle,let idx,let total):
            let mini=c.miniatureGuess
            let selected=model.boardTrainingSelectedSquare
            let dests=selected.map {mini.legalDestinations(from:$0)} ?? []
            var highlights:[Highlight]=[]
            if let last=mini.playedMoves.last {
                highlights.append(Highlight(sq:last.from,kind:"last"))
                highlights.append(Highlight(sq:last.to,kind:"last"))
            }
            let p=BoardPresentation(
                source:"miniature:\(mini.currentGame?.id ?? 0)",
                position:mini.board,
                selected:selected,
                destinations:dests,
                playable:{if case .awaitingGuess=mini.phase {return true};return false}(),
                highlights:highlights
            )
            applyBoard(p)
            board.starSquares=[];board.lavaZones=[];board.lavaRays=[];board.checkThreatRays=[];board.elasticIllegalBounceEnabled=false;board.blindfoldHideMotion=false;board.wrongMoveCaption=nil
            setTitle(groupTitle,subtitle:String(localized:"Game \(idx + 1) of \(total)",bundle:.checkmate))

        case .endgame(let title,let idx,let total):
            let end=c.endgameLab
            let selected=model.boardTrainingSelectedSquare
            let dests=selected.map {end.legalDestinations(from:$0)} ?? []
            var highlights:[Highlight]=[]
            if let last=end.movesPlayed.last {
                highlights.append(Highlight(sq:last.from,kind:"last"))
                highlights.append(Highlight(sq:last.to,kind:"last"))
            }
            let p=BoardPresentation(
                source:"endgame:\(end.currentPuzzle?.id ?? 0)",
                position:end.board,
                selected:selected,
                destinations:dests,
                playable:end.status == .playing,
                highlights:highlights
            )
            applyBoard(p)
            board.starSquares=[];board.lavaZones=[];board.lavaRays=[];board.checkThreatRays=[];board.elasticIllegalBounceEnabled=false;board.blindfoldHideMotion=false
            if let warn=end.shiftWarning,let anchor=end.movesPlayed.last?.to {
                board.wrongMoveCaption=(anchor,warn)
            } else {
                board.wrongMoveCaption=nil
            }
            setTitle(title,subtitle:String(localized:"\(idx + 1) of \(total)",bundle:.checkmate))

        case .opening(let idx,let total):
            let op=c.openingSRS
            let selected=model.boardTrainingSelectedSquare
            let dests=selected.map {op.legalDestinations(from:$0)} ?? []
            let p=BoardPresentation(
                source:"opening:\(op.activeNode?.id ?? "")",
                position:op.board,
                selected:selected,
                destinations:dests,
                playable:!op.solved
            )
            applyBoard(p)
            board.starSquares=[];board.lavaZones=[];board.lavaRays=[];board.checkThreatRays=[];board.elasticIllegalBounceEnabled=false;board.blindfoldHideMotion=false;board.wrongMoveCaption=nil
            setTitle(op.activeNode?.repertoireName ?? String(localized:"Opening Repertoire",bundle:.checkmate),subtitle:String(localized:"\(idx + 1) of \(total)",bundle:.checkmate))

        case .sparring(let title):
            let spar=c.sparring
            let selected=model.boardTrainingSelectedSquare
            let dests=selected.map {spar.legalDestinations(from:$0)} ?? []
            var highlights:[Highlight]=[]
            if let last=spar.history.last {
                highlights.append(Highlight(sq:last.from,kind:"last"))
                highlights.append(Highlight(sq:last.to,kind:"last"))
            }
            let p=BoardPresentation(
                source:"sparring:\(spar.opponentElo):\(spar.thematicMatch?.currentGameIndex ?? 0)",
                position:spar.board,
                selected:selected,
                destinations:dests,
                playable:spar.finishedResult == nil,
                highlights:highlights
            )
            applyBoard(p)
            board.starSquares=[];board.lavaZones=[];board.lavaRays=[];board.checkThreatRays=[];board.elasticIllegalBounceEnabled=false;board.blindfoldHideMotion=false;board.wrongMoveCaption=nil
            setTitle(title,subtitle:spar.timeControl.title)
        }
        board.needsDisplay=true
    }
    private func applyBoard(_ p:BoardPresentation){board.displaySource=p.source;board.position=p.position;board.selected=p.selected;board.destinations=p.destinations;board.destinationsPlayable=p.playable;board.dropsAnywhere=p.dropsAnywhere;board.attacked=p.attacked;board.highlights=p.highlights;board.arrows=p.arrows;board.guards=p.guards;board.counts=p.counts;board.explicitMotion=p.motion}
    /// A review: the last move (and an imagined line's arrow), check, then the review's and the voice coach's marks.
    private func reviewPresentation(_ review:ReviewController)->BoardPresentation {
        var p=BoardPresentation(source:review.branch==nil ? "review":"review_preview",position:review.board,selected:review.selected,destinations:review.destinations)
        // An imagined line starts from its own root, which a preview can place away from the selected move.
        let imagined=review.branch.flatMap{branch in review.branchPly>0 ? branch.moves[review.branchPly-1]:nil}
        let last=(imagined ?? review.document?.nodes[review.branch?.root ?? review.nodeID].uci).map{(from:String($0.prefix(2)),to:String($0.dropFirst(2).prefix(2)))}
        if let last,imagined != nil{p.arrows=[[last.from,last.to]]}
        p.highlights=Self.moveHighlights(last:last,check:review.displayRules)
        p.highlights += review.highlights+model.session.voiceFocus.map{Highlight(sq:$0,kind:"focus")};p.arrows += review.arrows
        // The engine's choice, only when the learner asked for it and is not still looking for it in retry mode;
        // `bestMove` is nil whenever engine help is withheld.
        if model.session.state.settings.reviewBestMoveArrow,!model.reviewRetry.hidesAnswer,let best=review.bestMove{p.arrows.append([String(best.prefix(2)),String(best.dropFirst(2).prefix(2))])}
        return p
    }
    /// Show the lobby or waiting host details in the main area while Details stays closed so the play code stays visible.
    private var showsNetworkLobby:Bool {model.session.activity == .at(.network) && !desiredRight && (model.network.part==nil || model.network.hostPhase == .waiting)}
    private func activityPresentation()->BoardPresentation {let s=model.session,l=model.learning,practice=s.mode == .practice
        var p=BoardPresentation(source:"\(s.displayView):\(s.gameGeneration):\(l.miniGame.map{"\($0.kind.rawValue)/\($0.opponentSeed ?? "")"} ?? ""):\(l.attemptStep ? l.attempt.record?.id ?? "":"")",position:s.displayBoard,selected:practice ? s.selected:l.picked.first,destinations:practice ? s.destinations:l.destinations,playable:!practice || s.inspection?.legalNow != false,dropsAnywhere:!practice && !l.mini && l.activePuzzle != nil && l.exercise?.kind=="move",attacked:practice ? s.inspection?.attacks ?? []:[],highlights:s.highlights+s.voiceFocus.map{Highlight(sq:$0,kind:"focus")},arrows:s.arrows)
        if s.mode == .lesson,!l.mini {
            p.source+=":"+l.key
            if l.frame.board==nil {p.position=Onboarding.FirstMove.startingPieces}
        }
        // The last move is drawn first so the coach's highlights stay visible on top of it, as in review.
        if practice,s.displayView=="game" {p.highlights=Self.moveHighlights(last:s.rules.lastRecord.map{(from:$0.from,to:$0.to)})+p.highlights+Self.moveHighlights(last:nil,check:s.rules)}
        if !practice {p.highlights+=l.frame.hl+l.picked.map{Highlight(sq:$0,kind:"focus")};p.arrows=l.frame.arrows+p.arrows;p.guards=l.frame.guards;p.counts=l.frame.counts ?? [];p.motion=l.frame.motion.map{motion in var landed=motion;if board.shouldReduceMotion{landed.t=1};return landed}}
        if !s.presentationHidden,let d=s.demonstration {let frame=d.lines[d.line].frames[d.ply];p.arrows=frame.arrows+p.arrows;p.highlights+=frame.highlights}
        // An earlier position of the game (B-9): its pieces and the move that led there, and nothing to play or inspect.
        if practice,let ply=shownHistoryPly{let records=s.rules.records;guard let earlier=TrainingMaterial.board(fen:records[ply].before) else{preconditionFailure("A recorded position has an unreadable FEN: \(records[ply].before)")}
            p=BoardPresentation(source:"history:\(s.gameGeneration):\(ply)",position:earlier,playable:false,highlights:Self.moveHighlights(last:ply>0 ? (from:records[ply-1].from,to:records[ply-1].to):nil))}
        return p
    }
    private func discoveryPresentation()->BoardPresentation {
        let d=model.discovery
        var highlights:[Highlight]=[]
        if let from=d.lastMoveFrom,let to=d.lastMoveTo {
            highlights.append(Highlight(sq:from,kind:"last"))
            highlights.append(Highlight(sq:to,kind:"last"))
        }
        if let blocker=d.blockerHighlightSquare {
            highlights.append(Highlight(sq:blocker,kind:"hint"))
        }
        if d.boardEngine.isInCheck,let kingSq=TrainingGeometry.square(of:d.boardEngine.turn + "k",on:d.board) {
            highlights.append(Highlight(sq:kingSq,kind:"check"))
        }
        return BoardPresentation(
            source:"discovery:\(d.mastery.currentWorld.rawValue)",
            position:d.board,
            selected:d.selectedSquare,
            destinations:d.selectedSquare.map {d.legalDestinations(from:$0)} ?? [],
            playable:true,
            dropsAnywhere:true,
            highlights:highlights
        )
    }

    /// The network game: its own board, selection and legal dots; a pending move shows its lifted piece and target.
    private func networkPresentation()->BoardPresentation {
        let game=model.network,rules=game.rules
        var p=BoardPresentation(source:"network:\(game.identity)",position:game.board,selected:game.pending?.from ?? game.selected,destinations:game.destinations,highlights:Self.moveHighlights(last:rules.lastRecord.map{(from:$0.from,to:$0.to)},check:rules))
        if let pending=game.pending{p.highlights.append(Highlight(sq:pending.to,kind:"target"))}
        // The agreed hint (assistance plan A6), on the learner's own board only: an arrow from the piece to its square.
        if let hint=model.networkAssistant.hint{p.arrows=[[hint.from,hint.to]];p.highlights.append(Highlight(sq:hint.from,kind:"focus"))}
        // The coach's segment being spoken, on the learner's own board (A10).
        p.highlights += model.voice.networkFocus.map{Highlight(sq:$0,kind:"focus")}
        return p
    }
    /// An exercise shows only what the learner did: no legal-move dots or hidden answers, except a hint asked for.
    private func trainingPresentation(_ exercise:TrainingController.Exercise)->BoardPresentation {
        // The training coach's highlights, only while they belong to the board shown.
        let coach=model.trainingVoice?.shownMarks ?? TrainingVoiceAdapter.Marks()
        let target=[exercise.scenario.target ?? exercise.scenario.drill?.target ?? exercise.scenario.goal?.target].compactMap{$0}.map{Highlight(sq:$0,kind:"target")}
        return BoardPresentation(source:"training",position:model.session.displayBoard,selected:exercise.picked,dropsAnywhere:exercise.task == .move || exercise.task == .game,highlights:Self.moveHighlights(last:exercise.lastMove)+target+exercise.selection.map{Highlight(sq:$0,kind:"answer")}+exercise.hintSquares.map{Highlight(sq:$0,kind:"hint")}+coach.squares.map{Highlight(sq:$0,kind:"focus")}+model.voice.trainingFocus.map{Highlight(sq:$0,kind:"focus")},arrows:coach.arrows)
    }
    func validateMenuItem(_ item:NSMenuItem)->Bool {
        if item.action == #selector(openDiscovery){return model.fairness.engineHelpAllowed}
        if item.action == #selector(typeMove){return typedMoveAvailable}
        // Go (R-8) only while a review's board has the keyboard, so its plain arrow keys never reach a text field.
        if item.action == #selector(goReview(_:)){return model.review.active && !model.reviewWorkspace && !board.isHidden && window?.firstResponder === board}
        // The network game's own items act on its controller (LAN-play plan D9); in network mode nothing else in the
        // Game or Lesson menu shows (`syncMenus`).
        if let action=item.action,let enabled=Self.networkItemEnabled(action,network:model.session.mode == .network,game:model.network){return enabled}
        if let enabled=Self.voiceMenuItemEnabled(item,model:model,offered:!model.reviewWorkspace && !model.review.active && !model.discoveryActive && (model.session.mode == .practice && model.voice.practiceVoiceUnavailability==nil || model.session.mode == .training && controls.rootView.trainingVoice && model.voice.trainingVoiceUnavailability==nil)){return enabled}
        if model.discoveryActive,!model.review.active,!model.reviewWorkspace,model.session.mode != .network {
            if item.action == #selector(undo as () -> Void) || item.action == NSSelectorFromString("undo:") {
                item.title=UnifiedVerb.takeBack.title
                return model.discovery.canTakeBack
            }
            if item.action == #selector(newGame) {return model.fairness.engineHelpAllowed && !model.discovery.isThinking}
            if item.action == #selector(flipBoard) {return !board.isHidden}
            if [#selector(showProtection),#selector(showAttacks),#selector(dismissInspection),#selector(restorePrevious),#selector(claimDraw),#selector(resign),#selector(barHint),#selector(lessonPlayPause),#selector(lessonPrevious),#selector(lessonNext),#selector(lessonFromStart)].contains(item.action) {return false}
        }
        if let action=item.action,[#selector(lessonPlayPause),#selector(lessonPrevious),#selector(lessonNext),#selector(lessonFromStart),#selector(barHint)].contains(action) {
            let shown=barItem(for:action)
            let fallback=[#selector(lessonPlayPause):String(localized:"Play",bundle:.checkmate,comment:"Verb: start playback of a lesson"),#selector(lessonPrevious):String(localized:"Previous Step",bundle:.checkmate),#selector(lessonNext):String(localized:"Next Step",bundle:.checkmate),#selector(lessonFromStart):String(localized:"Play Step from Start",bundle:.checkmate),#selector(barHint):String(localized:"Hint",bundle:.checkmate,comment:"Noun: ask for a hint")][action] ?? item.title
            // The title follows the control: Pause while playing, and the lesson's name where the arrow crosses into it.
            switch shown?.action {
            case .previousLesson?,.nextLesson?:item.title=shown!.label.replacingOccurrences(of:String(localized:"Previous lesson:",bundle:.checkmate),with:String(localized:"Previous Lesson:",bundle:.checkmate)).replacingOccurrences(of:String(localized:"Next lesson:",bundle:.checkmate),with:String(localized:"Next Lesson:",bundle:.checkmate))
            case .playPause?,.reviewPlayPause?,.demoPlayPause?:item.title=shown!.symbol == .pause ? String(localized:"Pause",bundle:.checkmate):String(localized:"Play",bundle:.checkmate,comment:"Verb: start playback of a lesson")
            case .attemptHint?,.trainingHint?,.hint?:item.title=shown!.label
            default:item.title=fallback
            }
            return shown?.enabled ?? false
        }
        if item.action == #selector(newGame){return model.fairness.engineHelpAllowed && !model.review.active && (!model.reviewWorkspace || model.placePage != nil)}
        if item.action == #selector(flipBoard){return !model.reviewWorkspace && !board.isHidden}
        if item.action == #selector(resign){return !model.review.active && model.session.canResign}
        // Edit ▸ Undo follows `NativeModel.undoAction`: right after a deletion it puts the review back; in a review it
        // has nothing else; elsewhere it is the game's take back.
        if item.action == NSSelectorFromString("undo:"){switch model.undoAction{case .restoreReview:item.title=String(localized:"Undo Delete Review",bundle:.checkmate);return true;case .nothing:item.title=String(localized:"Undo",bundle:.checkmate);return false;case .game:item.title=UnifiedVerb.takeBack.title}}
        if item.action == #selector(undo as () -> Void) || item.action == NSSelectorFromString("undo:"),!model.review.active,!model.reviewWorkspace {
            if model.learning.attemptStep{if item.action == #selector(undo as () -> Void){item.title=UnifiedVerb.takeBack.title};return model.learning.attempt.hasMoves}
            if let exercise=model.shownTrainingExercise{return model.training.map{ControlBarModel.canTakeBack($0,exercise)} ?? false}
            if item.action == #selector(undo as () -> Void){item.title=UnifiedVerb.takeBack.title}
        }
        if [#selector(showProtection),#selector(showAttacks),#selector(dismissInspection)].contains(item.action){if item.action == #selector(dismissInspection){return relationships.mode != nil};item.state=(item.action == #selector(showProtection) && relationships.mode == .protected || item.action == #selector(showAttacks) && relationships.mode == .attacked) ? .on:.off;return !model.review.active && model.shownTrainingExercise==nil && (model.session.mode != .network || model.network.inspectable) && board.selected.flatMap{board.position[$0]} != nil && !board.isHidden};guard [#selector(newGame),#selector(undo as () -> Void),NSSelectorFromString("undo:"),#selector(restorePrevious),#selector(claimDraw),#selector(resign)].contains(item.action) else{return true};guard !model.review.active,!model.reviewWorkspace else{return false};if model.learning.mini,![#selector(restorePrevious),#selector(claimDraw),#selector(resign)].contains(item.action){return item.action == #selector(newGame) || model.learning.miniGame?.history.isEmpty == false};guard model.session.mode == .practice else{return false};if item.action == #selector(undo as () -> Void) || item.action == NSSelectorFromString("undo:"){return model.session.canTakeBack};if item.action == #selector(claimDraw){return model.session.claimableDraw != nil};if item.action == #selector(resign){return !model.session.finished && !model.session.rules.history.isEmpty};if item.action == #selector(restorePrevious){return !model.session.state.practice.previousGame.isEmpty};return true}
    @objc func openDiscovery(){model.openDiscovery();refresh()}
    @objc func newGame(){
        guard model.fairness.engineHelpAllowed,!model.review.active,(!model.reviewWorkspace || model.placePage != nil) else{return}
        if model.discoveryActive,!model.reviewWorkspace {
            model.discovery.resetCurrentWorld()
            refresh()
            return
        }
        if model.learning.mini,!model.reviewWorkspace {
            if model.learning.miniGame?.history.isEmpty != false{model.learning.restartMini();return}
            // The sheet answers for the mini-game it was shown over: one replaced meanwhile (an agent, a restart) is kept.
            let shown=model.learning.miniGame.map{($0.kind,$0.opponentSeed)}
            let alert=NSAlert.destructive(String(localized:"Start a new \(model.learning.miniKind.title) game?",bundle:.checkmate),String(localized:"This replaces the current mini-game.",bundle:.checkmate),action:String(localized:"New Game",bundle:.checkmate));present(alert){[weak self] response in guard response == .alertFirstButtonReturn,let self,self.model.learning.mini,let game=self.model.learning.miniGame,let shown,game.kind==shown.0,game.opponentSeed==shown.1 else{return};self.model.learning.restartMini()};return
        }
        model.openPlaySheet()
    }
    @objc func claimDraw(){if model.session.mode == .network{model.network.claimDraw();return};guard !model.review.active,model.session.mode == .practice else{return};model.session.claimDraw();refresh()}
    // MARK: The network game's menu items (LAN-play plan D9)
    /// The Game menu's base items in network mode: Resign, Offer Draw, Claim Draw, Flip Board and Leave Game. The only
    /// others it shows are `inspectorActions`, and those only at board insight or more.
    static let networkActions:Set<Selector>=[#selector(resign),#selector(offerDraw),#selector(claimDraw),#selector(flipBoard),#selector(leaveGame),#selector(typeMove)]
    /// The piece inspector's items, shown in network mode only when the agreed level allows it (assistance plan A1).
    static let inspectorActions:Set<Selector>=[#selector(showProtection),#selector(showAttacks),#selector(dismissInspection)]
    /// Items that exist only for the network game, hidden elsewhere.
    static let networkOnlyActions:Set<Selector>=[#selector(offerDraw),#selector(leaveGame)]
    /// The Game menu and the Lesson menu's bar item, from `AppDelegate.installMenus`.
    weak var gameMenu:NSMenu?
    weak var lessonMenuItem:NSMenuItem?
    func syncMenus(){if let gameMenu{Self.syncMenus(gameMenu,lesson:lessonMenuItem,network:model.session.mode == .network,inspector:model.network.inspectable)}}
    /// In network mode the Game menu shows only the network items and the Lesson menu hides; elsewhere the network-only
    /// items hide. Hidden items take no key equivalents either, so a practice or lesson shortcut cannot reach the
    /// network place.
    /// `inspector`: the network game allows Protected by / Attacked by (assistance plan A1), so those items show too.
    static func syncMenus(_ gameMenu:NSMenu,lesson:NSMenuItem?,network:Bool,inspector:Bool=false){
        for item in gameMenu.items {
            let hidden=item.isSeparatorItem ? network:item.action.map{network ? !(networkActions.contains($0) || inspector && inspectorActions.contains($0)):networkOnlyActions.contains($0)} ?? false
            if item.isHidden != hidden{item.isHidden=hidden}
        }
        if let lesson,lesson.isHidden != network{lesson.isHidden=network}
    }
    /// Whether a network item is enabled; nil for an item the network game does not own here, which the window's
    /// other rules decide.
    static func networkItemEnabled(_ action:Selector,network:Bool,game:NetworkGameController)->Bool? {
        guard networkOnlyActions.contains(action) || network && networkActions.contains(action) else{return nil}
        // Flip Board works everywhere (B-6): outside the network game the window decides.
        guard network else{return false}
        switch action {
        case #selector(resign):return game.canResign
        case #selector(claimDraw):return game.canClaimDraw
        case #selector(offerDraw):return game.canOfferDraw
        case #selector(flipBoard):return game.seat != nil
        default:return game.part != nil
        }
    }
    @objc func offerDraw(){guard model.session.mode == .network else{return};model.network.offerDraw()}
    /// A Go command (R-8), from the board's keys or the Go menu.
    func go(_ command:ReviewGo){
        let review=model.review;guard review.active,!model.reviewWorkspace else{return}
        do{switch command{case .previousMove:try review.back();case .nextMove:review.forward();case .previousVariation:try review.variation(-1);case .nextVariation:try review.variation(1);case .firstMove:review.first();case .lastMove:review.last();case .playPause:review.playing ? review.pause():review.play()}}catch{showError(error)}
        refresh()
    }
    @objc func goReview(_ item:NSMenuItem){guard let command=ReviewGo(rawValue:item.tag) else{return};go(command)}
    @objc func flipBoard(){guard !model.reviewWorkspace else{return};if model.session.mode == .network{model.network.flip()}else{flipped=flipped==boardSubject ? nil:boardSubject};refresh()}
    /// The subject Flip Board turned over, if it still shows.
    private var flipped:String?
    /// What the board shows, for Flip Board: a flip lasts while the same review, game, exercise or lesson is shown.
    private var boardSubject:String {
        if model.review.active{return "review:"+(model.review.document?.id.uuidString ?? "")}
        if model.discoveryActive,model.session.mode != .network{return "discovery:\(model.discovery.mastery.currentWorld.rawValue)"}
        if let exercise=model.shownTrainingExercise{return "training:"+exercise.snapshot.id}
        let s=model.session
        switch s.mode {case .practice:return "practice:\(s.gameGeneration)";case .lesson:return "lesson:\(model.learning.lessonIndex):\(model.learning.mini)";default:return "\(s.mode)"}
    }
    @objc func leaveGame(){guard model.session.mode == .network else{return};model.leaveNetworkGame()}
    /// D11's help: a sheet whose button opens System Settings › Privacy & Security › Local Network.
    private func syncPermissionHelp(_ shown:Bool){
        if shown,permissionAlert==nil,let window {
            let alert=NSAlert();alert.messageText=String(localized:"Allow Checkmate on your local network",bundle:.checkmate)
            alert.informativeText=String(localized:"Finding and joining network games needs Local Network access. Turn on Checkmate in System Settings › Privacy & Security › Local Network; a game that is waiting carries on by itself once it is on.",bundle:.checkmate)
            alert.addButton(withTitle:String(localized:"Open Local Network Settings",bundle:.checkmate)).setAccessibilityIdentifier("network-permission-open-settings")
            alert.addButton(withTitle:String(localized:"Not Now",bundle:.checkmate)).setAccessibilityIdentifier("network-permission-close")
            alert.window.setAccessibilityIdentifier("network-permission-sheet")
            permissionAlert=alert
            alert.beginSheetModal(for:window){[weak self] response in MainActor.assumeIsolated{
                guard let self else{return};self.permissionAlert=nil
                if response == .alertFirstButtonReturn{self.model.openLocalNetworkSettings()}
                if self.model.network.permissionHelp{self.model.network.dismissPermissionHelp()}
            }}
        }else if !shown,let alert=permissionAlert,let window {window.endSheet(alert.window)}
    }
    private(set) var permissionAlert:NSAlert?
    /// D9's crash notice at launch: "Your network game with Ben ended when Checkmate closed", with Review offered when
    /// the game has moves. The file is gone once read.
    func offerNetworkCrashReview(){
        guard let entry=model.takeNetworkCrashNotice(),let window else{return}
        let moves=NativeModel.replayedMoves(entry) ?? [],reviewable = !moves.isEmpty
        let alert=NSAlert();alert.messageText=entry.notice;alert.informativeText=NativeModel.crashDetail(entry,moves:moves)
        if reviewable{alert.addButton(withTitle:String(localized:"Review",bundle:.checkmate,comment:"Verb: open the game for review")).setAccessibilityIdentifier("network-crash-review")}
        alert.addButton(withTitle:reviewable ? String(localized:"Not Now",bundle:.checkmate):"OK").setAccessibilityIdentifier("network-crash-dismiss")
        alert.window.setAccessibilityIdentifier("network-crash-notice")
        alert.beginSheetModal(for:window){[weak self] response in MainActor.assumeIsolated{if reviewable,response == .alertFirstButtonReturn{self?.model.reviewNetworkCrash(entry,moves:moves)}}}
    }
    @objc func resign(){
        if model.session.mode == .network{model.resignNetworkGame();return}
        guard !model.review.active,!model.discoveryActive,model.session.canResign else{return}
        let a=NSAlert.destructive(String(localized:"Resign this game?",bundle:.checkmate),String(localized:"The game is recorded as a loss. Start a new game or review it afterwards.",bundle:.checkmate),action:String(localized:"Resign",bundle:.checkmate,comment:"Verb: give up the game"))
        let shown=practiceGame
        present(a){[weak self] r in guard r == .alertFirstButtonReturn,let self,self.stillShowing(shown) else{return};self.model.session.resign();self.refresh()}
    }
    /// The practice game a sheet or menu was shown over. Moves played meanwhile keep it the same game (`exactly` also
    /// requires the same position in it); a new, restored or forked game (an agent can start one while the sheet is
    /// up) or another activity does not, even when it reaches an identical position. The session's position counter
    /// advances on every position change, so `exactly` also refuses a move and its undo, which restore the history.
    var practiceGame:(generation:Int,position:Int,history:[String]) {let s=model.session;return (s.gameGeneration,s.position,s.rules.history)}
    func stillShowing(_ shown:(generation:Int,position:Int,history:[String]),exactly:Bool=false)->Bool {
        let now=practiceGame;return !model.review.active && !model.reviewWorkspace && model.session.mode == .practice && now.generation==shown.generation && (exactly ? now.position==shown.position && now.history==shown.history:now.history.starts(with:shown.history))}
    @objc func showSettings(){if settings==nil{settings=SettingsWindow(model:model)};settings?.showWindow(nil);settings?.window?.makeKeyAndOrderFront(nil)}
    func openSettings(category:SettingsCategory){if settings==nil{settings=SettingsWindow(model:model)};settings?.show(category:category)}
    /// Edit ▸ Undo (⌘Z) reaches here when no text field claims it: it takes back the move, as Game ▸ Take Back does. In a
    /// review it undoes the window's last undoable action instead (a saved review's deletion).
    @objc func undo(_ sender:Any?){
        if model.discoveryActive,!model.review.active,!model.reviewWorkspace{undo();return}
        switch model.undoAction{case .restoreReview:model.undoDeletion();case .nothing:return;case .game:undo()}
    }
    @objc func undo(){
        guard !model.review.active,!model.reviewWorkspace else{return};board.cancelAnimation()
        if model.discoveryActive{_ = model.discovery.takeBack();refresh();return}
        if model.learning.mini{model.learning.undoMini()}
        else if model.learning.attemptStep{model.learning.attempt.undo()}
        else if let exercise=model.shownTrainingExercise{if let training=model.training,ControlBarModel.canTakeBack(training,exercise){training.undo()}}
        else{model.session.undo()}
    }
    // MARK: Lesson menu: each item performs the bar's own control, so the two never disagree.
    private var bar:ControlBarModel {controls.rootView.barModel}
    /// The bar control a Lesson menu item stands for now, if the bar shows one.
    private func barItem(for action:Selector)->ControlBarItem? {
        guard !model.discoveryActive else{return nil}
        let candidates:[ControlBarAction]
        switch action {
        case #selector(lessonPlayPause):candidates=[.playPause,.reviewPlayPause,.demoPlayPause]
        case #selector(lessonPrevious):candidates=[.previousLesson,.previousStep,.reviewPrevious,.demoPrevious,.previewPrevious]
        case #selector(lessonNext):candidates=[.nextLesson,.nextStep,.reviewNext,.demoNext,.previewNext]
        case #selector(lessonFromStart):candidates=[.stepFromStart]
        case #selector(barHint):candidates=[.attemptHint,.hint,.trainingHint]
        default:return nil
        }
        if !model.review.active,!model.reviewWorkspace {
            if action == #selector(lessonFromStart),model.session.mode == .lesson,!model.learning.mini {
                return ControlBarItem(action:.stepFromStart,label:String(localized:"Play Step from Start",bundle:.checkmate))
            }
            if action == #selector(barHint),model.fairness.engineHelpAllowed {
                if model.learning.attemptStep {return ControlBarItem(action:.attemptHint,label:String(localized:"Hint",bundle:.checkmate),enabled:model.learning.attempt.learnerToMove)}
                if model.session.mode == .practice,model.session.displayView=="game",shownHistoryPly==nil {
                    let session=model.session
                    return ControlBarItem(action:.hint,label:String(localized:"Hint",bundle:.checkmate),enabled:!session.busy && !session.finished && session.rules.turn==session.humanSide && session.hintStep<2)
                }
                if let exercise=model.shownTrainingExercise,let training=model.training {
                    return ControlBarItem(action:.trainingHint,label:TrainingPanel.hintTitle(exercise),enabled:!TrainingPanel.hintDisabled(exercise,thinking:training.games.thinking))
                }
            }
        }
        // The review library hides the bar and owns the window: nothing reaches the lesson behind it.
        guard !model.reviewWorkspace else{return nil}
        let shown=bar;return candidates.lazy.compactMap{shown.item($0)}.first
    }
    private func performBar(_ action:Selector){guard let item=barItem(for:action),item.enabled else{NSSound.beep();return};controls.rootView.perform(item.action);refresh()}
    @objc func lessonPlayPause(){performBar(#selector(lessonPlayPause))}
    @objc func lessonPrevious(){performBar(#selector(lessonPrevious))}
    @objc func lessonNext(){performBar(#selector(lessonNext))}
    @objc func lessonFromStart(){performBar(#selector(lessonFromStart))}
    @objc func barHint(){performBar(#selector(barHint))}
    @objc func restorePrevious(){guard !model.review.active,!model.reviewWorkspace else{return};board.cancelAnimation();do{try model.session.restorePrevious()}catch{showError(error)}}
    func showError(_ error:Error){showBoardCue(Self.failureMessage(error))}
    /// The board area stays square while the learner resizes, with drawers open or closed: its side follows the edge
    /// dragged most and never exceeds the screen.
    func windowWillResize(_ sender:NSWindow,to frameSize:NSSize)->NSSize {
        guard sender.inLiveResize,!animating,!fullscreen,!fullscreenTransition else{return frameSize}
        let drawers=drawerWidth,current=sender.frame.size
        var side=abs(frameSize.height-current.height)>abs(frameSize.width-current.width) ? frameSize.height:frameSize.width-drawers
        // The floor is the usual minimum only where the screen fits it with these drawers, as `squareAfterResize` fits.
        let fit=sender.screen.map{min($0.visibleFrame.height,$0.visibleFrame.width-drawers)} ?? .greatestFiniteMagnitude,lowest=min(Metrics.minimum,max(Metrics.minimumFitted,fit))
        side=max(lowest,min(side,fit));boardItem.minimumThickness=lowest
        fixedBoardWidth?.constant=side;return NSSize(width:side+drawers,height:side)
    }
    private var drawerWidth:CGFloat {(sidebarItem.isCollapsed ? 0:leftExtent)+(inspectorItem.isCollapsed ? 0:rightExtent)}
    /// Zoom (and a title-bar double-click set to zoom) grows the board area to the largest square the screen allows.
    func windowWillUseStandardFrame(_ window:NSWindow,defaultFrame:NSRect)->NSRect {
        let drawers=drawerWidth,side=max(Metrics.minimumFitted,min(defaultFrame.height,defaultFrame.width-drawers))
        return NSRect(x:defaultFrame.minX,y:defaultFrame.maxY-side,width:side+drawers,height:side)
    }
    private var squaring=false
    /// Any other resize — Zoom, Fill and tiling, a display change — is re-squared from the new height, so the board
    /// area is never left stretched and a stretched frame is never saved.
    private func squareAfterResize(){
        guard !squaring,!animating,!fullscreen,!fullscreenTransition,let window=window,!window.inLiveResize,!window.styleMask.contains(.fullScreen),let board=fixedBoardWidth?.constant,abs(window.frame.height-board)>1 || abs(window.frame.width-board-drawerWidth)>1 else{return}
        squaring=true;defer{squaring=false}
        let drawers=drawerWidth;var side=window.frame.height
        if let visible=window.screen?.visibleFrame{side=max(Metrics.minimumFitted,min(side,visible.height,visible.width-drawers))}
        boardItem.minimumThickness=min(Metrics.minimum,max(Metrics.minimumFitted,side))
        let frame=NSRect(x:window.frame.minX,y:window.frame.maxY-side,width:side+drawers,height:side)
        fixedBoardWidth?.constant=side;window.setFrame(frame,display:true)
        coreFrame=NSRect(x:frame.minX+openExtentLeftOfBoard,y:frame.minY,width:side,height:side);fittedOrigin=window.frame.origin;rememberFrame()
    }
    func window(_ window:NSWindow,willUseFullScreenContentSize proposedSize:NSSize)->NSSize {window.screen?.frame.size ?? proposedSize}
    func windowWillEnterFullScreen(_ notification:Notification){(window as? BoardWindow)?.drawerOrigins=nil;(window as? BoardWindow)?.drawerViewport=nil;if NativePolicy.silent{print("fullscreen: will enter")};guard let window=window else{return};fullscreenTransition=true;fullscreen=true;normalCoreFrame=coreFrame;fixedBoardWidth?.isActive=false;installFullscreenLayout(window)}
    /// Fullscreen fixes the split view to the screen's width and the board area to what the open drawers leave.
    private func installFullscreenLayout(_ window:NSWindow){
        if let screen=window.screen{fixedBoardWidth?.constant=max(1,screen.frame.width-(sidebarItem.isCollapsed ? 0:leftExtent)-(inspectorItem.isCollapsed ? 0:rightExtent));fixedBoardWidth?.isActive=true;fullscreenWidth?.isActive=false;fullscreenWidth=split.view.widthAnchor.constraint(equalToConstant:screen.frame.width);fullscreenWidth?.isActive=true;sidebarItem.preferredThicknessFraction=Metrics.left/screen.frame.width;inspectorItem.preferredThicknessFraction=Metrics.right/screen.frame.width}
        sidebarItem.collapseBehavior = .preferResizingSiblingsWithFixedSplitView;inspectorItem.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
    }
    /// Minimised is away, like hidden (TX-5).
    func windowDidMiniaturize(_ notification:Notification){model.setAway(true)}
    func windowDidDeminiaturize(_ notification:Notification){model.setAway(NSApp.isHidden)}
    func windowDidEnterFullScreen(_ notification:Notification){if NativePolicy.silent{print("fullscreen: did enter")};fullscreenTransition=false;if let window=window,let screen=window.screen{window.setFrame(screen.frame,display:true)};split.view.autoresizingMask=[.width,.height];if fullscreen,let parent=split.view.superview{split.view.frame=parent.bounds};titleView.syncCenter();DispatchQueue.main.async{[weak self] in self?.titleView.syncCenter()};animateDrawers()}
    func windowDidFailToEnterFullScreen(_ window:NSWindow){fullscreenTransition=false;windowDidExitFullScreen(Notification(name:NSWindow.didExitFullScreenNotification,object:window))}
    /// Exit removed the fullscreen width (`windowWillExitFullScreen`); staying in fullscreen puts it back.
    func windowDidFailToExitFullScreen(_ window:NSWindow){fullscreenTransition=false;fullscreen=true;fixedBoardWidth?.isActive=true;installFullscreenLayout(window);if let parent=split.view.superview{split.view.frame=parent.bounds};titleView.syncCenter();animateDrawers()}
    func windowWillExitFullScreen(_ notification:Notification){if NativePolicy.silent{print("fullscreen: will exit")};fullscreenTransition=true;fullscreenWidth?.isActive=false;fullscreenWidth=nil;fixedBoardWidth?.isActive=false}
    func windowDidExitFullScreen(_ notification:Notification){
        fullscreenWidth?.isActive=false;fullscreenWidth=nil;fullscreen=false;fullscreenTransition=false
        sidebarItem.collapseBehavior = .preferResizingSplitViewWithFixedSiblings;inspectorItem.collapseBehavior=sidebarItem.collapseBehavior
        if let core=normalCoreFrame,let window=window {
            coreFrame=core
            let left=sidebarItem.isCollapsed ? 0:leftExtent,right=inspectorItem.isCollapsed ? 0:rightExtent
            let proposed=NSRect(x:core.minX-openExtentLeftOfBoard,y:core.minY,width:core.width+left+right,height:core.height)
            let restored=WindowGeometry.restored([Double(proposed.minX),Double(proposed.minY),Double(proposed.width),Double(proposed.height)],screens:NSScreen.screens.map(\.visibleFrame),drawers:Double(left+right),minimumSide:Double(Metrics.minimumFitted))
            fittedLayout = abs(restored.width-proposed.width)>1 || abs(restored.height-proposed.height)>1
            let boardWidth=restored.width-left-right
            boardItem.minimumThickness=min(Metrics.minimum,max(Metrics.minimumFitted,boardWidth))
            fittedOrigin=nil;fixedBoardWidth?.constant=boardWidth;window.setFrame(restored,display:true);fixedBoardWidth?.isActive=true;fittedOrigin=window.frame.origin
        }
        titleView.syncCenter();DispatchQueue.main.async{[weak self] in self?.titleView.syncCenter()};animateDrawers()
    }

    private func rememberFrame(){guard !animating,!fullscreenTransition,let window=window,!window.styleMask.contains(.fullScreen) else{return};let frame=window.frame;if !fittedLayout{coreFrame?.origin=NSPoint(x:frame.minX+openExtentLeftOfBoard,y:frame.minY)}else if let placed=fittedOrigin{coreFrame?.origin.x+=frame.minX-placed.x;coreFrame?.origin.y+=frame.minY-placed.y};fittedOrigin=frame.origin;let preferred=coreFrame ?? frame;model.session.state.window.frame=[Double(preferred.minX),Double(preferred.minY),Double(preferred.width),Double(preferred.height)];model.session.emit(semantic:false,save:true)}
    func windowDidMove(_ notification:Notification){rememberFrame()}
    func windowDidEndLiveResize(_ notification:Notification){if let window=window{let side=min(main.view.frame.width,window.frame.height);coreFrame=NSRect(x:window.frame.minX+openExtentLeftOfBoard,y:window.frame.minY,width:side,height:side)};fittedLayout=false;rememberFrame()}
    func windowDidResize(_ notification:Notification){if fullscreen,let parent=split.view.superview{split.view.frame=parent.bounds};squareAfterResize();titleView.syncCenter();DispatchQueue.main.async{[weak self] in self?.titleView.syncCenter()}}
    /// Closing the window quits, so it asks the same questions as Quit; a cancelled quit keeps the window open.
    func windowShouldClose(_ sender:NSWindow)->Bool{quit();return false}
    /// How closing quits; tests replace it.
    var quit:()->Void={NSApp.terminate(nil)}
    func snapshot(_ path:String){Task{do{try await capture(path)}catch{FileHandle.standardError.write(Data("snapshot failed: \(error)\n".utf8))}}} // not localized: automation log on standard error
    func capture(_ path:String) async throws {
        try await Self.captureWindow(window,path:path)
    }
    static func captureWindow(_ window:NSWindow?,path:String) async throws {
        guard let id=window?.windowNumber else{throw CheckmateError.unavailable(String(localized:"There is no window to capture.",bundle:.checkmate))}
        let content:SCShareableContent
        if #available(macOS 14.4,*) {content=try await SCShareableContent.currentProcess}
        else {content=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:false)}
        guard let own=content.windows.first(where:{$0.windowID==CGWindowID(id)}) else{throw CheckmateError.unavailable(String(localized:"The window is not available for capture.",bundle:.checkmate))}
        // The image is the window alone at the display's own pixel scale: a fixed 2× scale left a 1× window in one corner.
        let filter=SCContentFilter(desktopIndependentWindow:own),scale=CGFloat(filter.pointPixelScale)
        let config=SCStreamConfiguration();config.width=Int((filter.contentRect.width*scale).rounded());config.height=Int((filter.contentRect.height*scale).rounded());config.showsCursor=false;config.ignoreShadowsSingleWindow=true
        let image=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
        guard let png=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else{throw CheckmateError.invalid(String(localized:"The capture could not be encoded as PNG.",bundle:.checkmate))}
        try png.write(to:URL(fileURLWithPath:path))
    }
}
