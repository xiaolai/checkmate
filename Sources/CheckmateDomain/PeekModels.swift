public struct PeekThreat: Codable, Equatable, Sendable {
    public enum Severity: String, Codable, Equatable, Sendable {
        case hanging, tactical, check
    }

    public let attackerSquare: String
    public let targetSquare: String
    public let severity: Severity

    public init(attackerSquare: String, targetSquare: String, severity: Severity) {
        self.attackerSquare = attackerSquare
        self.targetSquare = targetSquare
        self.severity = severity
    }
}

public struct PeekGhostStep: Codable, Equatable, Sendable {
    /// The moving piece's type, as in MoveRecord. A promoting pawn is still a pawn here.
    public let piece: String
    public let from: String
    public let to: String
    public let san: String

    public init(piece: String, from: String, to: String, san: String) {
        self.piece = piece
        self.from = from
        self.to = to
        self.san = san
    }
}

public struct PeekSnapshot: Codable, Equatable, Sendable {
    public let baseFEN: String
    public let threats: [PeekThreat]
    public let ghostLine: [PeekGhostStep]
    public let summarySentence: String
    public let isActive: Bool

    public init(baseFEN: String, threats: [PeekThreat] = [], ghostLine: [PeekGhostStep] = [],
                summarySentence: String = "", isActive: Bool = false) {
        self.baseFEN = baseFEN
        self.threats = threats
        self.ghostLine = ghostLine
        self.summarySentence = summarySentence
        self.isActive = isActive
    }
}

public struct PeekTelemetry: Codable, Equatable, Sendable {
    public private(set) var peeksPerSession = 0
    public private(set) var solvedAfterPeek = 0
    public private(set) var attemptsAfterPeek = 0
    public private(set) var solveRateAfterPeek = 0.0

    public init() {}

    public mutating func recordPeek() {
        peeksPerSession += 1
    }

    public mutating func recordAttempt(solved: Bool) {
        attemptsAfterPeek += 1
        if solved { solvedAfterPeek += 1 }
        solveRateAfterPeek = Double(solvedAfterPeek) / Double(attemptsAfterPeek)
    }
}
