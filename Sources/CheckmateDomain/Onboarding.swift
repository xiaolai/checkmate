import CheckmateAssets
import Foundation

/// The first-run welcome (L-20): where to start, then a first move made on a real board. It is shown once, to a learner
/// with no saved progress, and never to an automation or test run unless that run asks for it. The voice coach is not
/// part of it: it is offered after the learner's first lesson is complete, when it can help.
public enum Onboarding {
    public enum Step:Int,CaseIterable {
        case placement,firstMove,postLessonVoiceOffer
        /// The welcome's steps in order. The voice offer stands alone: it is reached only after a lesson is complete.
        public static let firstRun:[Step]=[.placement,.firstMove]
        public var next:Step? {Self.firstRun.firstIndex(of:self).flatMap{$0+1<Self.firstRun.count ? Self.firstRun[$0+1]:nil}}
        public var previous:Step? {Self.firstRun.firstIndex(of:self).flatMap{$0>0 ? Self.firstRun[$0-1]:nil}}
    }
    /// Where a learner starts: each choice is the first lesson of a part of the course.
    public enum Placement:String,CaseIterable {
        case new,knowsMoves,knowsRules
        public var title:String {switch self {case .new:String(localized:"I’m new to chess",bundle:.checkmate);case .knowsMoves:String(localized:"I know how the pieces move",bundle:.checkmate);case .knowsRules:String(localized:"I know the rules and want to learn openings and tactics",bundle:.checkmate)}}
        var lesson:String {switch self {case .new:"intro";case .knowsMoves:"safe-squares";case .knowsRules:"opening"}}
    }
    public static func shows(firstRun:Bool,silent:Bool,requested:Bool)->Bool {requested || (firstRun && !silent)}
    /// The placement's lesson in `library`; nil when the course has no such lesson.
    public static func lessonIndex(_ placement:Placement,in library:CourseLibrary)->Int? {library.lessons.firstIndex{$0.id==placement.lesson}}
    /// Whether to offer the voice coach now: once, right after the learner's first lesson is complete, and only when it
    /// would help (it is not already on or connecting) and may run (never in a silent automation or test run).
    public static func offersVoice(completedLessons:Int,voiceActive:Bool,silent:Bool)->Bool {completedLessons==1 && !voiceActive && !silent}

    /// The welcome's first move: White's opening move from the starting position, made by clicking a piece and then a
    /// square, or by dragging the piece there. One move is enough; `reset()` sets the board up again.
    public struct FirstMove:Equatable,Sendable {
        public static let files=["a","b","c","d","e","f","g","h"]
        /// The starting position, "wp"-style by square.
        public static let startingPieces:[String:String]={
            var pieces:[String:String]=[:]
            for (index,file) in files.enumerated() {
                let back=["r","n","b","q","k","b","n","r"][index]
                pieces[file+"1"]="w"+back;pieces[file+"2"]="wp";pieces[file+"7"]="bp";pieces[file+"8"]="b"+back
            }
            return pieces
        }()
        public enum Outcome:Equatable,Sendable {case selected,deselected,moved,rejected}
        public private(set) var pieces:[String:String]=Self.startingPieces
        /// The square whose piece is picked up by a click, waiting for its destination.
        public private(set) var selected:String?
        /// The move made, "e2e4"-style; nil until the learner moves.
        public private(set) var made:String?
        public init(){}
        public var moved:Bool {made != nil}
        /// Where the piece on `square` may go as White's first move: a pawn one or two squares ahead, a knight's jump.
        public func targets(from square:String)->[String] {
            guard made == nil,let piece=pieces[square],piece.hasPrefix("w"),let file=square.first,let rank=square.last?.wholeNumberValue,let column=Self.files.firstIndex(of:String(file)) else{return []}
            switch piece {
            case "wp" where rank==2:return [String(file)+"3",String(file)+"4"]
            case "wn" where rank==1:return [column-1,column+1].filter{Self.files.indices.contains($0)}.map{Self.files[$0]+"3"}
            default:return []
            }
        }
        /// A click: picks up a piece that can move, puts it down on a square it can reach, or lets it go.
        @discardableResult public mutating func tap(_ square:String)->Outcome {
            if let from=selected {
                if from == square {selected=nil;return .deselected}
                if targets(from:from).contains(square) {return move(from,square)}
                if !targets(from:square).isEmpty {selected=square;return .selected}
                selected=nil;return .rejected
            }
            guard !targets(from:square).isEmpty else{return .rejected}
            selected=square;return .selected
        }
        /// A drag from one square to another; dropping a piece back where it started picks it up, like a click.
        @discardableResult public mutating func drop(from:String,to:String)->Outcome {
            if from == to {selected=nil;return tap(from)}
            guard targets(from:from).contains(to) else{selected=nil;return .rejected}
            return move(from,to)
        }
        public mutating func reset() {self=FirstMove()}
        private mutating func move(_ from:String,_ to:String)->Outcome {
            pieces[to]=pieces.removeValue(forKey:from);selected=nil;made=from+to;return .moved
        }
    }
}
