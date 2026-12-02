import AppKit
import CheckmateCore
final class SquareAccessibility:NSAccessibilityElement,NSAccessibilityElementProtocol {
    weak var board:BoardView?;let square:String
    init(board:BoardView,square:String){self.board=board;self.square=square;super.init();setAccessibilityParent(board)}
    override func accessibilityRole()->NSAccessibility.Role? {.button}
    /// A rotor result names its square element, which needs a stable identifier.
    override func accessibilityIdentifier()->String {"board-square-"+square}
    override func accessibilityRowIndexRange()->NSRange {NSRange(location:board?.gridRow(square) ?? 0,length:1)}
    override func accessibilityColumnIndexRange()->NSRange {NSRange(location:board?.gridColumn(square) ?? 0,length:1)}
    override func accessibilityLabel()->String? {label(pressure:false)}
    /// `pressure` states the attack and defence counts even on a square the board does not mark as covered (the Attacked Pieces rotor).
    func label(pressure:Bool)->String {guard let board=board else{return square};var parts=[square];if let p=board.position[square]{parts.append(PieceName.listed(String(p.prefix(1)),String(p.suffix(1))))};if board.selected==square{parts.append(String(localized:"selected",bundle:.checkmate,comment:"A board square's state, in its spoken description"))};if board.destinations.contains(square){parts.append(!board.destinationsPlayable ? String(localized:"possible destination, not playable now",bundle:.checkmate):board.captures(on:square) ? String(localized:"capture destination",bundle:.checkmate):String(localized:"move destination",bundle:.checkmate))};if pressure || board.attacked.contains(square){parts.append(board.pressure(on:square))};for h in board.highlights where h.sq==square{parts.append(h.kind=="check" ? String(localized:"in check",bundle:.checkmate,comment:"A king's square, in its spoken description"):h.kind=="no" ? String(localized:"unavailable lesson destination",bundle:.checkmate):h.kind=="last" ? String(localized:"part of the last move",bundle:.checkmate):h.kind=="target" ? String(localized:"target square",bundle:.checkmate):h.kind=="answer" ? String(localized:"in your answer",bundle:.checkmate):h.kind=="hint" ? String(localized:"shown by a hint",bundle:.checkmate):String(localized:"highlighted by the coach",bundle:.checkmate))};for a in board.arrows where a.count==2{if a[0]==square{parts.append(String(localized:"suggested move to \(a[1])",bundle:.checkmate))};if a[1]==square{parts.append(String(localized:"suggested move from \(a[0])",bundle:.checkmate))}};for g in board.guards where g.count==2{if g[0]==square{parts.append(String(localized:"guards \(g[1])",bundle:.checkmate,comment:"A square's description: the square it guards"))};if g[1]==square{parts.append(String(localized:"guarded by \(g[0])",bundle:.checkmate,comment:"A square's description: the square guarding it"))}};for connection in board.relationshipConnectors {let description=connection.limited ? String(localized:"restricted or conditional",bundle:.checkmate):"";if connection.source==square{parts.append(board.relationshipMode == .protected ? String(localized:"protects \(connection.target) \(description)",bundle:.checkmate,comment:"A square's description: the piece it protects, then whether that is restricted"):String(localized:"attacks \(connection.target) \(description)",bundle:.checkmate,comment:"A square's description: the piece it attacks, then whether that is restricted"))};if connection.target==square{parts.append(board.relationshipMode == .protected ? String(localized:"protected by \(connection.source) \(description)",bundle:.checkmate,comment:"A square's description: the piece protecting it, then whether that is restricted"):String(localized:"attacked by \(connection.source) \(description)",bundle:.checkmate,comment:"A square's description: the piece attacking it, then whether that is restricted"))}};if board.peekThreats.contains(square){parts.append(String(localized:"under threat",bundle:.checkmate,comment:"A square's description during Peek: threatened by an opponent piece"))};for ray in board.peekThreatRays{if ray.from==square{parts.append(String(localized:"threatens \(ray.to)",bundle:.checkmate))};if ray.to==square{parts.append(String(localized:"threatened from \(ray.from)",bundle:.checkmate))}};for ghost in board.peekGhostPieces where ghost.square==square{let ghostLabel=PieceName.listed(String(ghost.piece.prefix(1)),String(ghost.piece.suffix(1)));parts.append(String(localized:"ghost preview: \(ghostLabel)",bundle:.checkmate))};for a in board.peekArrows where a.count==2{if a[0]==square{parts.append(String(localized:"peek arrow to \(a[1])",bundle:.checkmate))};if a[1]==square{parts.append(String(localized:"peek arrow from \(a[0])",bundle:.checkmate))}};if let bloom=board.hoverBloom{if bloom.reach.contains(square){parts.append(String(localized:"in hovered piece reach",bundle:.checkmate))};if bloom.defenders.contains(square){parts.append(String(localized:"defends \(bloom.square)",bundle:.checkmate))}};if let caption=board.wrongMoveCaption,caption.square==square,!caption.text.isEmpty{parts.append(caption.text)};return parts.joined(separator:", ")}
    override func accessibilityFrame()->NSRect {guard let b=board,let w=b.window else{return .zero};return w.convertToScreen(b.convert(b.squareRect(square),to:nil))}
    override func isAccessibilityFocused()->Bool {board?.focus==square && board?.window?.firstResponder === board}
    override func setAccessibilityFocused(_ value:Bool){if value{board?.focus=square;board?.window?.makeFirstResponder(board);board?.keyboardFocusVisible=true;board?.needsDisplay=true;NSAccessibility.post(element:self,notification:.focusedUIElementChanged)}}
    override func accessibilityPerformPress()->Bool {guard let board=board else{return false};board.focus=square;board.window?.makeFirstResponder(board);board.keyboardFocusVisible=true;board.activate?(square);board.needsDisplay=true;return true}
}
/// A file or rank header of the board grid, in the order the board is drawn: "File a" or "Rank 8".
final class BoardHeaderAccessibility:NSAccessibilityElement {
    weak var board:BoardView?;let column:Bool,index:Int
    init(board:BoardView,column:Bool,index:Int){self.board=board;self.column=column;self.index=index;super.init();setAccessibilityParent(board)}
    override func accessibilityRole()->NSAccessibility.Role? {.staticText}
    override func accessibilityLabel()->String? {guard let board=board else{return nil};return column ? String(localized:"File \(board.gridFile(index))",bundle:.checkmate,comment:"A board column and its letter"):String(localized:"Rank \(board.gridRank(index))",bundle:.checkmate,comment:"A board row and its number")}
    override func accessibilityFrame()->NSRect {guard let b=board,let w=b.window else{return .zero};let r=b.boardRect,s=r.width/8;return w.convertToScreen(b.convert(column ? NSRect(x:r.minX+CGFloat(index)*s,y:r.minY,width:s,height:s):NSRect(x:r.minX,y:r.maxY-CGFloat(index+1)*s,width:s,height:s),to:nil))}
}
/// The review's evaluation bar, read aloud in plain words over the bar's own frame (R-17).
final class EvaluationBarAccessibility:NSAccessibilityElement {
    weak var board:BoardView?
    init(board:BoardView){self.board=board;super.init();setAccessibilityParent(board);setAccessibilityIdentifier("board-evaluation")}
    override func accessibilityRole()->NSAccessibility.Role? {.staticText}
    override func accessibilityLabel()->String? {board?.evaluationLabel}
    override func accessibilityFrame()->NSRect {guard let b=board,let w=b.window,let share=b.evaluation else{return .zero};let parts=BoardView.evaluationBar(board:b.boardRect,share:share,blackAtBottom:b.blackAtBottom);return w.convertToScreen(b.convert(parts.white.union(parts.black),to:nil))}
}
/// Review files are read off the main thread, one at a time, shared by Finder opens and board drops: a newer read
/// replaces an older one, and a read that finishes after another activity was chosen is discarded, so a slow file
/// never replaces what the learner opened or chose since. Starting a read first supersedes any older open or import
/// still running, so that one cannot finish during the read and discard it.
@MainActor final class ReviewFileReader {
    var activity:()->Int={0},supersede:()->Void={},read:@Sendable (URL) throws->Data=ReviewDrop.bounded
    /// A synchronous read cannot be cancelled, so only one runs; a request made during it waits, and a newer one replaces it.
    private var reading=false,queued:(file:URL,prepare:@Sendable (URL) throws->URL,started:Int,deliver:(Data)->Void,failed:(Error)->Void)?
    func load(_ file:URL,deliver:@escaping (Data)->Void,failed:@escaping ()->Void){load(file,deliver:deliver,rejected:{_ in failed()})}
    /// `prepare` runs off the main thread before the read, so resolving and checking a file on a slow volume never blocks.
    func load(_ file:URL,prepare:@escaping @Sendable (URL) throws->URL={$0},deliver:@escaping (Data)->Void,rejected:@escaping (Error)->Void){supersede();queued=(file,prepare,activity(),deliver,rejected);if !reading{readNext()}}
    private func readNext(){guard let request=queued else{reading=false;return};queued=nil;guard activity()==request.started else{readNext();return};reading=true;let read=read,prepare=request.prepare
        Task{let result=await Task.detached{Result{try read(prepare(request.file))}}.value;guard queued==nil,activity()==request.started else{readNext();return};reading=false;switch result{case .success(let data):request.deliver(data);case .failure(let error):request.failed(error)}}}
}
/// A dropped file is accepted only if it is a downloaded regular file within the import limit: a symlink is followed to
/// its file, and a pipe or an iCloud placeholder is refused with a reason. It touches the file system, so it runs off the main thread.
enum ReviewDrop {
    struct Rejection:Error {let reason:String}
    static let unreadable=String(localized:"This file could not be read.",bundle:.checkmate)
    @Sendable static func validated(_ url:URL)throws -> URL {
        let file=url.resolvingSymlinksInPath()
        let values:URLResourceValues;do{values=try file.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.ubiquitousItemDownloadingStatusKey])}catch{throw Rejection(reason:unreadable)}
        guard values.isRegularFile==true,let size=values.fileSize else{throw Rejection(reason:String(localized:"Drop a PGN or FEN file.",bundle:.checkmate))}
        if let status=values.ubiquitousItemDownloadingStatus,status != .current{throw Rejection(reason:String(localized:"This file is still in iCloud. Download it in Finder, then drop it again.",bundle:.checkmate))}
        guard size<=ReviewPolicy.maximumBytes else{throw Rejection(reason:tooLarge)}
        return file
    }
    static let tooLarge=String(localized:"This file is larger than the 16 MiB import limit.",bundle:.checkmate)
    /// The record files the board takes; the extension is matched without case.
    static let recordExtensions:Set<String>=["pgn","fen"]
    /// Whether a drag carries one game record: a single .pgn or .fen file, or, with no file, text that reads as one.
    static func accepts(_ pasteboard:NSPasteboard)->Bool {
        if let files=pasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],!files.isEmpty{return files.count==1 && recordExtensions.contains(files[0].pathExtension.lowercased())}
        return pasteboard.string(forType:.string).map(looksLikeRecord) ?? false
    }
    /// Whether text reads as a game record: a FEN position, PGN tag pairs, or movetext from move one. It is only a first
    /// look; the importer still decides what the text holds.
    static func looksLikeRecord(_ text:String)->Bool {
        guard text.utf8.count<=ReviewPolicy.maximumBytes else{return false}
        let trimmed=text.trimmingCharacters(in:.whitespacesAndNewlines),fields=trimmed.split(whereSeparator:{$0.isWhitespace})
        if fields.count==4 || fields.count==6,fields[0].filter({$0=="/"}).count==7,fields[0].allSatisfy({"pnbrqkPNBRQK12345678/".contains($0)}),fields[1]=="w" || fields[1]=="b"{return true}
        return trimmed.range(of:#"^\[[A-Za-z0-9_]+\s+""#,options:.regularExpression) != nil || trimmed.range(of:#"^1\.\s*(\.\.\s*)?([KQRBN][a-h1-8]?x?[a-h][1-8]|[a-h](x[a-h])?[1-8]|O-O)"#,options:.regularExpression) != nil
    }
    /// The file's bytes, read from the one file opened (never a pipe or device, which could block or never end) and
    /// at most one byte past the import limit, so a file that grew or was replaced after its size was checked is refused unloaded.
    @Sendable static func bounded(_ url:URL)throws -> Data {
        let descriptor=Darwin.open(url.path,O_RDONLY|O_NONBLOCK|O_CLOEXEC);guard descriptor>=0 else{throw Rejection(reason:unreadable)}
        let handle=FileHandle(fileDescriptor:descriptor,closeOnDealloc:true);var status=stat();guard fstat(descriptor,&status)==0,status.st_mode & S_IFMT == S_IFREG else{throw Rejection(reason:String(localized:"Drop a PGN or FEN file.",bundle:.checkmate))}
        guard let data=try readBounded(handle,limit:ReviewPolicy.maximumBytes) else{throw Rejection(reason:tooLarge)};return data
    }
}
final class BoardView:NSView,NSAccessibilityCustomRotorItemSearchDelegate {
    var selected:String? {didSet{if selected != oldValue{breathStart=ProcessInfo.processInfo.systemUptime;updateBreathing()}}}
    /// False when a click on a destination cannot play now (opponent’s piece, opponent’s turn, imagined board).
    var destinationsPlayable=true
    /// Move puzzles show no destinations; a drop there is graded wherever it lands.
    var dropsAnywhere=false
    /// A move animation belongs to one transition, the board before the move and the exact board it lands on, and moves
    /// forward only: once the landing board is shown, any other board (the board before the move too, as an undo shows)
    /// cancels it, and so does any board but the landing one while it is awaited. A hypothetical board, a replacement game
    /// or another activity never keeps it, even one with a same-coloured piece on the destination.
    /// What the board is showing, apart from its pieces (see GameWindow's presentations). A move animation belongs to the
    /// source it started in: any change of source ends it, even to a board with identical pieces.
    var displaySource="" {didSet{if displaySource != oldValue{cancelAnimation();sketch.clear();wrongMoveCaption=nil;clearHoverTracking()}}}
    var position:Position=[:] {didSet{if position != oldValue{sketch.clear();clearHoverTracking()};if position != oldValue,let current=transition{if let next=current.advanced(to:position){transition=next}else{cancelAnimation()}}}}
    /// The learner's own arrows and circles (B-11): a move or another board clears them.
    private(set) var sketch=BoardSketch() {didSet{if sketch != oldValue{needsDisplay=true}}}
    /// The arrow a right-drag is drawing, shown until the button is released.
    private(set) var sketchPreview:BoardSketch.Mark?
    private var rightPress:(square:String,brush:BoardSketch.Brush)?
    var destinations:[String]=[],attacked:[String]=[],highlights:[Highlight]=[],counts:[String]=[],explicitMotion:PieceMotion?,theme="wood"
    /// Zero-reading Stage 0/1 visual overlays (F-04): golden target stars, crimson lava zones/lasers,
    /// pulsing check threat rays, 0.4s illegal-drop legal track flash, and hanging-piece guardrail halo.
    var starSquares:Set<String>=[] {didSet{if starSquares != oldValue{updateBreathing()}}}
    var lavaZones:Set<String>=[] {didSet{if lavaZones != oldValue{needsDisplay=true}}}
    var lavaRays:[(from:String,to:String)]=[] {didSet{needsDisplay=true}}
    var checkThreatRays:[(from:String,to:String)]=[] {didSet{updateBreathing()}}
    var flashTrackSquares:Set<String>=[] {didSet{if flashTrackSquares != oldValue{needsDisplay=true}}}
    var guardrailWarningSquare:String? {didSet{if guardrailWarningSquare != oldValue{updateBreathing()}}}
    /// When true, illegal drags play an elastic spring-back animation and flash legal destinations for 0.4s.
    var elasticIllegalBounceEnabled=false
    /// When true, suppresses move animation rendering (for Stage 3 blindfold mental calculation mode, F-15).
    var blindfoldHideMotion=false
    private var bounceState:(piece:String,fromPoint:NSPoint,toSquare:String,start:TimeInterval,duration:TimeInterval)?
    private var bounceTimer:Timer?
    private var flashTimer:Timer?
    var focus="e2" {didSet{if focus != oldValue{noteFocusRingMaskChanged()}}}
    var arrows:[[String]]=[] {didSet{if arrows != oldValue{arrowElapsed=0;arrowStart=ProcessInfo.processInfo.systemUptime;updateBreathing()}}}
    var primaryMoveArrow:[String]? {arrows.first{$0.count==2 && ChessRules.validSquare($0[0]) && ChessRules.validSquare($0[1]) && $0[0] != $0[1]}}
    /// A lesson's guard lines, [from, to]: drawn like the Inspector's protection connectors, under the arrows.
    var guards:[[String]]=[]
    /// White's share of the review's evaluation bar, 0...1, drawn in the margin right of the board (R-17); nil hides it.
    var evaluation:Double? {didSet{if evaluation != oldValue{needsDisplay=true}}}
    /// The bar in plain words for VoiceOver; read only while the bar is shown.
    var evaluationLabel:String?
    private lazy var evaluationElement=EvaluationBarAccessibility(board:self)
    var relationshipConnectors:[RelationshipConnector]=[]
    var relationshipMode:RelationshipMode? {didSet{if relationshipMode != oldValue{updateBreathing()}}}
    var inspectRelationship:((RelationshipMode)->Void)?,dismissRelationships:(()->Bool)?
    // Preference injection is available only in isolated silent automation.
    var automationReduceMotion:Bool?
    var automationIncreaseContrast:Bool?
    var shouldReduceMotion:Bool {NativePolicy.silent ? automationReduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion:NSWorkspace.shared.accessibilityDisplayShouldReduceMotion}
    var shouldIncreaseContrast:Bool {NativePolicy.silent ? automationIncreaseContrast ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast:NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast}
    /// Inline Studio pill shown adjacent to `square` when an illegal/wrong move springs back.
    var wrongMoveCaption:(square:String,text:String)? {didSet{needsDisplay=true;announceWrongMoveCaptionIfNeeded(oldSquare:oldValue?.square,oldText:oldValue?.text)}}
    /// Peek layer state (defaulting to empty/nil/false until wired).
    var peekThreats:[String]=[] {didSet{if peekThreats != oldValue{updateBreathing()}}}
    var peekThreatRays:[(from:String,to:String)]=[] {didSet{needsDisplay=true}}
    var peekGhostPieces:[(piece:String,square:String,alpha:CGFloat)]=[] {didSet{needsDisplay=true}}
    var peekArrows:[[String]]=[] {didSet{if peekArrows != oldValue{needsDisplay=true}}}
    var peekFallbackOption:Bool=false {didSet{if !peekFallbackOption,optionPeekActive{optionPeekActive=false;onPeekHoldEnd?()}}}
    var onPeekHoldStart:(()->Void)?
    var onPeekHoldEnd:(()->Void)?
    var onSpaceTap:(()->Void)?
    var onDoubleTapBoard:(()->Void)?
    /// Hovered piece reach and defenders after dwell (`RelationshipController.hoverDwell`).
    var hoverBloom:RelationshipHoverBloom? {didSet{if hoverBloom != oldValue{needsDisplay=true}}}
    var onHoverSquare:((String?,TimeInterval)->Void)?
    private let hoverController=RelationshipController()
    private var hoverTimer:Timer?,hoverTrackedSquare:String?
    static let peekHoldThreshold:TimeInterval=0.20
    private var spacePress:(downTimestamp:TimeInterval,downUptime:TimeInterval,peekActive:Bool,timer:Timer?)?
    private var optionPeekActive=false
    var isPeekHoldActive:Bool {spacePress?.peekActive == true || optionPeekActive}
    var reviewKey:((UInt16)->Bool)?,dropReview:((Data)->Void)?,dropRejected:((String)->Void)?
    /// The application's reader replaces this one, so a drop and a Finder open supersede each other.
    var reviewFiles=ReviewFileReader()
    /// Keyboard focus is shown with the system focus ring around the focused square; a pointer user sees none.
    var keyboardFocusVisible=false {didSet{if keyboardFocusVisible != oldValue{noteFocusRingMaskChanged()}}}
    override var focusRingMaskBounds:NSRect {keyboardFocusVisible ? squareRect(focus):.zero}
    override func drawFocusRingMask(){squareRect(focus).fill()}
    var activate:((String)->Void)?,clearSelection:(()->Void)?,onLayout:(()->Void)?
    /// Whether a press on this square may drag its piece; elsewhere a press is only a click.
    var canDrag:((String)->Bool)?
    /// A dragged piece dropped on a square it cannot reach (it snaps back): the host may explain why.
    var refusedDrop:((String,String)->Void)?
    /// Discovery-First drag-drop handler receiving `(from, to, dropPoint)` for both legal and illegal drops (including drag-onto-friendly).
    var handleDiscoveryDrop:((String,String,NSPoint)->Bool)?
    // A press that never becomes a drag is a click on the square it started on, however far the pointer drifts,
    // even across a square edge; only a release off the board cancels it. Dragging a piece selects it as the drag
    // starts and, on release over another square, activates that square, so drops reuse the click rules for
    // moves, promotion and lessons.
    private static let dragThreshold:CGFloat=4
    private var press:(square:String,origin:NSPoint)?,drag:(from:String,point:NSPoint)?,droppedMove:(from:String,to:String)?
    var dragging:Bool {drag != nil}
    /// A pawn moving diagonally always captures, even onto the empty square of an en passant capture.
    func captures(on square:String)->Bool {if position[square] != nil{return true};guard let from=selected,position[from]?.last=="p" else{return false};return from.first != square.first}
    func isDropped(_ m:MoveRecord)->Bool {droppedMove.map{$0.from==m.from && $0.to==m.to} ?? false}
    override func layout(){super.layout();noteFocusRingMaskChanged();onLayout?()}
    private var moves:[(piece:String,from:String,to:String)]=[],captured:[String:String]=[:],animationStart:TimeInterval=0,animationDuration=0.0,timer:Timer?
    /// The identity of the running animation: the boards on either side of the move it draws, and how far the displayed
    /// board has followed it. The move may be applied after `animate`, so the animation can start over the board before
    /// it (awaiting the landing board) or over the landing board itself (landed).
    struct MoveTransition:Equatable {let before:Position,landing:Position;let phase:Phase
        enum Phase:Equatable {case awaitingLanding,landed}
        /// The transition starting over `position`, or nil when that board is neither side of the move.
        static func starting(before:Position,landing:Position,over position:Position)->MoveTransition? {
            if position==landing{return MoveTransition(before:before,landing:landing,phase:.landed)}
            if position==before{return MoveTransition(before:before,landing:landing,phase:.awaitingLanding)}
            return nil
        }
        /// The transition once `position` replaces the displayed board, or nil when that board ends it: only the landing
        /// board, while it is still awaited, continues it.
        func advanced(to position:Position)->MoveTransition? {phase == .awaitingLanding && position==landing ? MoveTransition(before:before,landing:landing,phase:.landed):nil}
    }
    private(set) var transition:MoveTransition?
    private lazy var squares=ChessRules.squares.map{SquareAccessibility(board:self,square:$0)}
    override var acceptsFirstResponder:Bool {true}
    override var mouseDownCanMoveWindow:Bool {false}
    /// The click that brings the window forward also plays: the second click of a move is often that click.
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    /// Draggable pieces show an open hand and a piece being dragged a closed hand, so dragging is discoverable.
    func cursor(at point:NSPoint)->NSCursor {if drag != nil{return .closedHand};guard let sq=square(at:point),position[sq] != nil,canDrag?(sq)==true else{return .arrow};return .openHand}
    private var cursorArea:NSTrackingArea?
    override func updateTrackingAreas(){super.updateTrackingAreas();if let cursorArea{removeTrackingArea(cursorArea)};let area=NSTrackingArea(rect:.zero,options:[.mouseMoved,.mouseEnteredAndExited,.cursorUpdate,.activeInKeyWindow,.inVisibleRect],owner:self);addTrackingArea(area);cursorArea=area}
    override func cursorUpdate(with e:NSEvent){cursor(at:convert(e.locationInWindow,from:nil)).set()}
    override func mouseMoved(with e:NSEvent){
        let point=convert(e.locationInWindow,from:nil)
        cursor(at:point).set()
        let sq=square(at:point)
        let time=e.timestamp>0 ? e.timestamp:ProcessInfo.processInfo.systemUptime
        onHoverSquare?(sq,time)
        trackHover(at:sq,time:time)
    }
    override func mouseExited(with e:NSEvent){
        super.mouseExited(with:e)
        let time=e.timestamp>0 ? e.timestamp:ProcessInfo.processInfo.systemUptime
        onHoverSquare?(nil,time)
        clearHoverTracking()
    }
    private func clearHoverTracking(){
        hoverTimer?.invalidate();hoverTimer=nil;hoverTrackedSquare=nil
        hoverController.clearHover()
        if hoverBloom != nil {hoverBloom=nil}
    }
    private func trackHover(at sq:String?,time:TimeInterval){
        let pieceSquare=sq.flatMap{position[$0]==nil ? nil:$0}
        if pieceSquare != hoverTrackedSquare {
            hoverTimer?.invalidate();hoverTimer=nil;hoverTrackedSquare=pieceSquare
        }
        hoverController.noteHover(sq,board:position,at:time)
        if hoverBloom != hoverController.hoverBloom {hoverBloom=hoverController.hoverBloom}
        if let pieceSquare,hoverBloom==nil,hoverTimer==nil {
            let scheduledBoard=position
            let dwell=RelationshipController.hoverDwell
            let timer=Timer(timeInterval:dwell,repeats:false){[weak self] _ in
                MainActor.assumeIsolated {
                    guard let self,self.hoverTrackedSquare==pieceSquare,self.position==scheduledBoard else{return}
                    self.hoverController.noteHover(pieceSquare,board:self.position,at:time+dwell)
                    if self.hoverBloom != self.hoverController.hoverBloom {self.hoverBloom=self.hoverController.hoverBloom}
                }
            }
            hoverTimer=timer
            RunLoop.main.add(timer,forMode:.common)
        }
    }
    /// A grid of 64 square buttons, top row first as drawn, with file and rank headers: VoiceOver can read a row or a column.
    override func accessibilityRole()->NSAccessibility.Role? {.grid}
    override func accessibilityLabel()->String? {String(localized:"Chessboard",bundle:.checkmate)}
    override func accessibilityRowCount()->Int {8}
    override func accessibilityColumnCount()->Int {8}
    func gridRow(_ sq:String)->Int {let rank=Int(sq.suffix(1)) ?? 1;return blackAtBottom ? rank-1:8-rank}
    func gridColumn(_ sq:String)->Int {let file=Int(sq.utf8.first ?? 97)-97;return blackAtBottom ? 7-file:file}
    func gridFile(_ column:Int)->String {String(UnicodeScalar(UInt8(97+(blackAtBottom ? 7-column:column))))}
    func gridRank(_ row:Int)->String {String(blackAtBottom ? row+1:8-row)}
    override func accessibilityCell(forColumn column:Int,row:Int)->Any? {guard (0..<8).contains(column),(0..<8).contains(row) else{return nil};let sq=gridFile(column)+gridRank(row);return squares.first{$0.square==sq}}
    private lazy var columnHeaders=(0..<8).map{BoardHeaderAccessibility(board:self,column:true,index:$0)}
    private lazy var rowHeaders=(0..<8).map{BoardHeaderAccessibility(board:self,column:false,index:$0)}
    override func accessibilityColumnHeaderUIElements()->[Any]? {columnHeaders}
    override func accessibilityRowHeaderUIElements()->[Any]? {rowHeaders}
    /// "attacked by N, defended by M" for the side that owns the square: its piece's colour, or on an empty square the
    /// colour of the selected piece. Attackers are the other side's pieces reaching it, defenders the owner's.
    func pressure(on sq:String)->String {
        guard let owner=position[sq]?.first ?? selected.flatMap({position[$0]?.first}) else{let white=TrainingGeometry.attackers(of:sq,color:"w",board:position).count,black=TrainingGeometry.attackers(of:sq,color:"b",board:position).count;return String(localized:"reached by \(white) White and \(black) Black",bundle:.checkmate,comment:"An empty square's description: how many pieces of each side reach it")}
        let other:Character=owner=="w" ? "b":"w";return String(localized:"attacked by \(TrainingGeometry.attackers(of:sq,color:other,board:position).count), defended by \(TrainingGeometry.attackers(of:sq,color:owner,board:position).count)",bundle:.checkmate,comment:"A square's description: how many pieces attack and defend it")
    }
    enum Rotor {case pieces,attacked,peek}
    private lazy var rotors=[NSAccessibilityCustomRotor(label:String(localized:"Pieces",bundle:.checkmate),itemSearchDelegate:self),NSAccessibilityCustomRotor(label:String(localized:"Attacked Pieces",bundle:.checkmate),itemSearchDelegate:self),NSAccessibilityCustomRotor(label:String(localized:"Peek Threats",bundle:.checkmate),itemSearchDelegate:self)]
    override func accessibilityCustomRotors()->[NSAccessibilityCustomRotor] {rotors}
    /// The rotor's squares in reading order (top row first, left to right): every piece, attacked pieces, or Peek targets.
    func rotorSquares(_ rotor:Rotor)->[String] {
        if rotor == .peek {
            var set=Set<String>(peekThreats.filter{ChessRules.validSquare($0)})
            for ray in peekThreatRays{if ChessRules.validSquare(ray.from){set.insert(ray.from)};if ChessRules.validSquare(ray.to){set.insert(ray.to)}}
            for ghost in peekGhostPieces where ChessRules.validSquare(ghost.square){set.insert(ghost.square)}
            for arrow in peekArrows where arrow.count==2{if ChessRules.validSquare(arrow[0]){set.insert(arrow[0])};if ChessRules.validSquare(arrow[1]){set.insert(arrow[1])}}
            return set.sorted{(gridRow($0),gridColumn($0))<(gridRow($1),gridColumn($1))}
        }
        let pieces=position.keys.filter{ChessRules.validSquare($0)}.sorted{(gridRow($0),gridColumn($0))<(gridRow($1),gridColumn($1))}
        guard rotor == .attacked else{return pieces}
        return pieces.filter{sq in let other:Character=position[sq]?.first=="w" ? "b":"w";return !TrainingGeometry.attackers(of:sq,color:other,board:position).isEmpty}
    }
    func rotor(_ rotor:NSAccessibilityCustomRotor,resultFor parameters:NSAccessibilityCustomRotor.SearchParameters)->NSAccessibilityCustomRotor.ItemResult? {
        let kind:Rotor=rotor===rotors[2] ? .peek:(rotor===rotors[1] ? .attacked:.pieces),filter=parameters.filterString.lowercased()
        let candidates=rotorSquares(kind).compactMap{sq in squares.first{$0.square==sq}}.filter{filter.isEmpty || $0.label(pressure:kind == .attacked).lowercased().contains(filter)}
        let forward=parameters.searchDirection == .next
        let target:SquareAccessibility?
        if let current=parameters.currentItem?.targetElement as? SquareAccessibility,let index=candidates.firstIndex(where:{$0===current}){let next=index+(forward ? 1:-1);target=candidates.indices.contains(next) ? candidates[next]:nil}
        else{target=forward ? candidates.first:candidates.last}
        guard let target else{return nil};let result=NSAccessibilityCustomRotor.ItemResult(targetElement:target);result.customLabel=target.label(pressure:kind == .attacked);return result
    }
    /// In a review the plain arrow keys move through the game and its imagined lines (R-8); Option with the arrow keys
    /// explores squares.
    var reviewNavigation=false
    override func accessibilityHelp()->String? {
        if reviewNavigation{return String(localized:"Left and Right arrows step through the line shown, an imagined one too. Up and Down arrows switch between other moves played from the same position. Home and End go to the line's start and end. Hold Option with the arrow keys to explore squares, then press Return to choose a piece or destination. Escape clears your selection.",bundle:.checkmate)}
        if peekFallbackOption{return String(localized:"Use arrow keys to explore squares, Return or tap Space to choose a piece or destination, and hold Space or Option to peek at threats. Escape clears your selection.",bundle:.checkmate)}
        return String(localized:"Use arrow keys to explore squares, Return or tap Space to choose a piece or destination, and hold Space to peek at threats. Escape clears your selection.",bundle:.checkmate)
    }
    override func isAccessibilityElement()->Bool {true}
    /// The 64 squares first, then the sixteen headers, then the evaluation bar while it is shown.
    override func accessibilityChildren()->[Any]? {squares+columnHeaders+rowHeaders+(evaluation != nil && evaluationLabel != nil ? [evaluationElement]:[])}
    override var accessibilityFocusedUIElement:Any? {squares.first{$0.square==focus}}
    override func accessibilityHitTest(_ point:NSPoint)->Any? {guard let window=window else{return self};let local=convert(window.convertPoint(fromScreen:point),from:nil);guard let sq=square(at:local) else{return self};return squares.first{$0.square==sq}}
    var boardRect:NSRect {let side=max(0,min(bounds.width,bounds.height));return NSRect(x:(bounds.width-side)/2,y:(bounds.height-side)/2,width:side,height:side)}
    /// Black at the bottom: the learner's own side is always nearest them. Every square position, coordinate
    /// label and arrow-key direction follows it.
    var blackAtBottom=false {didSet{if blackAtBottom != oldValue{needsDisplay=true;noteFocusRingMaskChanged();onLayout?()}}}
    func squareRect(_ sq:String)->NSRect {guard ChessRules.validSquare(sq) else{return .zero};let r=boardRect,s=r.width/8,file=Int(sq.utf8.first!-97),rank=Int(sq.suffix(1))!-1,column=blackAtBottom ? 7-file:file,row=blackAtBottom ? 7-rank:rank;return NSRect(x:r.minX+CGFloat(column)*s,y:r.minY+CGFloat(row)*s,width:s,height:s)}
    func square(at p:NSPoint)->String? {let r=boardRect;guard r.contains(p),r.width>0 else{return nil};let column=min(7,Int((p.x-r.minX)/(r.width/8))),row=min(7,Int((p.y-r.minY)/(r.height/8)));return String(UnicodeScalar(97+(blackAtBottom ? 7-column:column))!)+String((blackAtBottom ? 7-row:row)+1)}
    private var overlayTimer:Timer?,breathStart=ProcessInfo.processInfo.systemUptime
    var moveAnimationActive:Bool {timer != nil}
    var breathing:Bool {overlayTimer != nil && selected != nil}
    var animatingArrow:Bool {overlayTimer != nil && primaryMoveArrow != nil && relationshipMode==nil}
    private var arrowStart=ProcessInfo.processInfo.systemUptime,arrowElapsed:TimeInterval=0
    override init(frame:NSRect){super.init(frame:frame);registerForDraggedTypes([.fileURL,.string])
        for name in [NSWindow.didBecomeKeyNotification,NSWindow.didResignKeyNotification,NSWindow.didMiniaturizeNotification,NSWindow.didDeminiaturizeNotification,NSWindow.willCloseNotification]{NotificationCenter.default.addObserver(self,selector:#selector(windowActivityChanged(_:)),name:name,object:nil)}
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(displayOptionsChanged),name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
    }
    deinit {overlayTimer?.invalidate();timer?.invalidate();bounceTimer?.invalidate();flashTimer?.invalidate();hoverTimer?.invalidate();spacePress?.timer?.invalidate();NotificationCenter.default.removeObserver(self);NSWorkspace.shared.notificationCenter.removeObserver(self)}
    override func viewDidMoveToWindow(){super.viewDidMoveToWindow();updateBreathing()}
    override var isHidden:Bool {didSet{updateBreathing()}}
    override func becomeFirstResponder()->Bool {let result=super.becomeFirstResponder();if NSApp.currentEvent?.type == .keyDown{keyboardFocusVisible=true};needsDisplay=true;return result}
    override func resignFirstResponder()->Bool {let result=super.resignFirstResponder();endAllPeeks();needsDisplay=true;return result}
    override func viewDidChangeEffectiveAppearance(){super.viewDidChangeEffectiveAppearance();needsDisplay=true}
    /// The theme in the window's appearance: a dark window gets the dimmed variant.
    var palette:BoardPalette {BoardPalette.theme(theme,dark:effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua)}
    @objc private func windowActivityChanged(_ notification:Notification){guard notification.object as? NSWindow === window else{return};let closing=notification.name == NSWindow.willCloseNotification;if closing || notification.name == NSWindow.didResignKeyNotification || notification.name == NSWindow.didMiniaturizeNotification{endAllPeeks();clearHoverTracking()};updateBreathing(closing:closing)}
    @objc private func displayOptionsChanged(){if shouldReduceMotion{cancelAnimation()};updateBreathing()}
    func updateBreathing(closing:Bool=false){
        let hasPulse = selected != nil || !starSquares.isEmpty || !checkThreatRays.isEmpty || !peekThreats.isEmpty || guardrailWarningSquare != nil || (primaryMoveArrow != nil && relationshipMode==nil)
        let active = !closing && hasPulse && window?.isKeyWindow == true && window?.isVisible == true && window?.isMiniaturized == false && !isHiddenOrHasHiddenAncestor && !shouldReduceMotion
        if !active {overlayTimer?.invalidate();overlayTimer=nil}
        else if overlayTimer==nil {breathStart=ProcessInfo.processInfo.systemUptime;arrowStart=breathStart-arrowElapsed;let timer=Timer(timeInterval:BoardOverlay.refreshInterval,repeats:true){[weak self] _ in guard let self=self else{return};if self.animatingArrow{self.arrowElapsed=ProcessInfo.processInfo.systemUptime-self.arrowStart};self.needsDisplay=true};overlayTimer=timer;RunLoop.main.add(timer,forMode:.common)}
        needsDisplay=true
    }
    private func endAllPeeks(){
        if let press=spacePress{press.timer?.invalidate();spacePress=nil;if press.peekActive{onPeekHoldEnd?()}}
        if optionPeekActive{optionPeekActive=false;onPeekHoldEnd?()}
    }
    private func announceWrongMoveCaptionIfNeeded(oldSquare:String?,oldText:String?){
        guard let caption=wrongMoveCaption,ChessRules.validSquare(caption.square) else{return}
        let trimmed=caption.text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !trimmed.isEmpty,(oldSquare != caption.square || oldText != caption.text) else{return}
        NSAccessibility.post(element:self,notification:.announcementRequested,userInfo:[.announcement:trimmed,.priority:NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// Triggers a critically damped 180ms spring-back from an illegal drop point and flashes legal destinations for 0.4s (F-04).
    func triggerIllegalBounce(from square:String,droppedAt point:NSPoint?=nil,legalDestinations:[String]) {
        flashTimer?.invalidate()
        flashTrackSquares=Set(legalDestinations)
        flashTimer=Timer.scheduledTimer(withTimeInterval:0.40,repeats:false){[weak self] _ in
            self?.flashTrackSquares=[]
        }
        guard !shouldReduceMotion,let piece=position[square],let dropPoint=point else {
            needsDisplay=true
            return
        }
        bounceTimer?.invalidate()
        bounceState=(piece:piece,fromPoint:dropPoint,toSquare:square,start:ProcessInfo.processInfo.systemUptime,duration:BoardOverlay.moveDuration)
        let timer=Timer(timeInterval:Metrics.frameInterval,repeats:true){[weak self] t in
            guard let self,let state=self.bounceState else {t.invalidate();return}
            let elapsed=ProcessInfo.processInfo.systemUptime - state.start
            if elapsed >= state.duration {
                self.bounceState=nil
                self.bounceTimer=nil
                t.invalidate()
            }
            self.needsDisplay=true
        }
        bounceTimer=timer
        RunLoop.main.add(timer,forMode:.common)
        needsDisplay=true
    }
    /// The selected piece's breathing halo.
    private func halo(_ rect:NSRect,color:NSColor?=nil){
        let side=rect.width,pulse=breathing ? BoardOverlay.breath(at:ProcessInfo.processInfo.systemUptime-breathStart):0.5
        let inset=side*(BoardOverlay.haloInset-BoardOverlay.haloExpansion*pulse),path=NSBezierPath(ovalIn:rect.insetBy(dx:inset,dy:inset))
        let color=color ?? palette.ink
        color.withAlphaComponent(BoardOverlay.haloFillLow+(BoardOverlay.haloFillHigh-BoardOverlay.haloFillLow)*pulse).setFill();path.fill()
        color.withAlphaComponent(shouldIncreaseContrast ? 1:BoardOverlay.haloStrokeLow+(BoardOverlay.haloStrokeHigh-BoardOverlay.haloStrokeLow)*pulse).setStroke()
        path.lineWidth=side*BoardOverlay.haloWidth;path.stroke()
    }
    required init?(coder:NSCoder){fatalError()}
    override func mouseDown(with e:NSEvent){keyboardFocusVisible=false;window?.makeFirstResponder(self);drag=nil;wrongMoveCaption=nil;clearHoverTracking();let point=convert(e.locationInWindow,from:nil);press=square(at:point).map{($0,point)};if let sq=press?.square{focus=sq;sketch.clear()};needsDisplay=true}
    override func mouseDragged(with e:NSEvent){
        guard let press=press else{return};let point=convert(e.locationInWindow,from:nil)
        if drag==nil {
            // A press on the selected piece’s capture target is a click on that target, never a drag of the captured piece.
            guard hypot(point.x-press.origin.x,point.y-press.origin.y)>=Self.dragThreshold,position[press.square] != nil,canDrag?(press.square)==true,selected==press.square || !destinations.contains(press.square) else{return}
            if selected != press.square{activate?(press.square)}
            guard selected==press.square,position[press.square] != nil else{self.press=nil;return}
        }
        if drag==nil{NSCursor.closedHand.set()};drag=(press.square,point);needsDisplay=true
    }
    override func mouseUp(with e:NSEvent){
        let point=convert(e.locationInWindow,from:nil)
        defer{press=nil;drag=nil;cursor(at:point).set();needsDisplay=true}
        guard let press=press else{return};let target=square(at:point)
        guard let drag=drag else{if target != nil{if e.clickCount==2,let onDoubleTapBoard{onDoubleTapBoard()}else{activate?(press.square)}};return}
        if let target,target != drag.from,selected==drag.from,handleDiscoveryDrop?(drag.from,target,point) == true {
            focus=target
            return
        }
        // A drop anywhere but a playable destination snaps back and keeps the piece selected.
        guard let target=target,target != drag.from,selected==drag.from,dropsAnywhere || destinationsPlayable && destinations.contains(target) else{
            if let target,target != drag.from{
                if elasticIllegalBounceEnabled {triggerIllegalBounce(from:drag.from,droppedAt:point,legalDestinations:destinations)}
                refusedDrop?(drag.from,target)
            }
            return
        }
        focus=target;droppedMove=(drag.from,target);activate?(target);droppedMove=nil
    }
    // The right button only draws (B-11): it never selects, plays or drags, and a press during a left-button press or
    // drag is ignored. The board has no context menu, so nothing else answers it.
    override func rightMouseDown(with e:NSEvent){guard press==nil,drag==nil else{return};rightPress=square(at:convert(e.locationInWindow,from:nil)).map{($0,BoardSketch.Brush(modifiers:e.modifierFlags))};sketchPreview=nil}
    override func rightMouseDragged(with e:NSEvent){guard let rightPress else{return};let target=square(at:convert(e.locationInWindow,from:nil));let preview=target.flatMap{$0==rightPress.square ? nil:BoardSketch.Mark(from:rightPress.square,to:$0,brush:rightPress.brush)};if preview != sketchPreview{sketchPreview=preview;needsDisplay=true}}
    override func rightMouseUp(with e:NSEvent){defer{rightPress=nil;sketchPreview=nil;needsDisplay=true};guard let rightPress,let target=square(at:convert(e.locationInWindow,from:nil)) else{return};sketch.toggle(BoardSketch.Mark(from:rightPress.square,to:target,brush:rightPress.brush))}
    override func keyDown(with e:NSEvent){
        if e.modifierFlags.intersection([.command,.control,.option]).isEmpty,reviewKey?(e.keyCode)==true{return}
        let modifiers=e.modifierFlags.intersection([.command,.control,.option])
        if !modifiers.isEmpty && !(modifiers == .option && (123...126).contains(e.keyCode)){super.keyDown(with:e);return}
        if e.keyCode==49 {
            guard !e.isARepeat else{return}
            keyboardFocusVisible=true
            if onSpaceTap==nil && onPeekHoldStart==nil{activate?(focus);return}
            guard spacePress==nil else{return}
            let timer=Timer(timeInterval:Self.peekHoldThreshold,repeats:false){[weak self] _ in
                guard let self,var active=self.spacePress,!active.peekActive else{return}
                active.peekActive=true;active.timer=nil;self.spacePress=active
                self.onPeekHoldStart?()
            }
            spacePress=(downTimestamp:e.timestamp,downUptime:ProcessInfo.processInfo.systemUptime,peekActive:false,timer:timer)
            RunLoop.main.add(timer,forMode:.common)
            return
        }
        if e.isARepeat,!(123...126).contains(e.keyCode){return}
        if let char=e.charactersIgnoringModifiers?.lowercased(),char=="p" || char=="a"{inspectRelationship?(char=="p" ? .protected:.attacked);return}
        keyboardFocusVisible=true
        if e.keyCode==36{activate?(focus);return}
        if e.keyCode==53{endAllPeeks();if press != nil || drag != nil{press=nil;drag=nil;if let window{cursor(at:convert(window.mouseLocationOutsideOfEventStream,from:nil)).set()}};if dismissRelationships?()==true{needsDisplay=true;return};selected=nil;destinations=[];clearSelection?();needsDisplay=true;return}
        var f=Int(focus.utf8.first!-97),r=Int(focus.suffix(1))!-1;let step=blackAtBottom ? -1:1
        switch e.keyCode{case 123:f-=step;case 124:f+=step;case 125:r-=step;case 126:r+=step;default:super.keyDown(with:e);return}
        focus=String(UnicodeScalar(97+max(0,min(7,f)))!)+String(max(0,min(7,r))+1);needsDisplay=true
        if let square=squares.first(where:{$0.square==focus}){NSAccessibility.post(element:square,notification:.focusedUIElementChanged)}
    }
    override func keyUp(with e:NSEvent){
        guard e.keyCode==49 else{super.keyUp(with:e);return}
        guard !e.isARepeat,let press=spacePress else{return}
        press.timer?.invalidate();spacePress=nil
        let elapsed=(press.downTimestamp>0 && e.timestamp>=press.downTimestamp) ? (e.timestamp-press.downTimestamp):(ProcessInfo.processInfo.systemUptime-press.downUptime)
        if press.peekActive{onPeekHoldEnd?()}
        else if elapsed>=Self.peekHoldThreshold{onPeekHoldStart?();onPeekHoldEnd?()}
        else if let onSpaceTap{onSpaceTap()}
        else{activate?(focus)}
    }
    override func flagsChanged(with e:NSEvent){
        let mods=e.modifierFlags.intersection([.command,.control,.option,.shift])
        let optionOnly=peekFallbackOption && mods == .option
        if optionOnly,!optionPeekActive{optionPeekActive=true;onPeekHoldStart?()}
        else if !optionOnly,optionPeekActive{optionPeekActive=false;onPeekHoldEnd?()}
        super.flagsChanged(with:e)
    }
    /// Only a game record is taken (`ReviewDrop.accepts`); anything else shows no copy badge and cannot be dropped.
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {ReviewDrop.accepts(sender.draggingPasteboard) ? .copy:[]}
    /// A dropped file is checked and read off the main thread (`ReviewDrop.validated`); a refusal is reported with its reason.
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool {let pasteboard=sender.draggingPasteboard;guard ReviewDrop.accepts(pasteboard) else{return false};if let url=NSURL(from:pasteboard) as URL?{guard url.isFileURL else{return false}
            reviewFiles.load(url,prepare:ReviewDrop.validated,deliver:{[weak self] in self?.dropReview?($0)},rejected:{[weak self] error in self?.dropRejected?((error as? ReviewDrop.Rejection)?.reason ?? ReviewDrop.unreadable)});return true};if let text=pasteboard.string(forType:.string),text.utf8.count<=ReviewPolicy.maximumBytes{dropReview?(Data(text.utf8));return true};return false}
    func cancelAnimation(){timer?.invalidate();timer=nil;moves=[];captured=[:];transition=nil;needsDisplay=true}
    /// Animates `m` onto `landing`, the exact board the move produces (by default the placement of `m.after`). The board
    /// before the move is derived from `landing` by undoing the drawn moves and captures, so the animation runs only
    /// while the displayed board follows that transition (`MoveTransition`): a move whose landing board is unknown, or
    /// that does not belong to the board now shown, is not animated at all.
    func animate(_ m:MoveRecord,landing:Position?=nil,duration:Double=BoardOverlay.moveDuration){cancelAnimation();guard !blindfoldHideMotion,duration>0,!shouldReduceMotion,!isDropped(m),let landing=landing ?? TrainingMaterial.board(fen:m.after) else{return}
        var drawn=[(piece:m.color+m.piece,from:m.from,to:m.to)],taken:[String:String]=[:]
        if m.isCastle{let rank=String(m.from.suffix(1));drawn.append((m.color+"r",(m.flags.contains("k") ? "h":"a")+rank,(m.flags.contains("k") ? "f":"d")+rank))}
        if let p=m.captured{taken[m.flags.contains("e") ? String(m.to.prefix(1))+String(m.from.suffix(1)):m.to]=(m.color=="w" ? "b":"w")+p}
        var before=landing;for move in drawn{before[move.to]=nil};for move in drawn{before[move.from]=move.piece};for (square,piece) in taken{before[square]=piece}
        guard let transition=MoveTransition.starting(before:before,landing:landing,over:position) else{return}
        self.transition=transition;moves=drawn;captured=taken
        animationStart=ProcessInfo.processInfo.systemUptime;animationDuration=duration;let timer=Timer(timeInterval:Metrics.frameInterval,repeats:true){[weak self] _ in guard let self=self else{return};self.needsDisplay=true;if self.animationProgress>=1{self.cancelAnimation()}};self.timer=timer;RunLoop.main.add(timer,forMode:.common)}
    /// Monotonic, so a clock change never stalls or skips a move.
    private var animationProgress:Double {animationDuration>0 ? min(1,max(0,(ProcessInfo.processInfo.systemUptime-animationStart)/animationDuration)):1}
    /// Layers draw bottom to top: squares and their marks, Peek threats, zero-reading overlays, guard lines and relationships,
    /// arrows, pieces & ghost pieces, the learner's own marks, coordinates, wrong-move pill, then the review's evaluation bar.
    override func draw(_ dirty:NSRect){let s=boardRect.width/8;guard s>0 else{return}
        let palette=self.palette;drawSquares(palette,side:s);drawPeekThreats(palette,side:s);drawZeroReadingOverlays(side:s);drawRelationships(palette,side:s);drawPeekArrows(palette,side:s);drawArrows(palette,side:s);drawPieces(side:s);BoardSketch.draw(sketch.marks+(sketchPreview.map{[$0]} ?? []),on:self,side:s);drawLabels(palette,side:s);drawWrongMoveCaption(palette);drawEvaluation(palette)
    }

    /// Draws Stage 0/1 zero-reading visuals: crimson lava heat tiles & laser beams, pulsing check threat beams,
    /// glowing 5-point target stars, 0.4s legal-track flash rings, and hanging-piece guardrail warnings (F-04).
    private func drawZeroReadingOverlays(side s:CGFloat) {
        let pulse=BoardOverlay.breath(at:ProcessInfo.processInfo.systemUptime - breathStart)

        // 1. Translucent crimson lava danger zones.
        for sq in lavaZones where ChessRules.validSquare(sq) {
            let rect=squareRect(sq)
            NSColor(srgbRed:0.95,green:0.16,blue:0.12,alpha:0.24 + 0.08 * pulse).setFill()
            rect.fill()
            let inset=s * 0.08
            let inner=NSBezierPath(roundedRect:rect.insetBy(dx:inset,dy:inset),xRadius:s*0.14,yRadius:s*0.14)
            NSColor(srgbRed:0.90,green:0.12,blue:0.10,alpha:0.55).setStroke()
            inner.lineWidth=max(1.5,s * 0.025)
            inner.stroke()
        }

        // 2. Lava laser rays emanating from enemy pieces.
        for ray in lavaRays where ChessRules.validSquare(ray.from) && ChessRules.validSquare(ray.to) {
            let a=squareRect(ray.from),b=squareRect(ray.to)
            let path=NSBezierPath()
            path.move(to:NSPoint(x:a.midX,y:a.midY))
            path.line(to:NSPoint(x:b.midX,y:b.midY))
            path.lineCapStyle = .round
            path.lineWidth=max(2,s * 0.045)
            NSColor(srgbRed:0.96,green:0.18,blue:0.14,alpha:0.30).setStroke()
            path.stroke()
        }

        // 3. Pulsing check threat rays from checking enemy pieces to the king.
        for ray in checkThreatRays where ChessRules.validSquare(ray.from) && ChessRules.validSquare(ray.to) {
            let a=squareRect(ray.from),b=squareRect(ray.to)
            let path=NSBezierPath()
            path.move(to:NSPoint(x:a.midX,y:a.midY))
            path.line(to:NSPoint(x:b.midX,y:b.midY))
            path.lineCapStyle = .round
            path.lineWidth=max(3,s * 0.065)
            let dash:[CGFloat]=[s * 0.14,s * 0.09]
            path.setLineDash(dash,count:dash.count,phase:0)
            NSColor(srgbRed:0.98,green:0.12,blue:0.10,alpha:0.75 + 0.20 * pulse).setStroke()
            path.stroke()
        }

        // 4. 0.4s bright legal-track flash after an illegal drop (zero text popup!).
        for sq in flashTrackSquares where ChessRules.validSquare(sq) {
            let rect=squareRect(sq)
            NSColor(srgbRed:0.18,green:0.76,blue:0.42,alpha:0.35).setFill()
            let oval=NSBezierPath(ovalIn:rect.insetBy(dx:s*0.22,dy:s*0.22))
            oval.fill()
            NSColor(srgbRed:0.10,green:0.60,blue:0.30,alpha:0.90).setStroke()
            oval.lineWidth=max(2,s * 0.045)
            oval.stroke()
        }

        // 5. Stage 1 hanging-piece guardrail caution ring.
        if let warnSq=guardrailWarningSquare,ChessRules.validSquare(warnSq) {
            let rect=squareRect(warnSq)
            let ring=NSBezierPath(ovalIn:rect.insetBy(dx:s*0.06,dy:s*0.06))
            NSColor(srgbRed:1.0,green:0.36,blue:0.12,alpha:0.22 + 0.15 * pulse).setFill()
            ring.fill()
            NSColor(srgbRed:0.95,green:0.20,blue:0.10,alpha:0.92).setStroke()
            ring.lineWidth=max(3,s * 0.06)
            ring.stroke()
        }

        // 6. Luminous golden 5-pointed target stars.
        for sq in starSquares where ChessRules.validSquare(sq) {
            let rect=squareRect(sq)
            let center=NSPoint(x:rect.midX,y:rect.midY)
            let outerR=s * (0.31 + 0.03 * pulse)
            let innerR=outerR * 0.44
            let haloRect=NSRect(x:center.x - outerR*1.15,y:center.y - outerR*1.15,width:outerR*2.3,height:outerR*2.3)
            NSColor(srgbRed:1.0,green:0.84,blue:0.12,alpha:0.24 + 0.14 * pulse).setFill()
            NSBezierPath(ovalIn:haloRect).fill()

            let star=NSBezierPath()
            for i in 0..<10 {
                let angle = (.pi / 2.0) + Double(i) * (.pi / 5.0)
                let r = (i % 2 == 0) ? outerR : innerR
                let pt=NSPoint(x:center.x + CGFloat(cos(angle)) * r,y:center.y + CGFloat(sin(angle)) * r)
                if i == 0 {star.move(to:pt)} else {star.line(to:pt)}
            }
            star.close()
            NSColor(srgbRed:1.0,green:0.80,blue:0.08,alpha:1.0).setFill()
            star.fill()
            NSColor(srgbRed:0.62,green:0.38,blue:0.0,alpha:0.95).setStroke()
            star.lineWidth=max(1.5,s * 0.03)
            star.stroke()
        }
    }
    private func drawSquares(_ palette:BoardPalette,side s:CGFloat){
        for sq in ChessRules.squares {let rect=squareRect(sq),parity=(Int(sq.utf8.first!-97)+Int(sq.suffix(1))!-1)%2; (parity==0 ? palette.darkSquare:palette.lightSquare).setFill();rect.fill()
            if sq==selected{let danger=highlights.contains{$0.sq==sq && ($0.kind=="check" || $0.kind=="no")};halo(rect,color:danger ? palette.danger:nil)}
            if let h=sq==selected ? nil:highlights.last(where:{$0.sq==sq}) {switch h.kind {
            case "check":
                // Check (B-15): a saturated glow over the king's square, ringed in a dark red that stands out from it.
                let glow=NSGradient(colors:[BoardPalette.check.withAlphaComponent(BoardOverlay.checkGlow),BoardPalette.check.withAlphaComponent(BoardOverlay.checkGlow*0.6)]);glow?.draw(in:rect,relativeCenterPosition:.zero)
                let ring=NSBezierPath(ovalIn:rect.insetBy(dx:s*BoardOverlay.annotationInset,dy:s*BoardOverlay.annotationInset));BoardPalette.checkRing.setStroke();ring.lineWidth=s*BoardOverlay.haloWidth*1.5;ring.stroke()
            case "last":
                // The last move (B-15): a hue tint over both squares; Increase Contrast outlines it too so it stays findable.
                BoardPalette.lastMove.withAlphaComponent(BoardOverlay.lastMoveTint).setFill();rect.fill()
                if shouldIncreaseContrast{palette.ink.setStroke();let outline=NSBezierPath(rect:rect.insetBy(dx:s*BoardOverlay.haloWidth,dy:s*BoardOverlay.haloWidth));outline.lineWidth=s*BoardOverlay.haloWidth;outline.stroke()}
            default:
                let color=h.kind=="no" ? palette.danger:palette.ink
                let path=NSBezierPath(ovalIn:rect.insetBy(dx:s*BoardOverlay.annotationInset,dy:s*BoardOverlay.annotationInset))
                color.withAlphaComponent(BoardOverlay.annotationFill).setFill();path.fill()
                color.withAlphaComponent(shouldIncreaseContrast ? 1:BoardOverlay.haloStrokeHigh).setStroke();path.lineWidth=s*BoardOverlay.haloWidth;path.stroke()
            }}
            if attacked.contains(sq){palette.ink.withAlphaComponent(BoardOverlay.coverageOpacity).setStroke();let p=NSBezierPath(ovalIn:rect.insetBy(dx:s*0.36,dy:s*0.36));p.lineWidth=max(1,s*0.025);p.stroke()}
            // Playable moves are solid; possibilities that a click cannot play are hollow or dashed.
            if destinations.contains(sq),position[sq]==nil{if destinationsPlayable{palette.ink.withAlphaComponent(BoardOverlay.destinationOpacity).setFill();NSBezierPath(ovalIn:rect.insetBy(dx:s*0.44,dy:s*0.44)).fill()}else{palette.ink.withAlphaComponent(BoardOverlay.destinationOpacity).setStroke();let dot=NSBezierPath(ovalIn:rect.insetBy(dx:s*0.42,dy:s*0.42));dot.lineWidth=max(1,s*0.02);dot.stroke()}}
            if destinations.contains(sq),position[sq] != nil {palette.ink.setStroke();let ring=NSBezierPath(ovalIn:rect.insetBy(dx:s*0.07,dy:s*0.07));ring.lineWidth=max(2,s*0.045);if !destinationsPlayable{let dash=BoardOverlay.relationshipDash.map{$0*s};ring.setLineDash(dash,count:dash.count,phase:0)};ring.stroke()}
        }
    }
    private func drawPeekThreats(_ palette:BoardPalette,side s:CGFloat){
        let pulse=(!shouldReduceMotion && overlayTimer != nil) ? BoardOverlay.breath(at:ProcessInfo.processInfo.systemUptime-breathStart):0.5
        let threatAlpha=BoardOverlay.threatGlowLow+(BoardOverlay.threatGlowHigh-BoardOverlay.threatGlowLow)*pulse
        for sq in peekThreats where ChessRules.validSquare(sq) {
            let rect=squareRect(sq)
            BoardPalette.check.withAlphaComponent(threatAlpha).setFill();rect.fill()
            if shouldIncreaseContrast {
                palette.danger.setStroke()
                let outline=NSBezierPath(rect:rect.insetBy(dx:s*0.04,dy:s*0.04))
                outline.lineWidth=max(1.5,s*BoardOverlay.haloWidth);outline.stroke()
            }
        }
        for ray in peekThreatRays where ChessRules.validSquare(ray.from) && ChessRules.validSquare(ray.to) && ray.from != ray.to {
            let a=squareRect(ray.from),b=squareRect(ray.to)
            let path=NSBezierPath();path.move(to:NSPoint(x:a.midX,y:a.midY));path.line(to:NSPoint(x:b.midX,y:b.midY))
            path.lineCapStyle = .round;path.lineWidth=max(1.5,s*BoardOverlay.relationshipWidth)
            let dash:[CGFloat]=[s*0.10,s*0.08];path.setLineDash(dash,count:dash.count,phase:0)
            BoardPalette.check.withAlphaComponent(shouldIncreaseContrast ? 0.85:0.45).setStroke();path.stroke()
        }
    }
    private func drawRelationships(_ palette:BoardPalette,side s:CGFloat){
        // A guard line is a protection connector the lesson draws: solid, since the lesson states the guard outright.
        var seen=Set<String>()
        for line in guards where line.count==2 && ChessRules.validSquare(line[0]) && ChessRules.validSquare(line[1]) && seen.insert(line.joined(separator:":")).inserted {
            connector(from:line[0],to:line[1],color:palette.protection,limited:false,side:s)
        }
        if let mode=relationshipMode {
            let color=mode == .protected ? palette.protection:palette.danger
            for connection in relationshipConnectors {connector(from:connection.source,to:connection.target,color:color,limited:connection.limited,side:s)}
        }
        if let bloom=hoverBloom {
            for sq in bloom.reach where ChessRules.validSquare(sq) {
                let rect=squareRect(sq)
                if position[sq]==nil {
                    palette.ink.withAlphaComponent(shouldIncreaseContrast ? 0.6:0.28).setFill()
                    NSBezierPath(ovalIn:rect.insetBy(dx:s*0.42,dy:s*0.42)).fill()
                } else {
                    palette.danger.withAlphaComponent(shouldIncreaseContrast ? 0.85:0.45).setStroke()
                    let ring=NSBezierPath(ovalIn:rect.insetBy(dx:s*0.09,dy:s*0.09))
                    ring.lineWidth=max(1.5,s*0.03);ring.stroke()
                }
            }
            for defender in bloom.defenders where ChessRules.validSquare(defender) && ChessRules.validSquare(bloom.square) && defender != bloom.square {
                connector(from:defender,to:bloom.square,color:palette.protection,limited:false,side:s)
            }
        }
    }
    /// A curved line from the source square towards the target, with a ring on the source: the piece that acts.
    private func connector(from source:String,to target:String,color:NSColor,limited:Bool,side s:CGFloat){
        let a=squareRect(source),b=squareRect(target),dx=b.midX-a.midX,dy=b.midY-a.midY,length=hypot(dx,dy)
        guard length>0 else{return};let ux=dx/length,uy=dy/length,inset=s*BoardOverlay.relationshipInset,bend=min(length,s*2)*BoardOverlay.relationshipCurve
        let start=NSPoint(x:a.midX+ux*inset,y:a.midY+uy*inset),end=NSPoint(x:b.midX-ux*inset,y:b.midY-uy*inset)
        let curve=NSBezierPath();curve.move(to:start);curve.curve(to:end,controlPoint1:NSPoint(x:start.x+(end.x-start.x)/3-uy*bend,y:start.y+(end.y-start.y)/3+ux*bend),controlPoint2:NSPoint(x:start.x+2*(end.x-start.x)/3-uy*bend,y:start.y+2*(end.y-start.y)/3+ux*bend));curve.lineCapStyle = .round;curve.lineWidth=s*BoardOverlay.relationshipWidth
        if limited{let dash=BoardOverlay.relationshipDash.map{$0*s};curve.setLineDash(dash,count:dash.count,phase:0)}
        color.withAlphaComponent(shouldIncreaseContrast ? 1:BoardOverlay.relationshipOpacity).setStroke();curve.stroke()
        let halo=NSBezierPath(ovalIn:a.insetBy(dx:s*BoardOverlay.annotationInset,dy:s*BoardOverlay.annotationInset));color.withAlphaComponent(BoardOverlay.annotationFill).setFill();halo.fill();halo.lineWidth=s*BoardOverlay.haloWidth;halo.stroke()
    }
    private func drawPeekArrows(_ palette:BoardPalette,side s:CGFloat){
        var seen=Set<String>()
        let joints=BoardArrow.joints(peekArrows,position:position)
        for arrow in peekArrows where arrow.count==2 {
            guard seen.insert(arrow.joined(separator:":")).inserted,let geometry=BoardArrow(from:arrow[0],to:arrow[1],board:self,through:joints.contains(arrow[1])) else{continue}
            let dash=BoardOverlay.arrowDash.map{$0*s}
            geometry.shaft.setLineDash(dash,count:dash.count,phase:0)
            let color=palette.ink.withAlphaComponent(shouldIncreaseContrast ? 0.95:0.65)
            color.setStroke();geometry.shaft.stroke();color.setFill();geometry.head.fill()
        }
    }
    private func drawArrows(_ palette:BoardPalette,side s:CGFloat){
        var seen=Set<String>()
        let joints=BoardArrow.joints(arrows,position:position)
        for arrow in arrows where arrow.count==2 {
            guard seen.insert(arrow.joined(separator:":")).inserted,let geometry=BoardArrow(from:arrow[0],to:arrow[1],board:self,through:joints.contains(arrow[1])) else{continue}
            let dash=BoardOverlay.arrowDash.map{$0*s}
            let phase=arrow==primaryMoveArrow ? BoardOverlay.arrowDashPhase(at:arrowElapsed,side:s):0
            geometry.shaft.setLineDash(dash,count:dash.count,phase:phase)
            let color=palette.ink.withAlphaComponent(shouldIncreaseContrast ? 1:BoardOverlay.arrowOpacity)
            color.setStroke();geometry.shaft.stroke();color.setFill();geometry.head.fill()
        }
    }
    private func drawPieces(side s:CGFloat){
        let progress=animationProgress,ease=CGFloat(BoardOverlay.criticallyDamped(progress))
        // Routes sit beneath the pieces, preserving both silhouettes and endpoint identity.
        for sq in ChessRules.squares {let rect=squareRect(sq)
            if let piece=position[sq],!moves.contains(where:{$0.to==sq}),explicitMotion?.from != sq,bounceState?.toSquare != sq {PieceArtwork.draw(piece,in:rect,alpha:drag?.from==sq ? BoardOverlay.dragOriginOpacity:1)}
            if let piece=captured[sq],progress<1{PieceArtwork.draw(piece,in:rect,alpha:CGFloat(1-progress))}
        }
        for ghost in peekGhostPieces where ChessRules.validSquare(ghost.square) {
            let alpha=ghost.alpha>0 ? min(1,ghost.alpha):BoardOverlay.ghostPieceAlpha
            PieceArtwork.draw(ghost.piece,in:squareRect(ghost.square),alpha:alpha)
        }
        if let b=bounceState {
            let raw=min(1.0,max(0.0,(ProcessInfo.processInfo.systemUptime - b.start) / b.duration))
            let t=BoardOverlay.criticallyDamped(raw)
            let dst=squareRect(b.toSquare)
            let x=b.fromPoint.x + (dst.midX - b.fromPoint.x) * CGFloat(t)
            let y=b.fromPoint.y + (dst.midY - b.fromPoint.y) * CGFloat(t)
            PieceArtwork.draw(b.piece,in:NSRect(x:x - s/2,y:y - s/2,width:s,height:s),alpha:1)
        }
        for m in moves {let a=squareRect(m.from),b=squareRect(m.to);PieceArtwork.draw(m.piece,in:NSRect(x:a.minX+(b.minX-a.minX)*ease,y:a.minY+(b.minY-a.minY)*ease,width:s,height:s))}
        if let m=explicitMotion,let piece=position[m.from]{let a=squareRect(m.from),b=squareRect(m.to),t=shouldReduceMotion ? CGFloat(m.t>=1 ? 1:0):CGFloat(BoardOverlay.criticallyDamped(m.t));PieceArtwork.draw(piece,in:NSRect(x:a.minX+(b.minX-a.minX)*t,y:a.minY+(b.minY-a.minY)*t,width:s,height:s))}
        if let d=drag,let piece=position[d.from]{PieceArtwork.draw(piece,in:NSRect(x:d.point.x-s/2,y:d.point.y-s/2,width:s,height:s))}
    }
    /// Coordinates grow with the squares, from the minimum size up to what fits neatly inside an edge square.
    static func coordinateFontSize(side s:CGFloat)->CGFloat {min(Metrics.boardMargin-6,max(Metrics.coordinateSize,(s*0.15).rounded()))}
    /// Theme-aware coordinate ink: chooses the palette ink or light piece white with stronger contrast on the square.
    static func coordinateColor(forLightSquare:Bool,palette:BoardPalette)->NSColor {
        let square=forLightSquare ? palette.lightSquare:palette.darkSquare
        func luminance(_ color:NSColor)->Double {
            let c=color.usingColorSpace(.sRGB) ?? color
            func linear(_ x:CGFloat)->Double {let v=Double(x);return v<=0.04045 ? v/12.92:pow((v+0.055)/1.055,2.4)}
            return 0.2126*linear(c.redComponent)+0.7152*linear(c.greenComponent)+0.0722*linear(c.blueComponent)
        }
        func contrast(_ a:NSColor,_ b:NSColor)->Double {let x=luminance(a),y=luminance(b);return (max(x,y)+0.05)/(min(x,y)+0.05)}
        return contrast(palette.ink,square)>=contrast(BoardPalette.lightPiece,square) ? palette.ink:BoardPalette.lightPiece
    }
    /// Coordinates inside edge squares: lowercase files in the bottom-right corner of bottom-edge squares and ranks in
    /// the top-left corner of left-edge squares, in the order the board is shown.
    static func coordinateLabels(board r:NSRect,blackAtBottom:Bool,margin:CGFloat=0,size:(String)->NSSize)->[(text:String,origin:NSPoint)] {
        let s=r.width/8;guard s>0 else{return []}
        let inset=max(2,(s*0.07).rounded())
        let files=(0..<8).map{i->(text:String,origin:NSPoint) in let text=String(UnicodeScalar(97+(blackAtBottom ? 7-i:i))!),m=size(text);return (text,NSPoint(x:r.minX+CGFloat(i+1)*s-inset-m.width,y:r.minY+inset))}
        let ranks=(0..<8).map{i->(text:String,origin:NSPoint) in let text=String(blackAtBottom ? 8-i:i+1),m=size(text);return (text,NSPoint(x:r.minX+inset,y:r.minY+CGFloat(i+1)*s-inset-m.height))}
        return files+ranks
    }
    /// Places the wrong-move Studio pill adjacent to `squareRect` and clamped inside `boardRect`.
    static func wrongMovePillRect(for squareRect:NSRect,in boardRect:NSRect,textSize:NSSize)->NSRect {
        let padX:CGFloat=8,padY:CGFloat=4,margin:CGFloat=4
        let width=min(max(24,boardRect.width-margin*2),textSize.width+padX*2)
        let height=textSize.height+padY*2
        let x=min(max(boardRect.minX+margin,squareRect.midX-width/2),boardRect.maxX-margin-width)
        let aboveY=squareRect.maxY+margin
        let belowY=squareRect.minY-margin-height
        let y:CGFloat
        if aboveY+height<=boardRect.maxY-margin {y=aboveY}
        else if belowY>=boardRect.minY+margin {y=belowY}
        else {y=min(max(boardRect.minY+margin,squareRect.midY-height/2),boardRect.maxY-margin-height)}
        return NSRect(x:x,y:y,width:width,height:height)
    }
    /// The evaluation bar's White and Black parts beside the board: White's grows from the side White plays from.
    static func evaluationBar(board r:NSRect,share:Double,blackAtBottom:Bool)->(white:NSRect,black:NSRect) {
        let bar=NSRect(x:r.maxX+Metrics.boardMargin*0.2,y:r.minY,width:Metrics.boardMargin*0.3,height:r.height),white=bar.height*CGFloat(max(0,min(1,share)))
        return blackAtBottom ? (NSRect(x:bar.minX,y:bar.maxY-white,width:bar.width,height:white),NSRect(x:bar.minX,y:bar.minY,width:bar.width,height:bar.height-white)):(NSRect(x:bar.minX,y:bar.minY,width:bar.width,height:white),NSRect(x:bar.minX,y:bar.minY+white,width:bar.width,height:bar.height-white))
    }
    private func drawEvaluation(_ palette:BoardPalette){
        guard let share=evaluation else{return};let parts=Self.evaluationBar(board:boardRect,share:share,blackAtBottom:blackAtBottom)
        BoardPalette.lightPiece.setFill();parts.white.fill();BoardPalette.darkPiece.setFill();parts.black.fill()
        palette.ink.withAlphaComponent(shouldIncreaseContrast ? 1:0.4).setStroke();let frame=NSBezierPath(rect:parts.white.union(parts.black));frame.lineWidth=1;frame.stroke()
    }
    private func drawLabels(_ palette:BoardPalette,side s:CGFloat){
        let font=NSFont.systemFont(ofSize:Self.coordinateFontSize(side:s),weight:.medium)
        let labels=Self.coordinateLabels(board:boardRect,blackAtBottom:blackAtBottom,size:{($0 as NSString).size(withAttributes:[.font:font])})
        for (index,label) in labels.enumerated() {
            let isFile=index<8,pos=isFile ? index:index-8
            let file=isFile ? (blackAtBottom ? 7-pos:pos):(blackAtBottom ? 7:0)
            let rank=isFile ? (blackAtBottom ? 7:0):(blackAtBottom ? 7-pos:pos)
            let color=Self.coordinateColor(forLightSquare:(file+rank)%2 != 0,palette:palette)
            (label.text as NSString).draw(at:label.origin,withAttributes:[.font:font,.foregroundColor:color])
        }
        for (i,sq) in counts.enumerated(){let rect=squareRect(sq),label=String(i+1) as NSString;label.draw(at:NSPoint(x:rect.minX+s*0.08,y:rect.maxY-s*0.25),withAttributes:[.font:NSFont.systemFont(ofSize:s*0.16,weight:.bold),.foregroundColor:palette.ink])}
    }
    private func drawWrongMoveCaption(_ palette:BoardPalette){
        guard let caption=wrongMoveCaption,ChessRules.validSquare(caption.square) else{return}
        let trimmed=caption.text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !trimmed.isEmpty else{return}
        let font=styledFont(.caption1,.medium)
        let style=NSMutableParagraphStyle();style.lineBreakMode = .byTruncatingTail;style.alignment = .center
        let dark=effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua
        let textColor=dark ? NSColor.white:palette.ink
        let attrs:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:textColor,.paragraphStyle:style]
        let measured=(trimmed as NSString).size(withAttributes:attrs)
        let pillRect=Self.wrongMovePillRect(for:squareRect(caption.square),in:boardRect,textSize:measured)
        let pill=NSBezierPath(roundedRect:pillRect,xRadius:pillRect.height/2,yRadius:pillRect.height/2)
        (dark ? NSColor(srgbRed:0.14,green:0.15,blue:0.18,alpha:0.94):NSColor(srgbRed:0.98,green:0.97,blue:0.95,alpha:0.96)).setFill()
        pill.fill()
        palette.danger.withAlphaComponent(shouldIncreaseContrast ? 1.0:0.72).setStroke()
        pill.lineWidth=shouldIncreaseContrast ? 1.5:1.0
        pill.stroke()
        let textRect=NSRect(x:pillRect.minX+8,y:pillRect.minY+4,width:max(0,pillRect.width-16),height:max(0,pillRect.height-8))
        (trimmed as NSString).draw(in:textRect,withAttributes:attrs)
    }
}
