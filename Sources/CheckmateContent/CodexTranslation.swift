import CheckmateAssets
import CheckmateDomain
import CheckmateSupport
import Foundation

public struct TranslationResult: Sendable {
    public let text: LessonTranslation, model: String, turnID: String, tokens: UsageTokens?, estimatedCredits: Double?, estimatedUSD: Double?
    public init(text: LessonTranslation, model: String, turnID: String, tokens: UsageTokens?, estimatedCredits: Double? = nil, estimatedUSD: Double? = nil) {
        self.text = text; self.model = model; self.turnID = turnID; self.tokens = tokens; self.estimatedCredits = estimatedCredits; self.estimatedUSD = estimatedUSD
    }
}

public protocol LessonTranslationProvider: Sendable {
    func translate(source: LessonTranslation, locale: String, onUsage: @escaping @Sendable (String, String, UsageTokens?) -> Void) async throws -> TranslationResult
    func accountStatus() async throws -> String
}

/// Translates lessons via the configured Gemini / OpenAI API key using structured JSON output.
public final class APILessonTranslator: LessonTranslationProvider, @unchecked Sendable {
    public typealias TranslateHandler = @Sendable (LessonTranslation, String, VoiceProviderMode) async throws -> (LessonTranslation, VoiceAPIProvider, String, UsageTokens?)

    private let client: VoiceAPIClient
    private let modeProvider: @Sendable () -> VoiceProviderMode
    private let credentials: any VoiceCredentialStore
    private let translateHandler: TranslateHandler?

    public init(
        client: VoiceAPIClient = .shared,
        modeProvider: @escaping @Sendable () -> VoiceProviderMode = { .auto },
        credentials: any VoiceCredentialStore = VoiceCredentials.shared,
        translateHandler: TranslateHandler? = nil
    ) {
        self.client = client
        self.modeProvider = modeProvider
        self.credentials = credentials
        self.translateHandler = translateHandler
    }

    public func translate(
        source: LessonTranslation,
        locale: String,
        onUsage: @escaping @Sendable (String, String, UsageTokens?) -> Void
    ) async throws -> TranslationResult {
        guard LessonLanguages.normalizedSelection(locale) == locale else {
            throw CheckmateError.invalid(String(localized: "Choose a valid language identifier.", bundle: .checkmate))
        }
        if translateHandler == nil && NativePolicy.silent {
            throw CheckmateError.unavailable(String(localized: "Live lesson translation is disabled during automation.", bundle: .checkmate))
        }
        let mode = modeProvider()
        NativeLog.course.info("Translating lesson \(source.lessonID, privacy: .public) to \(locale, privacy: .public) via \(mode.rawValue, privacy: .public)")
        let (translated, _, model, tokens): (LessonTranslation, VoiceAPIProvider, String, UsageTokens?)
        if let translateHandler {
            (translated, _, model, tokens) = try await translateHandler(source, locale, mode)
        } else {
            (translated, _, model, tokens) = try await client.translateLesson(source: source, locale: locale, mode: mode)
        }
        let turnID = UUID().uuidString
        onUsage(turnID, model, tokens)
        return TranslationResult(text: translated, model: model, turnID: turnID, tokens: tokens)
    }

    public func accountStatus() async throws -> String {
        if translateHandler == nil && NativePolicy.silent {
            throw CheckmateError.unavailable(String(localized: "Live lesson translation is disabled during automation.", bundle: .checkmate))
        }
        let mode = modeProvider()
        let hasGemini = credentials.hasKey(for: .gemini)
        let hasOpenAI = credentials.hasKey(for: .openai)
        guard (mode == .gemini && hasGemini) || (mode == .openai && hasOpenAI) || (mode == .auto && (hasGemini || hasOpenAI)) else {
            throw VoiceFailure.noAPIKey
        }
        var configured: [String] = []
        if hasGemini { configured.append("Gemini") } // not localized: provider proper noun
        if hasOpenAI { configured.append("OpenAI") } // not localized: provider proper noun
        let providers = configured.joined(separator: ", ")
        return String(localized: "Provider mode: \(mode.title). Ready keys: \(providers). Actual charges are billed directly by your chosen API provider.", bundle: .checkmate)
    }

    /// Strips invisible formatting / control characters and caps length for provider status labels.
    public static func safeLabel(_ raw: String) -> String {
        let normalized = raw.precomposedStringWithCanonicalMapping
        var out = ""
        for scalar in normalized.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) { continue }
            if scalar.properties.generalCategory == .format { continue }
            out.unicodeScalars.append(scalar)
            if out.count >= 64 { break }
        }
        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Provider" : trimmed // not localized: fallback identifier for status label
    }
}
