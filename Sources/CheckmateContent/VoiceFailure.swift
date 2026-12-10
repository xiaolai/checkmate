import CheckmateAssets
import CheckmateDomain
import CheckmateSupport
import Foundation

/// The single action offered next to a voice failure (V-6). Each opens the place that fixes it, or tries again.
public enum VoiceAction: Equatable, CaseIterable, Sendable {
    case openMicrophoneSettings, openVoiceSettings, openConnections, tryAgain
    public var title: String {
        switch self {
        case .openMicrophoneSettings: return String(localized: "Open Microphone Settings", bundle: .checkmate)
        case .openVoiceSettings: return String(localized: "Open Voice Settings", bundle: .checkmate)
        case .openConnections: return String(localized: "Open Connections", bundle: .checkmate)
        case .tryAgain: return String(localized: "Try Again", bundle: .checkmate)
        }
    }
}

/// Every reason the voice coach cannot connect or listen, in plain words with at most one action (V-6, V-7).
public enum VoiceFailure: Error, Equatable, CaseIterable, Sendable, UserFacingError {
    case noAPIKey, apiKeyRejected, accessRefused, rateLimited, serviceUnavailable, offline
    case thinkingUnsupported, noModel
    case microphoneDenied, microphoneUnavailable, audioUnavailable, connectFailed
    case companionConnected, networkGame, notHere, consentNeeded

    public var cause: String {
        switch self {
        case .noAPIKey: return String(localized: "Add a Gemini or OpenAI API key in Voice Coach settings to use the voice coach.", bundle: .checkmate)
        case .apiKeyRejected: return String(localized: "Your voice provider did not accept the saved API key. Check your key in Voice Coach settings.", bundle: .checkmate)
        case .accessRefused: return String(localized: "This API key cannot use the selected voice service. Check your key or switch providers in Voice Coach settings.", bundle: .checkmate)
        case .rateLimited: return String(localized: "Voice service is busy right now. Try again in a moment.", bundle: .checkmate)
        case .serviceUnavailable: return String(localized: "The voice service is temporarily unavailable. Try again in a moment.", bundle: .checkmate)
        case .offline: return String(localized: "Could not reach the voice service. Check your internet connection.", bundle: .checkmate)
        case .thinkingUnsupported: return String(localized: "This thinking level is not available for the voice coach right now. Choose a lower level in Voice Coach settings.", bundle: .checkmate)
        case .noModel: return String(localized: "The voice coach could not find a compatible voice model. Try again in a moment.", bundle: .checkmate)
        case .microphoneDenied: return String(localized: "Microphone access is turned off for Checkmate. Allow it in System Settings ▸ Privacy & Security ▸ Microphone.", bundle: .checkmate)
        case .microphoneUnavailable: return String(localized: "No working microphone is available. Check your input device in Voice Coach settings.", bundle: .checkmate)
        case .audioUnavailable: return String(localized: "Audio could not be started on this Mac. Check your sound output and try again.", bundle: .checkmate)
        case .connectFailed: return String(localized: "Could not connect to the voice coach. Try again.", bundle: .checkmate)
        case .companionConnected: return String(localized: "Another Codex session is connected to this board. Disconnect it in Settings ▸ Connections, then connect the voice coach.", bundle: .checkmate)
        case .networkGame: return String(localized: "The voice coach is not available during a network game. You can connect it once the game ends.", bundle: .checkmate)
        case .notHere: return String(localized: "The voice coach is not available here. Return to Practice or Training to connect it.", bundle: .checkmate)
        case .consentNeeded: return String(localized: "Agree to send speech and positions to your chosen voice provider before connecting the voice coach.", bundle: .checkmate)
        }
    }

    public var action: VoiceAction? {
        switch self {
        case .noAPIKey, .apiKeyRejected, .accessRefused, .thinkingUnsupported, .microphoneUnavailable: return .openVoiceSettings
        case .microphoneDenied: return .openMicrophoneSettings
        case .companionConnected: return .openConnections
        case .networkGame, .notHere: return nil
        case .rateLimited, .serviceUnavailable, .offline, .noModel, .audioUnavailable, .connectFailed, .consentNeeded: return .tryAgain
        }
    }

    public var userFacingMessage: String { cause }

    /// Classifies any error caught during voice connection or audio startup into one typed failure.
    public static func from(_ error: Error, fallback: VoiceFailure = .connectFailed) -> VoiceFailure {
        if let failure = error as? VoiceFailure { return failure }
        if let code = refusalCode(error) {
            switch code {
            case "SESSION_IN_USE": return .companionConnected
            case "NETWORK_GAME": return .networkGame
            case "UNSUPPORTED_MODE": return .notHere
            default: break
            }
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .timedOut:
                return .offline
            default: break
            }
        }
        NativeLog.voice.error("Voice failure: \(String(describing: error), privacy: .public)")
        return fallback
    }

    private static func refusalCode(_ error: Error) -> String? {
        if let failure = error as? ProtocolFailure { return failure.code }
        if case let CheckmateError.invalid(code) = error { return code }
        return nil
    }
}

/// How long the coach thinks before answering (V-28). Maps learner-facing names to reasoning efforts.
public enum CoachThinking: String, CaseIterable, Sendable {
    case quick = "minimal", balanced = "low", thorough = "high"

    public var title: String {
        switch self {
        case .quick: return String(localized: "Quick", bundle: .checkmate)
        case .balanced: return String(localized: "Balanced", bundle: .checkmate)
        case .thorough: return String(localized: "Thorough", bundle: .checkmate)
        }
    }

    public var detail: String {
        switch self {
        case .quick: return String(localized: "Fastest reply.", bundle: .checkmate)
        case .balanced: return String(localized: "A little more thought before answering.", bundle: .checkmate)
        case .thorough: return String(localized: "Slower, for deeper questions.", bundle: .checkmate)
        }
    }

    public var caption: String { detail }

    public static func name(effort: String) -> String {
        if let level = Self(rawValue: effort) { return level.title }
        switch effort {
        case "medium": return String(localized: "Medium", bundle: .checkmate)
        case "xhigh": return String(localized: "Extra high", bundle: .checkmate)
        default: return effort
        }
    }
}
