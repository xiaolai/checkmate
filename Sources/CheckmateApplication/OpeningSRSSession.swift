import CheckmateAssets
import CheckmateDomain
import CheckmateRules
import CheckmateSupport
import Combine
import Foundation

/// Stage 4 Compact Personal Opening Repertoire SRS (F-20, G-TRUTH-07).
/// Builds a focused White-1 / Black-2 repertoire over Checkmate's bundled Lichess CC0 `OpeningBook`,
/// supports PGN line import, reviews lines with FSRS-5, and provides Stockfish evaluation + principle hints on deviations.
@MainActor public final class OpeningSRSSession:ObservableObject {
    public struct DeviationFeedback:Equatable,Sendable {
        public let playedSan:String
        public let expectedSan:String
        public let evalCentipawns:Int?
        public let principleHint:String
    }

    private let store:LearnerStore?
    private let engine:EngineService?
    private let fairness:FairnessPolicy
    private let book:OpeningBook?
    private var profileId:String

    @Published public private(set) var nodes:[OpeningRepertoireNode]=[]
    @Published public private(set) var activeNode:OpeningRepertoireNode?
    @Published public private(set) var board:Position=[:]
    @Published public private(set) var currentFEN:String=""
    @Published public private(set) var openingLabel:String=""
    @Published public private(set) var deviation:DeviationFeedback?
    @Published public private(set) var solved:Bool=false
    /// The last failure the learner should know about (the repertoire or the opening names not loaded); nil when none.
    @Published public private(set) var lastError:String?

    private var rules:ChessRules?

    public init(store:LearnerStore?,engine:EngineService?,fairness:FairnessPolicy,profileId:String=LearnerProfile.defaultAdultID) {
        self.store=store
        self.engine=engine
        self.fairness=fairness
        self.profileId=profileId
        var bookFailure:String?
        do {
            self.book=try OpeningBook.bundled()
        } catch {
            NativeLog.course.error("Opening book failed to load: \(String(describing:error))")
            self.book=nil
            bookFailure=userFacingMessage(error,fallback:String(localized:"Opening names could not be loaded. Your repertoire still works without them.",bundle:.checkmate))
        }
        refreshNodes()
        if let bookFailure {lastError=bookFailure}
    }

    public func clearError() {lastError=nil}

    public var currentTurn:String {rules?.turn ?? activeNode?.side ?? "w"}

    public func legalDestinations(from square:String)->[String] {
        guard !solved,let rules else {return []}
        return Array(Set(rules.moves(square).map(\.to))).sorted()
    }

    public func requiresPromotion(from:String,to:String)->Bool {
        guard !solved,let rules else {return false}
        return rules.moves(from).contains {$0.to == to && $0.promotion != nil}
    }

    public func setProfile(id:String) {
        profileId=id
        refreshNodes()
    }

    public func refreshNodes() {
        guard let store else {nodes=[];return}
        do {
            nodes=try store.openingNodes(profileId:profileId)
        } catch {
            NativeLog.storage.error("Opening repertoire failed to load: \(String(describing:error))")
            nodes=[]
            lastError=userFacingMessage(error,fallback:String(localized:"Your opening repertoire could not be loaded.",bundle:.checkmate))
        }
    }

    /// Seeds a crisp starter repertoire (1 White Italian line + 2 Black responses vs 1.e4 & 1.d4) if empty.
    public func seedStarterRepertoireIfEmpty()throws {
        guard nodes.isEmpty else {return}
        _ = try importPGNLine(repertoireName:String(localized:"Italian Game (White)",bundle:.checkmate),side:"w",pgn:"1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 4. c3 Nf6 5. d4 exd4 6. cxd4 Bb4+") // not localized: PGN movetext
        _ = try importPGNLine(repertoireName:String(localized:"Caro-Kann (Black)",bundle:.checkmate),side:"b",pgn:"1. e4 c6 2. d4 d5 3. Nc3 dxe4 4. Nxe4 Bf5") // not localized: PGN movetext
        _ = try importPGNLine(repertoireName:String(localized:"Queen's Gambit Declined (Black)",bundle:.checkmate),side:"b",pgn:"1. d4 d5 2. c4 e6 3. Nc3 Nf6 4. Bg5 Be7") // not localized: PGN movetext
    }

    /// Imports a PGN line into the learner's repertoire tree, validating every move legally via `ChessRules`
    /// and matching ECO / opening names from bundled `OpeningBook` (`openings.tsv`, G-TRUTH-07).
    @discardableResult
    public func importPGNLine(repertoireName:String,side:String,pgn:String)throws -> [OpeningRepertoireNode] {
        let documents=try PGNImporter.parse(Data(pgn.utf8))
        guard let doc=documents.first,!doc.mainline.isEmpty else {
            throw CheckmateError.invalid(String(localized:"The opening PGN contains no playable moves.",bundle:.checkmate))
        }
        let r=try ChessRules()
        var created:[OpeningRepertoireNode]=[]
        var parentId:String?=nil
        var uciPrefix:[String]=[]

        for nodeID in doc.mainline {
            guard doc.nodes.indices.contains(nodeID),let uci=doc.nodes[nodeID].uci else {continue}
            let fenBefore=try r.currentFEN()
            let played=try r.move(uci:uci)
            let fenAfter=try r.currentFEN()
            uciPrefix.append(played.uci)
            let matched=book?.name(fen:fenAfter)
            let isLearnersTurn = (played.color == side)
            let nodeId="\(profileId):\(repertoireName):\(uciPrefix.joined(separator:"-"))"
            let node=OpeningRepertoireNode(
                id:nodeId,
                profileId:profileId,
                repertoireName:repertoireName,
                side:side,
                parentId:parentId,
                fen:fenBefore,
                moveUci:played.uci,
                moveSan:played.san,
                eco:matched?.eco,
                openingName:matched?.name,
                note:isLearnersTurn ? String(localized:"Develop actively and fight for the center.",bundle:.checkmate) : "",
                isMainline:true
            )
            try store?.saveOpeningNode(node)
            if isLearnersTurn,let store {
                let cardId=FSRSCard.cardID(sourceType:.openingNode,sourceRef:node.id)
                if try store.fsrsCard(profileId:profileId,cardId:cardId) == nil {
                    let card=FSRSCard(id:cardId,profileId:profileId,sourceType:.openingNode,sourceRef:node.id,dueAt:Date())
                    try store.saveFSRSCard(card)
                }
            }
            created.append(node)
            parentId=node.id
        }
        refreshNodes()
        return created
    }

    /// Loads one opening SRS decision node onto the board for spaced-repetition testing.
    public func drill(node:OpeningRepertoireNode)throws {
        activeNode=node
        rules=try ChessRules(fen:node.fen)
        board=rules?.board ?? [:]
        currentFEN=rules?.fen ?? node.fen
        openingLabel=[node.eco,node.openingName].compactMap {$0}.joined(separator:" · ")
        deviation=nil
        solved=false
    }

    /// Grades the learner's move against the repertoire node, updating FSRS-5 and evaluating any deviation via Stockfish.
    @discardableResult
    public func submitMove(uci:String)async throws -> Bool {
        guard let node=activeNode,let rules else {return false}
        let played=try rules.move(uci:uci)
        let cardId=FSRSCard.cardID(sourceType:.openingNode,sourceRef:node.id)
        let now=Date()

        if played.uci == node.moveUci {
            board=rules.board
            currentFEN=rules.fen
            solved=true
            deviation=nil
            if let store {
                let existing=try store.fsrsCard(profileId:profileId,cardId:cardId)
                    ?? FSRSCard(id:cardId,profileId:profileId,sourceType:.openingNode,sourceRef:node.id,dueAt:now)
                try store.saveFSRSCard(FSRSScheduler.review(existing,rating:.good,at:now))
            }
            return true
        }

        // Deviation from personal repertoire: evaluate with Stockfish 19 and give short principle guidance.
        var evalCP:Int?=nil
        if let engine {
            try fairness.requireEngineHelp()
            let res=try await engine.analyzeHistory(startFEN:rules.fen,moves:[],profile:.skill(20),limit:.nodes(25_000),multiPv:1,searchMoves:[])
            if let score=res.lines.first?.score,score.kind == "cp" {
                evalCP=score.value * (node.side == "w" ? 1 : -1)
            }
        }
        try rules.undo()
        board=rules.board
        currentFEN=rules.fen

        let hint:String
        if let cp=evalCP,cp < -120 {
            hint=String(localized:"That loses tempo or concedes central control. Stick to your repertoire plan.",bundle:.checkmate)
        } else {
            hint=String(localized:"Playable move, though your repertoire recommends \(node.moveSan) here.",bundle:.checkmate)
        }
        deviation=DeviationFeedback(playedSan:played.san,expectedSan:node.moveSan,evalCentipawns:evalCP,principleHint:hint)

        if let store {
            let existing=try store.fsrsCard(profileId:profileId,cardId:cardId)
                ?? FSRSCard(id:cardId,profileId:profileId,sourceType:.openingNode,sourceRef:node.id,dueAt:now)
            try store.saveFSRSCard(FSRSScheduler.review(existing,rating:.again,at:now))
        }
        return false
    }
}
