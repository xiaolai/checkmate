import CheckmateAssets
import CheckmateDomain
import CheckmateSupport
import Foundation

public struct LessonRecordingResult: Sendable {
    public let pcm: Data, transcript: String, responseID: String, tokens: UsageTokens?, model: String
    public init(pcm: Data, transcript: String, responseID: String, tokens: UsageTokens?, model: String) {
        self.pcm = pcm; self.transcript = transcript; self.responseID = responseID; self.tokens = tokens; self.model = model
    }
}

public protocol LessonRecordingProvider: Sendable {
    func record(script: String, locale: String, voice: String, onUsage: @escaping @Sendable (String, UsageTokens?) -> Void) async throws -> LessonRecordingResult
}

public enum LessonRecording {
    public static let maximumPCMBytes = 24_000 * 2 * 60 * 10
    public static let maximumTranscriptBytes = 32_768
    public static let supportedVoices = ["cedar", "marin"]

    @discardableResult
    public static func validate(pcm: Data, transcript: String, script: String, language: String) throws -> Double {
        guard !pcm.isEmpty, pcm.count.isMultiple(of: 2), pcm.count <= maximumPCMBytes else {
            throw CheckmateError.invalid(String(localized: "The recording audio was empty or invalid.", bundle: .checkmate))
        }
        guard transcript.utf8.count <= maximumTranscriptBytes else {
            throw CheckmateError.invalid("The recording transcript was too long.") // not localized: internal diagnostic mapped by LessonSettingsPane
        }
        guard saidMatches(transcript, script, language: language) else {
            throw CheckmateError.invalid(String(localized: "The recording did not match the requested script.", bundle: .checkmate))
        }
        guard PCM.isPlausible(pcm: pcm, text: script) else {
            throw CheckmateError.invalid(String(localized: "The recording did not sound like the full lesson text.", bundle: .checkmate))
        }
        return Double(pcm.count) / Double(PCM.sampleRate * 2)
    }

    @discardableResult
    public static func validate(pcm: Data, transcript: String, script: String, locale: String) throws -> Double {
        try validate(pcm: pcm, transcript: transcript, script: script, language: locale)
    }

    public static func validWAV(_ data: Data) -> Bool {
        PCM.isValidWAV(data)
    }

    public static func wav(_ pcm: Data) throws -> Data {
        guard pcm.count.isMultiple(of: 2), pcm.count <= maximumPCMBytes else {
            throw CheckmateError.invalid(String(localized: "The recording audio was empty or invalid.", bundle: .checkmate))
        }
        return PCM.wav(pcm, sampleRate: PCM.sampleRate, channels: 1, bitsPerSample: 16)
    }

    public static func acceptedModel(_ model: String) -> Bool {
        let lower = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == VoiceAPIClient.geminiTTSModel
            || lower == VoiceAPIClient.openaiTTSModel
            || lower == VoiceAPIClient.openaiTTSFallbackModel
            || lower == "gpt-realtime"
            || lower.hasPrefix("gpt-realtime-20")
            || lower.hasPrefix("gemini-")
            || lower.hasPrefix("gpt-4o-mini-tts")
    }
}

/// Records localized lesson narration clips via the configured Gemini / OpenAI TTS API.
public final class APILessonRecorder: LessonRecordingProvider, @unchecked Sendable {
    public typealias Synthesizer = @Sendable (String, String, String, VoiceProviderMode) async throws -> VoiceTTSResult

    private let synthesizer: Synthesizer?
    private let modeProvider: @Sendable () -> VoiceProviderMode
    private let client: VoiceAPIClient

    public init(
        client: VoiceAPIClient = .shared,
        modeProvider: @escaping @Sendable () -> VoiceProviderMode = { .auto },
        synthesizer: Synthesizer? = nil
    ) {
        self.client = client
        self.modeProvider = modeProvider
        self.synthesizer = synthesizer
    }

    public func record(script: String, locale: String, voice: String, onUsage: @escaping @Sendable (String, UsageTokens?) -> Void) async throws -> LessonRecordingResult {
        guard LessonLanguages.normalizedSelection(locale) == locale,
              LessonRecording.supportedVoices.contains(voice)
        else {
            throw CheckmateError.invalid(String(localized: "Invalid recording language or voice.", bundle: .checkmate))
        }
        if synthesizer == nil && NativePolicy.silent {
            throw CheckmateError.unavailable(String(localized: "Live lesson recording is disabled during automation.", bundle: .checkmate))
        }
        let mode = modeProvider()
        let result: VoiceTTSResult
        if let synthesizer {
            result = try await synthesizer(script, voice, locale, mode)
        } else {
            result = try await client.synthesize(text: script, voice: voice, language: locale, speed: 1.0, mode: mode)
        }
        let responseID = UUID().uuidString
        onUsage(responseID, nil)
        try LessonRecording.validate(pcm: result.pcm, transcript: script, script: script, locale: locale)
        return LessonRecordingResult(pcm: result.pcm, transcript: script, responseID: responseID, tokens: nil, model: result.model)
    }
}
