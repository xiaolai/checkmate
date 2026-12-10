import CheckmateAssets
import CheckmateDomain
import CheckmateSupport
import Foundation

/// A verified voice provider session authorization handed from startup checks into `VoiceCoach.connect`.
public struct VoiceSessionAuthorization: Equatable, Sendable {
    public let provider: VoiceAPIProvider
    public let mode: VoiceProviderMode
    public let verifiedAt: Date

    public init(provider: VoiceAPIProvider, mode: VoiceProviderMode = .auto, verifiedAt: Date = Date()) {
        self.provider = provider
        self.mode = mode
        self.verifiedAt = verifiedAt
    }
}

/// Authorizes and configures voice sessions using Keychain-stored Gemini / OpenAI API keys.
public final class VoiceGateway: @unchecked Sendable {
    public struct ModelUnsupported: Error, LocalizedError {
        public let status: Int
        public init(status: Int) { self.status = status }
        public var errorDescription: String? { String(localized: "Voice model is not supported.", bundle: .checkmate) }
    }

    private let client: VoiceAPIClient

    public init(client: VoiceAPIClient = .shared) {
        self.client = client
    }

    /// Verifies that live voice is permitted and at least one API key matches `mode`.
    public func authorize(mode: VoiceProviderMode = .auto) async throws -> VoiceSessionAuthorization {
        if NativePolicy.silent {
            throw CheckmateError.unavailable(String(localized: "Live voice is disabled during automation.", bundle: .checkmate))
        }
        guard let provider = client.configuredProvider(mode: mode) else {
            throw VoiceFailure.noAPIKey
        }
        return VoiceSessionAuthorization(provider: provider, mode: mode, verifiedAt: Date())
    }

    /// Maps an HTTP status code from a voice API call into a typed `VoiceFailure` or `ModelUnsupported`.
    public static func statusFailure(_ status: Int) -> Error {
        switch status {
        case 400, 404, 422: return ModelUnsupported(status: status)
        case 401: return VoiceFailure.apiKeyRejected
        case 403: return VoiceFailure.accessRefused
        case 429: return VoiceFailure.rateLimited
        case 500...599: return VoiceFailure.serviceUnavailable
        default: return VoiceFailure.connectFailed
        }
    }

    /// Checks whether a voice model is available for the requested effort.
    public func supportsCoach(model: String, effort: String, voice: String, tools: [[String: Any]], mode: VoiceProviderMode = .auto) async throws -> Bool {
        _ = try await authorize(mode: mode)
        return VoiceModelSelection.candidates.contains(model) && AppSettings.reasoningEfforts.contains(effort)
    }
}

/// Configuration metadata for voice coach prompts and reasoning levels.
public enum VoiceSessionConfiguration {
    public static let model = VoiceAPIClient.geminiCoachModel
    public static let defaultEffort = "minimal"

    public static func normalizedEffort(_ effort: String) -> String {
        AppSettings.reasoningEfforts.contains(effort) ? effort : defaultEffort
    }

    public static func event(instructions: String, voice: String, tools: [[String: Any]], effort: String = defaultEffort, inputLanguage: String? = nil) -> [String: Any] {
        var transcription: [String: Any] = ["model": "gpt-4o-mini-transcribe"]
        if let inputLanguage, !inputLanguage.isEmpty {
            transcription["language"] = inputLanguage
        }
        let audio: [String: Any] = [
            "input": [
                "turn_detection": [
                    "type": "semantic_vad",
                    "eagerness": "low",
                    "create_response": false
                ],
                "transcription": transcription
            ],
            "output": ["voice": voice]
        ]
        let session: [String: Any] = [
            "instructions": instructions,
            "voice": voice,
            "tools": tools,
            "audio": audio,
            "reasoning": ["effort": normalizedEffort(effort)]
        ]
        return ["type": "session.update", "session": session]
    }

    public static func reasoningEvent(effort: String) -> [String: Any] {
        ["type": "session.update", "session": ["reasoning": ["effort": normalizedEffort(effort)]]]
    }

    public static func transcriptionEvent(language: String?) -> [String: Any] {
        var transcription: [String: Any] = ["model": "gpt-4o-mini-transcribe"]
        if let language, !language.isEmpty {
            transcription["language"] = language
        }
        return ["type": "session.update", "session": ["audio": ["input": ["transcription": transcription]]]]
    }
}

/// Formats a standalone narration request (used by mini-game / game reviews).
public enum VoiceScriptRequest {
    public static func event(text: String, language: String, metadata: [String: String]) -> [String: Any] {
        let instructions = "Read only the supplied verified script verbatim in \(language), without inferred motives.\nSCRIPT:\n\(text)" // not localized: model instructions
        return [
            "type": "response.create",
            "response": [
                "conversation": "none",
                "input": [] as [Any],
                "tool_choice": "none",
                "metadata": metadata,
                "instructions": instructions
            ]
        ]
    }
}
