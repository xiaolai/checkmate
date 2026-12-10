import CheckmateAssets
import CheckmateContent
import CheckmateApplication
import CheckmateSupport
import Foundation
import Combine

/// Speaks one short sentence in the chosen voice via the configured Gemini / OpenAI TTS API, with no microphone or chat session.
@MainActor public final class VoicePreview: ObservableObject {
    public static let sample = String(localized: "Hello, I am your chess coach. Let us look at the board together.", bundle: .checkmate)

    @Published public private(set) var playing = false
    @Published public private(set) var status = ""

    public var usageLedger: UsageLedger?
    public var consented: () -> Bool = { false }
    public var blocked: () -> String? = { nil }
    public var providerMode: () -> VoiceProviderMode = { .auto }
    public var onPlayingChanged: ((Bool) -> Void)?

    private let audio = VoiceAudio()
    private let client: VoiceAPIClient
    private var task: Task<Void, Never>?
    private var epoch = UUID()

    public init(client: VoiceAPIClient = .shared) {
        self.client = client
        audio.onPlaybackEnd = { [weak self] in
            guard let self, self.playing else { return }
            self.finish(status: "")
        }
    }

    public func play(voice: String, language: String, model: String = VoiceAPIClient.geminiTTSModel, volume: Double) {
        cancel()
        guard consented() else { status = VoiceUnavailability.consentNeeded.message; return }
        guard !NativePolicy.silent else { status = String(localized: "Live voice previews are disabled during automation.", bundle: .checkmate); return }
        if let reason = blocked() { status = reason; return }
        let generation = UUID()
        epoch = generation
        playing = true
        onPlayingChanged?(true)
        status = String(localized: "Playing preview…", bundle: .checkmate)
        audio.volume = Float(volume)
        let mode = providerMode()
        let operation = usageLedger?.begin(activity: .voiceCoach, provider: "voice-api", sessionID: generation.uuidString, model: model, locale: language, voice: voice)
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let tts = try await self.client.synthesize(text: Self.sample, voice: voice, language: language, speed: 1.0, mode: mode)
                guard !Task.isCancelled, self.epoch == generation else { return }
                if let operation {
                    self.usageLedger?.record(operationID: operation, providerID: generation.uuidString, tokens: nil, status: .completed, durationSeconds: Double(tts.pcm.count) / 48000, model: tts.model)
                }
                try self.audio.append(tts.pcm)
                if !self.audio.playing {
                    self.finish(status: "")
                }
            } catch {
                guard !Task.isCancelled, self.epoch == generation else { return }
                if let operation {
                    self.usageLedger?.finish(operationID: operation, status: error is CancellationError ? .cancelled : .failed)
                }
                self.finish(status: VoiceFailure.from(error).cause)
            }
        }
    }

    public func setVolume(_ volume: Double) {
        audio.volume = Float(volume)
    }

    public func cancel() {
        epoch = UUID()
        task?.cancel()
        task = nil
        audio.stopOutput()
        if playing {
            playing = false
            onPlayingChanged?(false)
        }
        status = ""
    }

    public func stop() { cancel() }

    private func finish(status: String) {
        task = nil
        audio.stopOutput()
        if playing {
            playing = false
            onPlayingChanged?(false)
        }
        self.status = status
    }
}
