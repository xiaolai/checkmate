import CheckmateAssets
import CheckmateDomain
import CheckmateRules
import Combine
import Foundation

@MainActor public final class PeekController: ObservableObject {
    @Published public private(set) var snapshot = PeekSnapshot(baseFEN: "")
    @Published public private(set) var telemetry = PeekTelemetry()

    private let fairness: FairnessPolicy
    private var search: Task<Void, Never>?
    private var awaitingAttempt = false

    public init(fairness: FairnessPolicy) {
        self.fairness = fairness
        fairness.participation.observe { [weak self] role in
            if role != nil { self?.leavePosition() }
        }
    }

    deinit { search?.cancel() }

    /// The FEN is captured verbatim. Only the temporary rules board used for the ghost moves advances.
    public func beginPeek(fen: String, learnerSide: String, authoredLine: [String]? = nil,
                          engine: EngineService? = nil) throws {
        try fairness.requireEngineHelp()
        guard !snapshot.isActive else { return } // Ignore repeated key-down events during a hold.
        guard ["w", "b"].contains(learnerSide), let board = TrainingMaterial.board(fen: fen) else {
            throw CheckmateError.invalid("That board position could not be read.") // not localized: internal validation error
        }
        let threats = PositionFactSheetExtractor.peekThreats(board: board, learnerSide: learnerSide)
        snapshot = PeekSnapshot(baseFEN: fen, threats: threats, summarySentence: Self.explanation(threats), isActive: true)
        telemetry.recordPeek()
        awaitingAttempt = true
        guard authoredLine != nil || engine != nil else { return }

        search = Task { [weak self, fairness] in
            do {
                try Task.checkCancellation()
                let rules = try ChessRules(fen: fen)
                var steps = [PeekGhostStep]()
                if let authoredLine {
                    steps = try Self.replay(authoredLine.prefix(3), on: rules)
                } else if let engine {
                    // Some engines return only their best move. Ask for its reply on the disposable board.
                    while steps.count < 2 && !rules.over {
                        let position = try rules.currentFEN()
                        try fairness.requireEngineHelp()
                        let result = try await engine.analyze(fen: position, skill: 20, budget: 250, multiPv: 1)
                        try fairness.requireEngineHelp()
                        try Task.checkCancellation()
                        var moves = result.lines.first?.pv ?? []
                        if moves.isEmpty, let best = result.bestMove { moves = [best] }
                        guard !moves.isEmpty else { break }
                        steps += try Self.replay(moves.prefix(3 - steps.count), on: rules)
                    }
                }
                guard let self, let first = steps.first else { return }
                let summary = String(localized: "Try moving from \(first.from) to \(first.to).", bundle: .checkmate)
                self.snapshot = PeekSnapshot(baseFEN: fen, threats: threats, ghostLine: steps,
                                             summarySentence: summary, isActive: true)
            } catch {
                // A refused, canceled, or unavailable line adds nothing to the board.
            }
        }
    }

    private static func replay(_ moves: ArraySlice<String>, on rules: ChessRules) throws -> [PeekGhostStep] {
        try moves.map { token in
            let move = try ChessRules.validUCI(token) ? rules.move(uci: token) : rules.move(san: token)
            return PeekGhostStep(piece: move.piece, from: move.from, to: move.to, san: move.san)
        }
    }

    public func endPeek() {
        search?.cancel()
        search = nil
        if snapshot.isActive { snapshot = PeekSnapshot(baseFEN: snapshot.baseFEN) }
    }

    /// Only the first graded attempt after a hold consumes it, even when the learner peeked twice.
    public func recordAttempt(solved: Bool) {
        guard awaitingAttempt else { return }
        awaitingAttempt = false
        telemetry.recordAttempt(solved: solved)
    }

    /// Activity and game replacements also discard attribution for an ungraded attempt.
    func leavePosition() {
        endPeek()
        awaitingAttempt = false
    }

    public func doubleTapExplanation() -> String {
        Self.explanation(snapshot.threats)
    }

    private static func explanation(_ threats: [PeekThreat]) -> String {
        if let check = threats.first(where: { $0.severity == .check }) {
            return String(localized: "Your king is in check from \(check.attackerSquare).", bundle: .checkmate)
        }
        if let hanging = threats.first(where: { $0.severity == .hanging }) {
            return String(localized: "Your piece on \(hanging.targetSquare) is attacked and undefended.", bundle: .checkmate)
        }
        if let threat = threats.first {
            return String(localized: "The piece on \(threat.attackerSquare) attacks \(threat.targetSquare).", bundle: .checkmate)
        }
        return String(localized: "Look for threats before choosing your move.", bundle: .checkmate)
    }
}

private extension PositionFactSheetExtractor {
    /// The same geometric attacks and undefended-piece criterion as the full fact sheet.
    /// Each piece contributes its attacks once. No runtime, legal-move enumeration, or motif search on key-down.
    static func peekThreats(board: Position, learnerSide: String) -> [PeekThreat] {
        var defended = Set<String>()
        var attackers = [String: [String]]()
        for (from, piece) in board {
            let targets = TrainingGeometry.attacks(from: from, board: board)
            if piece.hasPrefix(learnerSide) {
                defended.formUnion(targets)
            } else {
                for to in targets where board[to]?.hasPrefix(learnerSide) == true {
                    attackers[to, default: []].append(from)
                }
            }
        }
        return attackers.keys.sorted().flatMap { to -> [PeekThreat] in
            let severity: PeekThreat.Severity = board[to]?.last == "k" ? .check :
                (defended.contains(to) ? .tactical : .hanging)
            return (attackers[to] ?? []).sorted().map { PeekThreat(attackerSquare: $0, targetSquare: to, severity: severity) }
        }
    }
}
