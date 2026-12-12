import Foundation

/// A phone pointer that already names both squares. A tap and a drag of the same squares are one attempt.
public enum PhonePointer: Equatable, Sendable {
    case tap(origin: String, destination: String)
    case drag(origin: String, destination: String)
}

/// The origin and destination a phone tap or drag asks the practice session to play.
public struct PhoneMoveAttempt: Equatable, Sendable {
    public let origin: String
    public let destination: String
    public init(origin: String, destination: String) {
        self.origin = origin
        self.destination = destination
    }
}

public enum PhoneBoard {
    /// Tap and drag share this mapping. Legality stays with the rules the session already uses.
    public static func attempt(_ pointer: PhonePointer) -> PhoneMoveAttempt {
        switch pointer {
        case .tap(let origin, let destination), .drag(let origin, let destination):
            return PhoneMoveAttempt(origin: origin, destination: destination)
        }
    }
}

extension GameSession {
    /// Plays one phone attempt on the practice game. An illegal move throws and leaves the position as it was.
    public func playPhone(_ attempt: PhoneMoveAttempt) throws {
        try playWhite(from: attempt.origin, to: attempt.destination)
    }
}
