import CheckmateAssets
import CheckmateDomain
import CheckmateSupport
import Foundation

/// Cloud voice & translation providers supported by Checkmate.
public enum VoiceAPIProvider: String, CaseIterable, Sendable, Codable {
    case gemini
    case openai

    public var displayName: String {
        switch self {
        case .gemini: return "Gemini" // not localized: provider proper noun
        case .openai: return "OpenAI" // not localized: provider proper noun
        }
    }
}

/// Learner-selected provider routing mode (matches Gravitas).
public enum VoiceProviderMode: String, CaseIterable, Sendable, Codable {
    case auto
    case gemini
    case openai

    public init(rawSetting: String) {
        self = VoiceProviderMode(rawValue: rawSetting.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? .auto
    }

    public var title: String {
        switch self {
        case .auto: return String(localized: "Auto", bundle: .checkmate)
        case .gemini: return "Gemini" // not localized: provider proper noun
        case .openai: return "OpenAI" // not localized: provider proper noun
        }
    }

    public var orderedProviders: [VoiceAPIProvider] {
        switch self {
        case .auto: return [.gemini, .openai]
        case .gemini: return [.gemini]
        case .openai: return [.openai]
        }
    }
}

/// Abstraction implemented by Keychain-backed `VoiceProviderSecrets` in `CheckmateMacPlatform`
/// (keeps `Security` out of `CheckmateContent` per module-boundary rules).
public protocol VoiceCredentialStore: Sendable {
    func apiKey(for provider: VoiceAPIProvider) -> String?
    func hasKey(for provider: VoiceAPIProvider) -> Bool
    func maskedHint(for provider: VoiceAPIProvider) -> String?
}

/// Empty default credential store used before `CheckmateMacPlatform` installs Keychain storage
/// (and during silent automation/unit tests).
public struct EmptyVoiceCredentialStore: VoiceCredentialStore {
    public init() {}
    public func apiKey(for provider: VoiceAPIProvider) -> String? { nil }
    public func hasKey(for provider: VoiceAPIProvider) -> Bool { false }
    public func maskedHint(for provider: VoiceAPIProvider) -> String? { nil }
}

/// Thread-safe registry for the active credential store.
public final class VoiceCredentials: @unchecked Sendable {
    private static let lock = NSLock()
    private static var _shared: any VoiceCredentialStore = EmptyVoiceCredentialStore()

    public static var shared: any VoiceCredentialStore {
        get { lock.lock(); defer { lock.unlock() }; return _shared }
        set { lock.lock(); _shared = newValue; lock.unlock() }
    }

    public static func mask(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        if trimmed.count <= 8 {
            return String(repeating: "•", count: max(4, trimmed.count))
        }
        return "\(trimmed.prefix(4))••••\(trimmed.suffix(4))"
    }
}

public struct VoiceSTTResult: Sendable, Equatable {
    public let text: String
    public let provider: VoiceAPIProvider
    public let model: String
    public init(text: String, provider: VoiceAPIProvider, model: String) {
        self.text = text; self.provider = provider; self.model = model
    }
}

public struct VoiceTTSResult: Sendable, Equatable {
    public let wav: Data
    public let pcm: Data
    public let provider: VoiceAPIProvider
    public let model: String
    public init(wav: Data, pcm: Data, provider: VoiceAPIProvider, model: String) {
        self.wav = wav; self.pcm = pcm; self.provider = provider; self.model = model
    }
}

public struct VoiceChatMessage: Sendable, Equatable {
    public let role: String // "user" | "assistant"
    public let text: String
    public init(role: String, text: String) { self.role = role; self.text = text }
}

public struct VoiceCoachToolResult: Sendable, Equatable {
    public let text: String
    public let provider: VoiceAPIProvider
    public let model: String
    public let tokens: UsageTokens?
    public init(text: String, provider: VoiceAPIProvider, model: String, tokens: UsageTokens?) {
        self.text = text; self.provider = provider; self.model = model; self.tokens = tokens
    }
}

/// Direct HTTP client for Gemini and OpenAI voice STT, TTS, coach LLM, and lesson translation.
public final class VoiceAPIClient: @unchecked Sendable {
    public typealias HTTPTransport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    public typealias ToolExecutor = @Sendable (String, [String: Any]) async throws -> [String: Any]

    public static let shared = VoiceAPIClient()

    public static let geminiSTTModel = "gemini-2.5-flash"
    public static let geminiTTSModel = "gemini-3.1-flash-tts-preview"
    public static let geminiCoachModel = "gemini-2.5-flash"
    public static let openaiSTTModel = "gpt-4o-transcribe"
    public static let openaiSTTFallbackModel = "whisper-1"
    public static let openaiTTSModel = "gpt-4o-mini-tts"
    public static let openaiTTSFallbackModel = "tts-1"
    public static let openaiCoachModel = "gpt-4o-mini"

    public static let defaultGeminiBaseURL = "https://generativelanguage.googleapis.com"
    public static let defaultOpenAIBaseURL = "https://api.openai.com"
    public static let defaultCooldown: TimeInterval = 60
    public static let authCooldown: TimeInterval = 300

    private let credentialProvider: @Sendable (VoiceAPIProvider) -> String?
    private let transport: HTTPTransport
    private let geminiBaseURL: String
    private let openaiBaseURL: String
    private let cooldownDuration: TimeInterval
    private let authCooldownDuration: TimeInterval
    private let allowInAutomation: Bool

    private let lock = NSLock()
    private var keyGenerations: [VoiceAPIProvider: UInt64] = [.gemini: 0, .openai: 0]
    private var cooldownUntil: [VoiceAPIProvider: Date] = [:]

    public init(
        credentialProvider: (@Sendable (VoiceAPIProvider) -> String?)? = nil,
        transport: HTTPTransport? = nil,
        geminiBaseURL: String = defaultGeminiBaseURL,
        openaiBaseURL: String = defaultOpenAIBaseURL,
        cooldownDuration: TimeInterval = defaultCooldown,
        authCooldownDuration: TimeInterval = authCooldown,
        allowInAutomation: Bool = false
    ) {
        self.credentialProvider = credentialProvider ?? { VoiceCredentials.shared.apiKey(for: $0) }
        self.transport = transport ?? Self.defaultTransport
        self.geminiBaseURL = geminiBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.openaiBaseURL = openaiBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.cooldownDuration = cooldownDuration
        self.authCooldownDuration = authCooldownDuration
        self.allowInAutomation = allowInAutomation || transport != nil
    }

    private static let defaultTransport: HTTPTransport = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }

    // MARK: Cooldown & Routing

    /// Clears cooldown for one provider (or both when `nil`) and advances generation so in-flight failures cannot re-trip it.
    public func clearCooldown(for provider: VoiceAPIProvider? = nil) {
        lock.lock()
        defer { lock.unlock() }
        let targets = provider.map { [$0] } ?? VoiceAPIProvider.allCases
        for p in targets {
            keyGenerations[p, default: 0] &+= 1
            cooldownUntil.removeValue(forKey: p)
        }
    }

    public func isCooledDown(_ provider: VoiceAPIProvider, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let until = cooldownUntil[provider] else { return false }
        return until > now
    }

    private func generation(for provider: VoiceAPIProvider) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return keyGenerations[provider, default: 0]
    }

    private func tripCooldown(for provider: VoiceAPIProvider, expectedGen: UInt64, status: Int?, error: Error) {
        if error is CancellationError { return }
        let shouldTrip: Bool
        let duration: TimeInterval
        if let status {
            if status == 401 || status == 403 {
                shouldTrip = true
                duration = authCooldownDuration
            } else if status == 429 || status == 404 || status >= 500 {
                shouldTrip = true
                duration = cooldownDuration
            } else {
                shouldTrip = false
                duration = 0
            }
        } else if let urlError = error as? URLError, urlError.code == .timedOut {
            shouldTrip = true
            duration = cooldownDuration
        } else {
            shouldTrip = false
            duration = 0
        }
        guard shouldTrip else { return }
        lock.lock()
        defer { lock.unlock() }
        guard keyGenerations[provider, default: 0] == expectedGen else { return }
        let until = Date().addingTimeInterval(duration)
        if let existing = cooldownUntil[provider], existing >= until { return }
        cooldownUntil[provider] = until
    }

    private func ensureLiveAllowed() throws {
        if NativePolicy.silent && !allowInAutomation {
            throw CheckmateError.unavailable(String(localized: "Live voice is disabled during automation.", bundle: .checkmate))
        }
    }

    public func configuredProvider(mode: VoiceProviderMode) -> VoiceAPIProvider? {
        for provider in mode.orderedProviders {
            if let key = credentialProvider(provider)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
                return provider
            }
        }
        return nil
    }

    // MARK: Speech-to-Text (STT)

    public func transcribe(wav: Data, languageHint: String = "", mode: VoiceProviderMode = .auto) async throws -> VoiceSTTResult {
        try ensureLiveAllowed()
        guard !wav.isEmpty else { throw CheckmateError.invalid("Audio payload is empty.") } // not localized: internal API guard
        var lastError: Error?
        var triedAny = false
        for provider in mode.orderedProviders {
            try Task.checkCancellation()
            guard let key = apiKey(for: provider) else { continue }
            if isCooledDown(provider) {
                lastError = VoiceFailure.serviceUnavailable
                continue
            }
            triedAny = true
            let gen = generation(for: provider)
            do {
                switch provider {
                case .gemini:
                    let text = try await transcribeGemini(apiKey: key, wav: wav, languageHint: languageHint)
                    return VoiceSTTResult(text: text, provider: .gemini, model: Self.geminiSTTModel)
                case .openai:
                    let (text, model) = try await transcribeOpenAI(apiKey: key, wav: wav, languageHint: languageHint)
                    return VoiceSTTResult(text: text, provider: .openai, model: model)
                }
            } catch {
                let status = (error as? HTTPFailure)?.status
                tripCooldown(for: provider, expectedGen: gen, status: status, error: error)
                lastError = mapError(error, secret: key)
            }
        }
        if !triedAny && lastError == nil { throw VoiceFailure.noAPIKey }
        throw lastError ?? VoiceFailure.connectFailed
    }

    private func transcribeGemini(apiKey: String, wav: Data, languageHint: String) async throws -> String {
        var prompt = "Transcribe the spoken chess question or move verbatim. Return only JSON {\"text\":\"...\"}. If there is no speech, return {\"text\":\"\"}." // not localized: model prompt
        let hint = languageHint.trimmingCharacters(in: .whitespacesAndNewlines)
        if !hint.isEmpty { prompt += " Expected language hint: \(hint)." } // not localized: model prompt
        let payload: [String: Any] = [
            "contents": [[
                "role": "user",
                "parts": [
                    ["text": prompt],
                    ["inlineData": ["mimeType": "audio/wav", "data": wav.base64EncodedString()]]
                ]
            ]],
            "generationConfig": [
                "temperature": 0,
                "responseMimeType": "application/json",
                "thinkingConfig": ["thinkingBudget": 0]
            ]
        ]
        let url = try makeURL("\(geminiBaseURL)/v1beta/models/\(Self.geminiSTTModel):generateContent")
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, http) = try await transport(req)
        guard http.statusCode == 200 else {
            throw HTTPFailure(status: http.statusCode, message: Self.redact(Self.errorSummary(data), secret: apiKey))
        }
        let rawText = try Self.extractGeminiText(from: data)
        return Self.extractJSONTextField(from: rawText)
    }

    private func transcribeOpenAI(apiKey: String, wav: Data, languageHint: String) async throws -> (String, String) {
        do {
            let text = try await transcribeOpenAIModel(apiKey: apiKey, model: Self.openaiSTTModel, wav: wav, languageHint: languageHint)
            return (text, Self.openaiSTTModel)
        } catch {
            if let http = error as? HTTPFailure, http.status == 401 || http.status == 403 {
                throw error
            }
            if error is CancellationError { throw error }
            let fallback = try await transcribeOpenAIModel(apiKey: apiKey, model: Self.openaiSTTFallbackModel, wav: wav, languageHint: languageHint)
            return (fallback, Self.openaiSTTFallbackModel)
        }
    }

    private func transcribeOpenAIModel(apiKey: String, model: String, wav: Data, languageHint: String) async throws -> String {
        let boundary = "CheckmateBoundary-\(UUID().uuidString)"
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        appendField("model", model)
        let lang = languageHint.split(separator: "-").first.map(String.init)?.lowercased() ?? ""
        if lang.count == 2 { appendField("language", lang) }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"recording.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        let url = try makeURL("\(openaiBaseURL)/v1/audio/transcriptions")
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") // not localized: HTTP Authorization header
        req.httpBody = body
        let (data, http) = try await transport(req)
        guard http.statusCode == 200 else {
            throw HTTPFailure(status: http.statusCode, message: Self.redact(Self.errorSummary(data), secret: apiKey))
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (json?["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Text-to-Speech (TTS)

    public func synthesize(text: String, voice: String = "cedar", language: String = "en", speed: Double = 1.0, mode: VoiceProviderMode = .auto) async throws -> VoiceTTSResult {
        try ensureLiveAllowed()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CheckmateError.invalid("Text is required for speech synthesis.") } // not localized: internal API guard
        let clipped = trimmed.count > 4000 ? String(trimmed.prefix(4000)) : trimmed

        var lastError: Error?
        var triedAny = false
        for provider in mode.orderedProviders {
            try Task.checkCancellation()
            guard let key = apiKey(for: provider) else { continue }
            if isCooledDown(provider) {
                lastError = VoiceFailure.serviceUnavailable
                continue
            }
            triedAny = true
            let gen = generation(for: provider)
            do {
                switch provider {
                case .gemini:
                    let (wav, pcm) = try await synthesizeGemini(apiKey: key, text: clipped, voice: voice)
                    return VoiceTTSResult(wav: wav, pcm: pcm, provider: .gemini, model: Self.geminiTTSModel)
                case .openai:
                    let (wav, pcm, model) = try await synthesizeOpenAI(apiKey: key, text: clipped, voice: voice, speed: speed)
                    return VoiceTTSResult(wav: wav, pcm: pcm, provider: .openai, model: model)
                }
            } catch {
                let status = (error as? HTTPFailure)?.status
                tripCooldown(for: provider, expectedGen: gen, status: status, error: error)
                lastError = mapError(error, secret: key)
            }
        }
        if !triedAny && lastError == nil { throw VoiceFailure.noAPIKey }
        throw lastError ?? VoiceFailure.connectFailed
    }

    private func synthesizeGemini(apiKey: String, text: String, voice: String) async throws -> (Data, Data) {
        let geminiVoice = Self.geminiVoiceName(for: voice)
        let payload: [String: Any] = [
            "contents": [[
                "role": "user",
                "parts": [["text": text]]
            ]],
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": [
                    "voiceConfig": [
                        "prebuiltVoiceConfig": ["voiceName": geminiVoice]
                    ]
                ]
            ]
        ]
        let url = try makeURL("\(geminiBaseURL)/v1beta/models/\(Self.geminiTTSModel):generateContent")
        var req = URLRequest(url: url, timeoutInterval: 35)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, http) = try await transport(req)
        guard http.statusCode == 200 else {
            throw HTTPFailure(status: http.statusCode, message: Self.redact(Self.errorSummary(data), secret: apiKey))
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let candidates = json?["candidates"] as? [[String: Any]] ?? []
        for candidate in candidates {
            let content = candidate["content"] as? [String: Any]
            let parts = content?["parts"] as? [[String: Any]] ?? []
            for part in parts {
                if let inline = part["inlineData"] as? [String: Any],
                   let b64 = inline["data"] as? String, !b64.isEmpty,
                   let raw = Data(base64Encoded: b64) {
                    if let parsed = PCM.parseWAV(raw) {
                        let normalizedPCM = parsed.sampleRate == PCM.sampleRate ? parsed.pcm : PCM.resampleMono(parsed.pcm, from: parsed.sampleRate, to: PCM.sampleRate)
                        return (raw, normalizedPCM)
                    }
                    let wav = PCM.wav(raw, sampleRate: PCM.sampleRate, channels: 1, bitsPerSample: 16)
                    return (wav, raw)
                }
            }
        }
        throw CheckmateError.unavailable("Gemini TTS returned no audio data.") // not localized: internal provider diagnostic
    }

    private func synthesizeOpenAI(apiKey: String, text: String, voice: String, speed: Double) async throws -> (Data, Data, String) {
        do {
            let (wav, pcm) = try await synthesizeOpenAIModel(apiKey: apiKey, model: Self.openaiTTSModel, text: text, voice: voice, speed: speed)
            return (wav, pcm, Self.openaiTTSModel)
        } catch {
            if let http = error as? HTTPFailure, http.status == 401 || http.status == 403 {
                throw error
            }
            if error is CancellationError { throw error }
            let (wav, pcm) = try await synthesizeOpenAIModel(apiKey: apiKey, model: Self.openaiTTSFallbackModel, text: text, voice: voice, speed: speed)
            return (wav, pcm, Self.openaiTTSFallbackModel)
        }
    }

    private func synthesizeOpenAIModel(apiKey: String, model: String, text: String, voice: String, speed: Double) async throws -> (Data, Data) {
        let oaiVoice = Self.openAIVoiceName(for: voice, model: model)
        var payload: [String: Any] = [
            "model": model,
            "input": text,
            "voice": oaiVoice,
            "response_format": "wav"
        ]
        if speed > 0.25 && speed <= 4.0 && abs(speed - 1.0) > 0.01 {
            payload["speed"] = speed
        }
        let url = try makeURL("\(openaiBaseURL)/v1/audio/speech")
        var req = URLRequest(url: url, timeoutInterval: 35)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") // not localized: HTTP Authorization header
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, http) = try await transport(req)
        guard http.statusCode == 200 else {
            throw HTTPFailure(status: http.statusCode, message: Self.redact(Self.errorSummary(data), secret: apiKey))
        }
        if let parsed = PCM.parseWAV(data) {
            let pcm = parsed.sampleRate == PCM.sampleRate ? parsed.pcm : PCM.resampleMono(parsed.pcm, from: parsed.sampleRate, to: PCM.sampleRate)
            return (data, pcm)
        }
        throw CheckmateError.unavailable("OpenAI TTS returned unreadable audio.")
    }

    // MARK: Coach LLM (with CompanionTools execution)

    public func respond(
        systemPrompt: String,
        messages: [VoiceChatMessage],
        tools: [[String: Any]],
        effort: String = "minimal",
        mode: VoiceProviderMode = .auto,
        toolExecutor: ToolExecutor
    ) async throws -> VoiceCoachToolResult {
        try ensureLiveAllowed()
        var lastError: Error?
        var triedAny = false
        for provider in mode.orderedProviders {
            try Task.checkCancellation()
            guard let key = apiKey(for: provider) else { continue }
            if isCooledDown(provider) {
                lastError = VoiceFailure.serviceUnavailable
                continue
            }
            triedAny = true
            let gen = generation(for: provider)
            do {
                switch provider {
                case .gemini:
                    return try await respondGemini(apiKey: key, systemPrompt: systemPrompt, messages: messages, tools: tools, toolExecutor: toolExecutor)
                case .openai:
                    return try await respondOpenAI(apiKey: key, systemPrompt: systemPrompt, messages: messages, tools: tools, toolExecutor: toolExecutor)
                }
            } catch {
                let status = (error as? HTTPFailure)?.status
                tripCooldown(for: provider, expectedGen: gen, status: status, error: error)
                lastError = mapError(error, secret: key)
            }
        }
        if !triedAny && lastError == nil { throw VoiceFailure.noAPIKey }
        throw lastError ?? VoiceFailure.connectFailed
    }

    private func respondGemini(
        apiKey: String,
        systemPrompt: String,
        messages: [VoiceChatMessage],
        tools: [[String: Any]],
        toolExecutor: ToolExecutor
    ) async throws -> VoiceCoachToolResult {
        var contents: [[String: Any]] = messages.map { msg in
            ["role": msg.role == "assistant" ? "model" : "user", "parts": [["text": msg.text]]]
        }
        let declarations: [[String: Any]] = tools.compactMap { tool in
            guard let name = tool["name"] as? String else { return nil }
            var decl: [String: Any] = ["name": name, "description": tool["description"] as? String ?? ""]
            if let params = tool["parameters"] as? [String: Any] {
                decl["parameters"] = Self.sanitizeGeminiSchema(params)
            }
            return decl
        }
        let url = try makeURL("\(geminiBaseURL)/v1beta/models/\(Self.geminiCoachModel):generateContent")
        var totalInput: Int64 = 0, totalOutput: Int64 = 0
        for _ in 0..<6 {
            try Task.checkCancellation()
            var payload: [String: Any] = [
                "systemInstruction": ["parts": [["text": systemPrompt]]],
                "contents": contents
            ]
            if !declarations.isEmpty {
                payload["tools"] = [["functionDeclarations": declarations]]
            }
            var req = URLRequest(url: url, timeoutInterval: 30)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, http) = try await transport(req)
            guard http.statusCode == 200 else {
                throw HTTPFailure(status: http.statusCode, message: Self.redact(Self.errorSummary(data), secret: apiKey))
            }
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            if let usage = json["usageMetadata"] as? [String: Any] {
                totalInput += Int64(usage["promptTokenCount"] as? Int ?? 0)
                totalOutput += Int64(usage["candidatesTokenCount"] as? Int ?? 0)
            }
            let candidates = json["candidates"] as? [[String: Any]] ?? []
            let parts = (candidates.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            let calls = parts.compactMap { $0["functionCall"] as? [String: Any] }
            if calls.isEmpty {
                let reply = parts.compactMap { part -> String? in
                    if (part["thought"] as? Bool) == true { return nil }
                    return part["text"] as? String
                }.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                let tokens: UsageTokens? = (totalInput + totalOutput) > 0 ? UsageTokens(input: totalInput, output: totalOutput, total: totalInput + totalOutput) : nil
                return VoiceCoachToolResult(text: reply, provider: .gemini, model: Self.geminiCoachModel, tokens: tokens)
            }
            contents.append(["role": "model", "parts": parts])
            var responseParts: [[String: Any]] = []
            for call in calls {
                let name = call["name"] as? String ?? ""
                let args = call["args"] as? [String: Any] ?? [:]
                let toolOutput: [String: Any]
                do {
                    toolOutput = try await toolExecutor(name, args)
                } catch {
                    toolOutput = ["error": userFacingMessage(error, fallback: "Tool call failed.")] // not localized: tool output payload
                }
                responseParts.append([
                    "functionResponse": [
                        "name": name,
                        "response": toolOutput
                    ]
                ])
            }
            contents.append(["role": "user", "parts": responseParts])
        }
        throw CheckmateError.unavailable("Coach response exceeded maximum tool steps.") // not localized: internal provider diagnostic
    }

    private func respondOpenAI(
        apiKey: String,
        systemPrompt: String,
        messages: [VoiceChatMessage],
        tools: [[String: Any]],
        toolExecutor: ToolExecutor
    ) async throws -> VoiceCoachToolResult {
        var chatMessages: [[String: Any]] = [["role": "system", "content": systemPrompt]]
        chatMessages.append(contentsOf: messages.map { ["role": $0.role == "assistant" ? "assistant" : "user", "content": $0.text] })
        let openAITools: [[String: Any]] = tools.compactMap { tool in
            guard let name = tool["name"] as? String else { return nil }
            var fn: [String: Any] = ["name": name, "description": tool["description"] as? String ?? ""]
            if let params = tool["parameters"] as? [String: Any] { fn["parameters"] = params }
            return ["type": "function", "function": fn]
        }
        let url = try makeURL("\(openaiBaseURL)/v1/chat/completions")
        var totalInput: Int64 = 0, totalOutput: Int64 = 0
        for _ in 0..<6 {
            try Task.checkCancellation()
            var payload: [String: Any] = [
                "model": Self.openaiCoachModel,
                "messages": chatMessages
            ]
            if !openAITools.isEmpty { payload["tools"] = openAITools }
            var req = URLRequest(url: url, timeoutInterval: 30)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") // not localized: HTTP Authorization header
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, http) = try await transport(req)
            guard http.statusCode == 200 else {
                throw HTTPFailure(status: http.statusCode, message: Self.redact(Self.errorSummary(data), secret: apiKey))
            }
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            if let usage = json["usage"] as? [String: Any] {
                totalInput += Int64(usage["prompt_tokens"] as? Int ?? 0)
                totalOutput += Int64(usage["completion_tokens"] as? Int ?? 0)
            }
            let choices = json["choices"] as? [[String: Any]] ?? []
            let message = choices.first?["message"] as? [String: Any] ?? [:]
            let toolCalls = message["tool_calls"] as? [[String: Any]] ?? []
            if toolCalls.isEmpty {
                let reply = (message["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let tokens: UsageTokens? = (totalInput + totalOutput) > 0 ? UsageTokens(input: totalInput, output: totalOutput, total: totalInput + totalOutput) : nil
                return VoiceCoachToolResult(text: reply, provider: .openai, model: Self.openaiCoachModel, tokens: tokens)
            }
            chatMessages.append(message)
            for call in toolCalls {
                let callID = call["id"] as? String ?? UUID().uuidString
                let fn = call["function"] as? [String: Any] ?? [:]
                let name = fn["name"] as? String ?? ""
                let rawArgs = fn["arguments"] as? String ?? "{}"
                let args = (try? JSONSerialization.jsonObject(with: Data(rawArgs.utf8)) as? [String: Any]) ?? [:]
                let toolOutput: [String: Any]
                do {
                    toolOutput = try await toolExecutor(name, args)
                } catch {
                    toolOutput = ["error": userFacingMessage(error, fallback: "Tool call failed.")] // not localized: tool output payload
                }
                let encoded = (try? JSONSerialization.data(withJSONObject: toolOutput)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                chatMessages.append(["role": "tool", "tool_call_id": callID, "content": encoded])
            }
        }
        throw CheckmateError.unavailable("Coach response exceeded maximum tool steps.") // not localized: internal provider diagnostic
    }

    // MARK: Structured Lesson Translation

    public func translateLesson(
        source: LessonTranslation,
        locale: String,
        mode: VoiceProviderMode = .auto
    ) async throws -> (LessonTranslation, VoiceAPIProvider, String, UsageTokens?) {
        try ensureLiveAllowed()
        guard LessonLanguages.normalizedSelection(locale) == locale else {
            throw CheckmateError.invalid(String(localized: "Choose a valid language identifier.", bundle: .checkmate))
        }
        let encodedSource = try JSONEncoder().encode(source)
        let sourceJSON = String(data: encodedSource, encoding: .utf8) ?? "{}"
        let prompt = "Translate this Checkmate chess lesson JSON into locale \"\(locale)\" (\(LessonLanguages.name(locale))). Preserve all JSON keys, lessonID, sourceVersion, beat ids, board squares, algebraic notation, and piece symbols. Return ONLY valid JSON matching the exact input schema without markdown fences.\n\n\(sourceJSON)" // not localized: model prompt
        var lastError: Error?
        var triedAny = false
        for provider in mode.orderedProviders {
            try Task.checkCancellation()
            guard let key = apiKey(for: provider) else { continue }
            if isCooledDown(provider) {
                lastError = VoiceFailure.serviceUnavailable
                continue
            }
            triedAny = true
            let gen = generation(for: provider)
            do {
                let (rawText, model, tokens): (String, String, UsageTokens?)
                switch provider {
                case .gemini:
                    (rawText, model, tokens) = try await translateGemini(apiKey: key, prompt: prompt)
                case .openai:
                    (rawText, model, tokens) = try await translateOpenAI(apiKey: key, prompt: prompt)
                }
                let stripped = Self.stripCodeFences(rawText)
                let translated = try LessonTranslation.decode(Data(stripped.utf8))
                try translated.validate(against: source)
                return (translated, provider, model, tokens)
            } catch {
                let status = (error as? HTTPFailure)?.status
                tripCooldown(for: provider, expectedGen: gen, status: status, error: error)
                lastError = mapError(error, secret: key)
            }
        }
        if !triedAny && lastError == nil { throw VoiceFailure.noAPIKey }
        throw lastError ?? VoiceFailure.connectFailed
    }

    private func translateGemini(apiKey: String, prompt: String) async throws -> (String, String, UsageTokens?) {
        let payload: [String: Any] = [
            "contents": [["role": "user", "parts": [["text": prompt]]]],
            "generationConfig": [
                "temperature": 0,
                "responseMimeType": "application/json"
            ]
        ]
        let url = try makeURL("\(geminiBaseURL)/v1beta/models/\(Self.geminiCoachModel):generateContent")
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, http) = try await transport(req)
        guard http.statusCode == 200 else {
            throw HTTPFailure(status: http.statusCode, message: Self.redact(Self.errorSummary(data), secret: apiKey))
        }
        let text = try Self.extractGeminiText(from: data)
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let usage = json?["usageMetadata"] as? [String: Any]
        let input = Int64(usage?["promptTokenCount"] as? Int ?? 0)
        let output = Int64(usage?["candidatesTokenCount"] as? Int ?? 0)
        let tokens: UsageTokens? = (input + output) > 0 ? UsageTokens(input: input, output: output, total: input + output) : nil
        return (text, Self.geminiCoachModel, tokens)
    }

    private func translateOpenAI(apiKey: String, prompt: String) async throws -> (String, String, UsageTokens?) {
        let payload: [String: Any] = [
            "model": Self.openaiCoachModel,
            "temperature": 0,
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": "You are a precise chess lesson translator. Output only valid JSON matching the input structure."], // not localized: model prompt
                ["role": "user", "content": prompt]
            ]
        ]
        let url = try makeURL("\(openaiBaseURL)/v1/chat/completions")
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") // not localized: HTTP Authorization header
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, http) = try await transport(req)
        guard http.statusCode == 200 else {
            throw HTTPFailure(status: http.statusCode, message: Self.redact(Self.errorSummary(data), secret: apiKey))
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let choices = json["choices"] as? [[String: Any]] ?? []
        let content = (choices.first?["message"] as? [String: Any])?["content"] as? String ?? ""
        let usage = json["usage"] as? [String: Any]
        let input = Int64(usage?["prompt_tokens"] as? Int ?? 0)
        let output = Int64(usage?["completion_tokens"] as? Int ?? 0)
        let tokens: UsageTokens? = (input + output) > 0 ? UsageTokens(input: input, output: output, total: input + output) : nil
        return (content, Self.openaiCoachModel, tokens)
    }

    // MARK: Helpers

    private func apiKey(for provider: VoiceAPIProvider) -> String? {
        guard let raw = credentialProvider(provider)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return raw
    }

    private func makeURL(_ raw: String) throws -> URL {
        guard let url = URL(string: raw) else { throw URLError(.badURL) }
        return url
    }

    struct HTTPFailure: Error {
        let status: Int
        let message: String
    }

    private func mapError(_ error: Error, secret: String) -> Error {
        if error is CancellationError { return error }
        if let failure = error as? VoiceFailure { return failure }
        if let http = error as? HTTPFailure {
            switch http.status {
            case 401: return VoiceFailure.apiKeyRejected
            case 403: return VoiceFailure.accessRefused
            case 429: return VoiceFailure.rateLimited
            case 500...599: return VoiceFailure.serviceUnavailable
            default: return VoiceFailure.connectFailed
            }
        }
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .timedOut:
                return VoiceFailure.offline
            case .cancelled:
                return CancellationError()
            default:
                return VoiceFailure.connectFailed
            }
        }
        if let checkmate = error as? CheckmateError { return checkmate }
        return VoiceFailure.connectFailed
    }

    public static func redact(_ text: String, secret: String) -> String {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return text }
        return text.replacingOccurrences(of: trimmed, with: "[REDACTED]")
    }

    private static func errorSummary(_ data: Data) -> String {
        let s = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return s.count > 220 ? String(s.prefix(220)) + "…" : s
    }

    private static func extractGeminiText(from data: Data) throws -> String {
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let candidates = json?["candidates"] as? [[String: Any]] ?? []
        var pieces: [String] = []
        for candidate in candidates {
            let content = candidate["content"] as? [String: Any]
            let parts = content?["parts"] as? [[String: Any]] ?? []
            for part in parts {
                if (part["thought"] as? Bool) == true { continue }
                if let t = part["text"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pieces.append(t)
                }
            }
        }
        return pieces.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripCodeFences(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("```") {
            var lines = trimmed.components(separatedBy: "\n")
            if lines.count >= 2 {
                lines.removeFirst()
                if let last = lines.last, last.trimmingCharacters(in: .whitespacesAndNewlines) == "```" {
                    lines.removeLast()
                }
                trimmed = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return trimmed
    }

    private static func extractJSONTextField(from raw: String) -> String {
        let candidate = stripCodeFences(raw)
        if candidate.hasPrefix("{"),
           let data = candidate.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let text = obj["text"] as? String {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return candidate
    }

    private static func sanitizeGeminiSchema(_ schema: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in schema {
            if k == "additionalProperties" { continue }
            if let dict = v as? [String: Any] {
                out[k] = sanitizeGeminiSchema(dict)
            } else if let arr = v as? [[String: Any]] {
                out[k] = arr.map { sanitizeGeminiSchema($0) }
            } else {
                out[k] = v
            }
        }
        return out
    }

    public static func geminiVoiceName(for voice: String) -> String {
        switch voice.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "cedar", "ash", "echo": return "Charon" // not localized: Gemini prebuilt voice identifier
        case "marin", "alloy": return "Kore" // not localized: Gemini prebuilt voice identifier
        case "ballad", "sage": return "Aoede" // not localized: Gemini prebuilt voice identifier
        case "coral", "shimmer": return "Leda" // not localized: Gemini prebuilt voice identifier
        case "verse": return "Puck" // not localized: Gemini prebuilt voice identifier
        default: return "Kore" // not localized: Gemini prebuilt voice identifier
        }
    }

    public static func openAIVoiceName(for voice: String, model: String) -> String {
        let lower = voice.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let standard = ["alloy", "ash", "ballad", "coral", "echo", "fable", "nova", "onyx", "sage", "shimmer", "verse"]
        if standard.contains(lower) {
            if model == openaiTTSFallbackModel && !["alloy", "echo", "fable", "onyx", "nova", "shimmer"].contains(lower) {
                return "alloy"
            }
            return lower
        }
        switch lower {
        case "cedar": return "onyx"
        case "marin": return "nova"
        default: return "alloy"
        }
    }
}
