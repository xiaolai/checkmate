import CheckmateContent
import Foundation

/// What this Mac has configured for voice (V-5): Keychain-backed Gemini / OpenAI API keys for the chosen provider mode.
public struct VoiceCapability: Equatable, Sendable {
    public let geminiConfigured: Bool
    public let openaiConfigured: Bool
    public let providerMode: VoiceProviderMode

    public init(geminiConfigured: Bool, openaiConfigured: Bool, providerMode: VoiceProviderMode = .auto) {
        self.geminiConfigured = geminiConfigured
        self.openaiConfigured = openaiConfigured
        self.providerMode = providerMode
    }

    public var usable: Bool {
        switch providerMode {
        case .auto: return geminiConfigured || openaiConfigured
        case .gemini: return geminiConfigured
        case .openai: return openaiConfigured
        }
    }

    public static func current(
        mode: VoiceProviderMode = .auto,
        secrets: any VoiceCredentialStore = VoiceCredentials.shared
    ) -> VoiceCapability {
        VoiceCapability(
            geminiConfigured: secrets.hasKey(for: .gemini),
            openaiConfigured: secrets.hasKey(for: .openai),
            providerMode: mode
        )
    }
}
