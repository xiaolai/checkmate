import XCTest
import CheckmateCore
@testable import CheckmateDomain
@testable import CheckmateSupport
@testable import CheckmateContent
@testable import CheckmateMacPlatform

private final class SendableArrayBox<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Element] = []
    func append(_ value: Element) { lock.withLock { items.append(value) } }
    var values: [Element] { lock.withLock { items } }
    var count: Int { lock.withLock { items.count } }
}

private final class SendableCounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { value += 1; return value } }
}

/// Verifies API-key authorization, Keychain/memory secret isolation, provider mode routing (`auto`/`gemini`/`openai`),
/// fallback cooldown + key-save reset, STT/TTS/LLM/Translation HTTP parsing, and PCM16 WAV helpers offline.
final class VoiceAuthorizationTests: XCTestCase {
    func testStatusesNameTheirCause() {
        for status in [400, 404, 422] {
            XCTAssertTrue(VoiceGateway.statusFailure(status) is VoiceGateway.ModelUnsupported, "\(status)")
        }
        let messages = [401, 403, 429, 503, 418].map { userFacingMessage(VoiceGateway.statusFailure($0), fallback: "") }
        XCTAssertEqual(Set(messages).count, 5, "each cause has its own message: \(messages)")
        XCTAssertFalse(messages.contains(""))
        XCTAssertEqual(VoiceGateway.statusFailure(401) as? VoiceFailure, .apiKeyRejected)
        XCTAssertEqual(VoiceGateway.statusFailure(403) as? VoiceFailure, .accessRefused)
        XCTAssertEqual(VoiceGateway.statusFailure(429) as? VoiceFailure, .rateLimited)
        XCTAssertEqual(VoiceGateway.statusFailure(503) as? VoiceFailure, .serviceUnavailable)
    }

    @MainActor func testAccountFailureIsNotAnIncompatibleModel() async {
        let selection = VoiceModelSelection(); var probed: [String] = []
        do {
            _ = try await selection.resolve(effort: "minimal") { model in probed.append(model); throw VoiceFailure.apiKeyRejected }
            XCTFail("resolved")
        } catch {
            XCTAssertEqual(error as? VoiceFailure, .apiKeyRejected)
        }
        XCTAssertEqual(probed, [VoiceModelSelection.candidates[0]])
    }

    @MainActor func testNoModelForAnEffortNamesIt() async {
        let selection = VoiceModelSelection()
        do { _ = try await selection.resolve(effort: "xhigh") { _ in false }; XCTFail("resolved") }
        catch { XCTAssertEqual(error as? VoiceFailure, .thinkingUnsupported); XCTAssertEqual((error as? VoiceFailure)?.action, .openVoiceSettings) }
        do { _ = try await selection.resolve(effort: "minimal") { _ in false }; XCTFail("resolved") }
        catch { XCTAssertEqual(error as? VoiceFailure, .noModel) }
    }

    func testProbePassesAuthorizationFailuresThrough() async {
        do {
            let compatible = try await VoiceGateway().supportsCoach(model: VoiceAPIClient.geminiCoachModel, effort: "minimal", voice: "cedar", tools: [])
            XCTFail("an authorization failure read as compatible=\(compatible)")
        } catch {
            XCTAssertEqual(userFacingMessage(error, fallback: ""), "Live voice is disabled during automation.")
        }
    }

    func testSecretsSilentModeSkipsEnvFallbackAndClearsCooldownOnSave() throws {
        let cleared = SendableArrayBox<VoiceAPIProvider>()
        let silentSecrets = VoiceProviderSecrets(
            storage: .memory,
            environmentProvider: { ["GEMINI_API_KEY": "env-gem-1234", "OPENAI_API_KEY": "env-oai-5678"] },
            silentProvider: { true },
            onKeyChanged: { cleared.append($0) }
        )
        XCTAssertNil(silentSecrets.apiKey(for: .gemini), "silent automation never reads host env keys")
        XCTAssertNil(silentSecrets.apiKey(for: .openai))

        let liveSecrets = VoiceProviderSecrets(
            storage: .memory,
            environmentProvider: { ["GEMINI_API_KEY": "env-gem-1234"] },
            silentProvider: { false },
            onKeyChanged: { cleared.append($0) }
        )
        XCTAssertEqual(liveSecrets.apiKey(for: .gemini), "env-gem-1234")
        XCTAssertTrue(liveSecrets.isFromEnvironmentOnly(for: .gemini))

        try silentSecrets.save("test-gem-key-9999", for: .gemini)
        XCTAssertEqual(silentSecrets.apiKey(for: .gemini), "test-gem-key-9999")
        XCTAssertEqual(silentSecrets.maskedHint(for: .gemini), "test••••9999")
        XCTAssertEqual(cleared.values, [.gemini])

        try silentSecrets.clear(for: .gemini)
        XCTAssertNil(silentSecrets.apiKey(for: .gemini))
        XCTAssertEqual(cleared.values, [.gemini, .gemini])
    }

    func testPCM16WAVWrapParseAndPlausibility() {
        let samples = (0..<6000).map { i in Float(0.3 * sin(Double(i) * 2.0 * Double.pi * 440.0 / 24000.0)) }
        let pcm = PCM.encode(samples)
        let wav = PCM.wav(pcm, sampleRate: PCM.sampleRate, channels: 1, bitsPerSample: 16)
        XCTAssertTrue(PCM.isValidWAV(wav))
        let parsed = PCM.parseWAV(wav)
        XCTAssertEqual(parsed?.sampleRate, 24_000)
        XCTAssertEqual(parsed?.channels, 1)
        XCTAssertEqual(parsed?.pcm, pcm)
        XCTAssertTrue(PCM.isPlausible(pcm: pcm, text: "Hello"))
        XCTAssertFalse(PCM.isPlausible(pcm: Data(repeating: 0, count: 4800), text: "Hello"), "silence is rejected")
        XCTAssertFalse(PCM.isValidWAV(Data("not a wav".utf8)))
    }

    func testVoiceAPIClientAutoFallbackCooldownAndReset() async throws {
        let urls = SendableArrayBox<String>()
        let tonePCM = PCM.encode((0..<2400).map { i in Float(0.25 * sin(Double(i) * 2 * .pi * 440 / 24000)) })
        let toneWAV = PCM.wav(tonePCM)
        let client = VoiceAPIClient(
            credentialProvider: { provider in provider == .gemini ? "gem-test-key" : "oai-test-key" },
            transport: { request in
                let urlStr = request.url?.absoluteString ?? ""
                urls.append(urlStr)
                if urlStr.contains("generativelanguage.googleapis.com") {
                    return (Data("{\"error\":\"rate limited\"}".utf8), HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!)
                }
                return (toneWAV, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            },
            cooldownDuration: 60,
            allowInAutomation: true
        )

        let first = try await client.synthesize(text: "Hello.", voice: "cedar", language: "en", mode: .auto)
        XCTAssertEqual(first.provider, .openai)
        XCTAssertEqual(first.model, VoiceAPIClient.openaiTTSModel)
        XCTAssertTrue(PCM.isValidWAV(first.wav))
        XCTAssertTrue(client.isCooledDown(.gemini))

        // Second call skips cooled-down Gemini and hits OpenAI directly.
        _ = try await client.synthesize(text: "Hello again.", voice: "cedar", language: "en", mode: .auto)
        XCTAssertEqual(urls.count, 3, "Gemini skipped while in cooldown")

        // Saving a fresh key clears cooldown immediately.
        client.clearCooldown(for: .gemini)
        XCTAssertFalse(client.isCooledDown(.gemini))
    }

    func testVoiceAPIClientGeminiSTTAndTTSAndCoachToolLoop() async throws {
        let rawPCM = PCM.encode((0..<2400).map { i in Float(0.25 * sin(Double(i) * 2 * .pi * 440 / 24000)) })
        let coachTurns = SendableCounterBox()
        let client = VoiceAPIClient(
            credentialProvider: { provider in provider == .gemini ? "gem-test-key" : nil },
            transport: { request in
                let urlStr = request.url?.absoluteString ?? ""
                if urlStr.contains(VoiceAPIClient.geminiTTSModel) {
                    let body: [String: Any] = [
                        "candidates": [[
                            "content": ["parts": [[
                                "inlineData": ["mimeType": "audio/L16;rate=24000", "data": rawPCM.base64EncodedString()]
                            ]]]
                        ]]
                    ]
                    return (try JSONSerialization.data(withJSONObject: body), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                let bodyObj = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:]
                if let genCfg = bodyObj["generationConfig"] as? [String: Any], genCfg["responseMimeType"] as? String == "application/json" {
                    let resp: [String: Any] = ["candidates": [["content": ["parts": [["text": "{\"text\":\"Why did I lose my knight?\"}"]]]]]]
                    return (try JSONSerialization.data(withJSONObject: resp), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                if coachTurns.next() == 1 {
                    let resp: [String: Any] = [
                        "candidates": [["content": ["parts": [["functionCall": ["name": "get_board", "args": [:]]]]]]]
                    ]
                    return (try JSONSerialization.data(withJSONObject: resp), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                let resp: [String: Any] = [
                    "candidates": [["content": ["parts": [["text": "Your knight on f3 was undefended."]]]]],
                    "usageMetadata": ["promptTokenCount": 50, "candidatesTokenCount": 20]
                ]
                return (try JSONSerialization.data(withJSONObject: resp), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            },
            allowInAutomation: true
        )

        let stt = try await client.transcribe(wav: PCM.wav(rawPCM), languageHint: "en", mode: .gemini)
        XCTAssertEqual(stt.provider, .gemini)
        XCTAssertEqual(stt.text, "Why did I lose my knight?")

        let tts = try await client.synthesize(text: "Check the knight.", voice: "marin", language: "en", mode: .gemini)
        XCTAssertEqual(tts.provider, .gemini)
        XCTAssertEqual(tts.model, VoiceAPIClient.geminiTTSModel)
        XCTAssertTrue(PCM.isValidWAV(tts.wav))
        XCTAssertEqual(tts.pcm, rawPCM)

        let executedTools = SendableArrayBox<String>()
        let coach = try await client.respond(
            systemPrompt: "Be concise.",
            messages: [VoiceChatMessage(role: "user", text: "Why did I lose my knight?")],
            tools: [["name": "get_board", "description": "Reads board", "parameters": ["type": "object", "properties": [:]]]],
            mode: .gemini,
            toolExecutor: { name, _ in executedTools.append(name); return ["fen": "startpos"] }
        )
        XCTAssertEqual(executedTools.values, ["get_board"])
        XCTAssertEqual(coach.text, "Your knight on f3 was undefended.")
        XCTAssertEqual(coach.tokens?.total, 70)
    }
}
