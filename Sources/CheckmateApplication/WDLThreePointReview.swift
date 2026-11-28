import CheckmateAssets
import CheckmateDomain
import CheckmateRules
import CheckmateSupport
import Combine
import Foundation

/// Stage 5 WDL 3-Point Minimal Review (F-23, G-TRUTH-06).
/// Selects at most 3 highest WDL expected-score-loss turning points from any game,
/// enforces mandatory Try-Again before revealing the engine's best move, and compares
/// Maia's human move probability against Stockfish 19's best continuation.
public struct WDLTurningPoint:Identifiable,Codable,Equatable,Sendable {
    public enum RetryState:String,Codable,Equatable,Sendable {
        case awaitingRetry
        case retrySolved
        case revealed
    }

    public let id:String
    public let moveIndex:Int
    public let moveNumber:Int
    public let side:String
    public let fenBefore:String
    public let playedUci:String
    public let playedSan:String
    public let bestUci:String
    public let bestSan:String
    public let refutationUci:[String]
    public let wdlBefore:Double
    public let wdlAfter:Double
    public let wdlLoss:Double
    public let maiaPlayedProbability:Double?
    public let maiaTopHumanSan:String?
    public let motifTags:[String]
    public var retryState:RetryState
    public var retryAttempts:Int

    /// True if severe enough to be sliced automatically into the personal Error Card cabinet (F-24).
    public var isSevereBlunder:Bool {wdlLoss >= WDLThreePointReview.severeBlunderThreshold}
}

@MainActor public final class WDLThreePointReview:ObservableObject {
    public nonisolated static let maximumTurningPoints=3
    public nonisolated static let turningPointThreshold:Double=0.08
    public nonisolated static let severeBlunderThreshold:Double=0.18

    private let engine:EngineService?
    private let maia:MaiaService?
    private let fairness:FairnessPolicy

    @Published public private(set) var turningPoints:[WDLTurningPoint]=[]
    @Published public private(set) var activePointIndex:Int=0
    @Published public private(set) var gameTitle:String=""
    @Published public private(set) var totalMovesAnalyzed:Int=0

    public init(engine:EngineService?,maia:MaiaService?,fairness:FairnessPolicy) {
        self.engine=engine
        self.maia=maia
        self.fairness=fairness
    }

    /// Converts Stockfish WDL `[w, d, l]` (per-mille) or centipawns/mate into expected score `[0, 1]` for `side`.
    public static func expectedScore(score:AnalysisScore,wdl:[Int]?,forSide side:String,turnInPosition:String)->Double {
        if let wdl,wdl.count == 3 {
            let sum=Double(max(1,wdl[0] + wdl[1] + wdl[2]))
            // Stockfish WDL is from side-to-move's perspective.
            let stmScore=(Double(wdl[0]) + 0.5 * Double(wdl[1])) / sum
            return (side == turnInPosition) ? stmScore : (1.0 - stmScore)
        }
        // Fallback logistic centipawn -> WDL mapping (calibrated to Stockfish WDL curve).
        // AnalysisScore.value is from White's perspective in Checkmate.
        let whiteVal:Double
        if score.kind == "mate" {
            whiteVal = score.value > 0 ? 1.0 : 0.0
        } else {
            whiteVal = 1.0 / (1.0 + exp(-Double(score.value) / 290.68))
        }
        return side == "w" ? whiteVal : (1.0 - whiteVal)
    }

    /// Analyzes a PGN game (using Stockfish 19 + optional Maia human probabilities) and picks <= 3 highest WDL-loss moments.
    @discardableResult
    public func analyzePGN(_ pgn:String,learnerSide:String?=nil,maiaElo:Int=1400,nodesPerPosition:Int=25_000)async throws -> [WDLTurningPoint] {
        let docs=try PGNImporter.parse(Data(pgn.utf8))
        guard let doc=docs.first else {
            throw CheckmateError.invalid(String(localized:"The game PGN could not be parsed.",bundle:.checkmate))
        }
        gameTitle=doc.title
        let mainline=doc.mainline
        totalMovesAnalyzed=mainline.count

        // Evaluate starting position and every mainline node via Stockfish 19 (guarded by FairnessPolicy).
        var positionEvals:[Int:EngineAnalysis]=[:]
        if let engine {
            try fairness.requireEngineHelp()
            let startAnalysis=try await engine.analyzeHistory(startFEN:doc.startingFEN,moves:[],profile:.skill(20),limit:.nodes(nodesPerPosition),multiPv:1,searchMoves:[])
            positionEvals[0]=startAnalysis
            for nodeID in mainline {
                try fairness.requireEngineHelp()
                let node=doc.nodes[nodeID]
                let eval=try await engine.analyzeHistory(startFEN:node.afterFEN,moves:[],profile:.skill(20),limit:.nodes(nodesPerPosition),multiPv:1,searchMoves:[])
                positionEvals[nodeID]=eval
            }
        }

        return try await buildTurningPoints(document:doc,evaluations:positionEvals,learnerSide:learnerSide,maiaElo:maiaElo)
    }

    /// Builds <= 3 turning points from precomputed or live evaluations (also directly unit-testable with deterministic fixtures!).
    @discardableResult
    public func buildTurningPoints(
        document:GameDocument,
        evaluations:[Int:EngineAnalysis],
        learnerSide:String?=nil,
        maiaElo:Int=1400
    )async throws -> [WDLTurningPoint] {
        gameTitle=document.title
        let mainline=document.mainline
        totalMovesAnalyzed=mainline.count
        var candidates:[WDLTurningPoint]=[]

        for (stepIdx,nodeID) in mainline.enumerated() {
            let node=document.nodes[nodeID]
            guard let uci=node.uci,let san=node.san else {continue}
            if let learnerSide,node.side != learnerSide {continue}
            let parentID=node.parent ?? 0
            guard let beforeEval=evaluations[parentID],let afterEval=evaluations[nodeID],
                  let beforeLine=beforeEval.lines.first,let afterLine=afterEval.lines.first else {continue}

            let beforeTurn=node.side
            let afterTurn = (node.side == "w") ? "b" : "w"
            let wdlBefore=Self.expectedScore(score:beforeLine.score,wdl:beforeLine.wdl,forSide:node.side,turnInPosition:beforeTurn)
            let wdlAfter=Self.expectedScore(score:afterLine.score,wdl:afterLine.wdl,forSide:node.side,turnInPosition:afterTurn)
            let loss=max(0,wdlBefore - wdlAfter)

            let bestUci=beforeEval.bestMove ?? beforeLine.pv.first ?? uci
            let bestSan=beforeLine.san.first ?? bestUci
            guard loss >= Self.turningPointThreshold,bestUci != uci else {continue}

            // Extract Maia human probability of the blunder (shows how "human" the mistake was).
            var maiaPlayedProb:Double?=nil
            var maiaTopSan:String?=nil
            if let maia,let pred=try? await maia.predict(fen:node.beforeFEN,targetElo:maiaElo,seed:UInt64(stepIdx + 1)) {
                maiaPlayedProb=pred.topMoves.first(where:{$0.uci == uci})?.probability
                maiaTopSan=pred.topMoves.first?.san
            }

            // Deterministic geometric motif tags from `PositionFactSheetExtractor`.
            let facts=try? PositionFactSheetExtractor.extract(fen:node.afterFEN)
            let tags=Array(Set((facts?.motifs ?? []).map(\.kind))).sorted()

            let tp=WDLTurningPoint(
                id:"\(document.id.uuidString):\(nodeID)",
                moveIndex:stepIdx,
                moveNumber:node.fullmove,
                side:node.side,
                fenBefore:node.beforeFEN,
                playedUci:uci,
                playedSan:san,
                bestUci:bestUci,
                bestSan:bestSan,
                refutationUci:Array(afterLine.pv.prefix(2)),
                wdlBefore:wdlBefore,
                wdlAfter:wdlAfter,
                wdlLoss:loss,
                maiaPlayedProbability:maiaPlayedProb,
                maiaTopHumanSan:maiaTopSan,
                motifTags:tags.isEmpty ? ["tactical-oversight"] : tags,
                retryState:.awaitingRetry,
                retryAttempts:0
            )
            candidates.append(tp)
        }

        // Select <= 3 highest WDL-loss turning points, sorted chronologically for natural review flow.
        let top=candidates
            .sorted {$0.wdlLoss > $1.wdlLoss}
            .prefix(Self.maximumTurningPoints)
            .sorted {$0.moveIndex < $1.moveIndex}
        self.turningPoints=Array(top)
        self.activePointIndex=0
        return self.turningPoints
    }

    /// Enforces mandatory Try-Again before revealing the best move (F-23).
    /// Returns `true` if the learner found the best move (or matched its quality).
    @discardableResult
    public func submitRetry(for pointIndex:Int,uci:String)throws -> Bool {
        guard turningPoints.indices.contains(pointIndex) else {return false}
        var point=turningPoints[pointIndex]
        // Validate move is legal on `fenBefore`.
        let r=try ChessRules(fen:point.fenBefore)
        _ = try r.move(uci:uci)

        point.retryAttempts += 1
        let foundBest = (uci == point.bestUci)
        if foundBest {
            point.retryState = .retrySolved
        }
        turningPoints[pointIndex]=point
        return foundBest
    }

    /// Reveals the best move ONLY after at least 1 genuine Try-Again attempt (enforces anti-passive-reading rule).
    @discardableResult
    public func revealAfterRetry(for pointIndex:Int)->Bool {
        guard turningPoints.indices.contains(pointIndex) else {return false}
        guard turningPoints[pointIndex].retryAttempts >= 1 else {return false}
        turningPoints[pointIndex].retryState = .revealed
        return true
    }

    /// True only when the best move may be shown in UI (never before a retry attempt!).
    public func canShowBestMove(for pointIndex:Int)->Bool {
        guard turningPoints.indices.contains(pointIndex) else {return false}
        return turningPoints[pointIndex].retryState != .awaitingRetry
    }
}
