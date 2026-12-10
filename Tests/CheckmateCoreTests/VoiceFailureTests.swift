import XCTest
import CheckmateCore
@testable import CheckmateDomain
@testable import CheckmateSupport
@testable import CheckmateContent
@testable import CheckmateApplication
@testable import CheckmateMacPlatform

/// V-6, V-7, V-22, V-5: every voice problem is one plain cause with one action, the coach's model is kept for a
/// day across launches, and voice without a configured API key is explained instead of failing.
@MainActor final class VoiceFailureTests: XCTestCase {
    func testEveryFailureHasOneCauseAndOneAction() {
        let jargon = ["MCP", "model access", "ply", "half-move", "Recheck", "HTTP", "token", "realtime", "Realtime", "method"]
        for failure in VoiceFailure.allCases {
            XCTAssertFalse(failure.cause.isEmpty, "\(failure)")
            XCTAssertTrue(failure.cause.hasSuffix("."), "\(failure): \(failure.cause)")
            for word in jargon {
                XCTAssertFalse(failure.cause.contains(word), "\(failure) says \(word): \(failure.cause)")
            }
            XCTAssertEqual(userFacingMessage(failure, fallback: ""), failure.cause)
        }
        XCTAssertEqual(Set(VoiceFailure.allCases.map(\.cause)).count, VoiceFailure.allCases.count, "each cause has its own words")
        XCTAssertEqual(Set(VoiceFailure.allCases.compactMap(\.action)), Set(VoiceAction.allCases), "every action is offered by some failure")
        let lastsHere: [VoiceFailure] = [.networkGame, .notHere]
        for failure in lastsHere { XCTAssertNil(failure.action, "\(failure) offers an action that cannot work here") }
        XCTAssertTrue(VoiceFailure.networkGame.cause.contains("once the game ends"), VoiceFailure.networkGame.cause)
        XCTAssertTrue(VoiceFailure.notHere.cause.contains("Return to"), VoiceFailure.notHere.cause)
        for failure in VoiceFailure.allCases where failure.action == nil {
            XCTAssertTrue(lastsHere.contains(failure), "\(failure) has no action")
        }
        for action in VoiceAction.allCases {
            XCTAssertEqual(action.title.split(separator: " ").filter { $0.first?.isLowercase == true }, [], "\(action.title) is in title case")
        }
        XCTAssertEqual(VoiceFailure.microphoneDenied.action, .openMicrophoneSettings)
        XCTAssertEqual(VoiceFailure.noAPIKey.action, .openVoiceSettings)
        XCTAssertEqual(VoiceFailure.apiKeyRejected.action, .openVoiceSettings)
        XCTAssertEqual(VoiceFailure.companionConnected.action, .openConnections)
        XCTAssertEqual(VoiceFailure.offline.action, .tryAgain)
    }

    func testAnyErrorMapsToOneFailure() {
        XCTAssertEqual(VoiceFailure.from(VoiceFailure.rateLimited), .rateLimited)
        XCTAssertEqual(VoiceFailure.from(VoiceFailure.apiKeyRejected), .apiKeyRejected)
        XCTAssertEqual(VoiceFailure.from(URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(VoiceFailure.from(CheckmateError.unavailable("Provider failed.")), .connectFailed)
        XCTAssertEqual(VoiceFailure.from(CheckmateError.unavailable("x"), fallback: .microphoneUnavailable), .microphoneUnavailable)
    }

    func testKnownRefusalsKeepTheirCause() {
        XCTAssertEqual(VoiceFailure.from(CheckmateError.invalid("SESSION_IN_USE")), .companionConnected)
        XCTAssertEqual(VoiceFailure.from(ProtocolFailure("SESSION_IN_USE", "Another Codex task is connected.")), .companionConnected)
        XCTAssertEqual(VoiceFailure.from(CheckmateError.invalid(FairnessPolicy.refusal)), .networkGame)
        XCTAssertEqual(VoiceFailure.from(CheckmateError.invalid("UNSUPPORTED_MODE")), .notHere)
        XCTAssertEqual(VoiceFailure.from(ProtocolFailure("UNSUPPORTED_MODE", "The voice coach connects only to a training game being played.")), .notHere)
        XCTAssertEqual(VoiceFailure.companionConnected.action, .openConnections)
        XCTAssertNil(VoiceFailure.networkGame.action)
        XCTAssertNil(VoiceFailure.notHere.action)
        XCTAssertEqual(VoiceFailure.consentNeeded.action, .tryAgain)
        XCTAssertEqual(VoiceFailure.from(CheckmateError.invalid("INVALID_ARGUMENT")), .connectFailed)
        XCTAssertEqual(VoiceFailure.from(URLError(.badServerResponse)), .connectFailed)
    }

    func testAConnectRefusedByCodexSaysSo() async throws {
        let s = try GameSession(engine: nil); s.state.settings.voiceConsent = true
        let v = try VoiceCoach(session: s); defer { v.disconnect() }
        v.automationAuthorizationFailure = CheckmateError.invalid("SESSION_IN_USE"); v.connect()
        for _ in 0..<300 where v.failure == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(v.failure, .companionConnected); XCTAssertEqual(v.connection, .failed(VoiceFailure.companionConnected.cause))
        v.automationAuthorizationFailure = CheckmateError.invalid("NETWORK_GAME"); v.connect()
        for _ in 0..<300 where v.failure != .networkGame { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(v.failure, .networkGame)
        v.automationAuthorizationFailure = VoiceFailure.consentNeeded; v.connect()
        for _ in 0..<300 where v.failure != .consentNeeded { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(v.failure, .consentNeeded)
    }

    func testOpenVoiceRefusalsNameTheirCause() throws {
        let s = try GameSession(engine: nil)
        s.setConnection(enabled: true, role: "coach")
        XCTAssertThrowsError(try s.openVoice()) { XCTAssertEqual(String(describing: $0), "SESSION_IN_USE") }
        s.setConnection(enabled: false, role: "coach"); s.suspendForReview()
        XCTAssertThrowsError(try s.openVoice()) { XCTAssertEqual(String(describing: $0), "UNSUPPORTED_MODE") }
    }

    func testThinkingLevelsNameTheirEffort() {
        XCTAssertEqual(CoachThinking.allCases.map(\.title), ["Quick", "Balanced", "Thorough"])
        XCTAssertEqual(CoachThinking.allCases.map(\.rawValue), ["minimal", "low", "high"])
        for level in CoachThinking.allCases { XCTAssertTrue(AppSettings.reasoningEfforts.contains(level.rawValue)) }
        XCTAssertEqual(CoachThinking.name(effort: "xhigh"), "Extra high")
        XCTAssertEqual(CoachThinking.name(effort: "medium"), "Medium")
        XCTAssertEqual(CoachThinking.name(effort: "low"), "Balanced")
    }

    // MARK: V-22: the chosen model is kept for a day, across launches

    private func cacheFile() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("voice-model-\(UUID().uuidString).json") }

    func testTheChosenModelIsKeptForADayAcrossLaunches() async throws {
        let file = cacheFile(); defer { try? FileManager.default.removeItem(at: file) }
        let date = Date(timeIntervalSince1970: 1000); var probes: [String] = []
        let first = VoiceModelSelection(storage: file)
        let chosen = try await first.resolve(effort: "minimal", now: date) { probes.append($0); return $0 == VoiceModelSelection.candidates[1] }
        XCTAssertEqual(chosen, VoiceModelSelection.candidates[1]); XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let next = VoiceModelSelection(storage: file)
        let cached = try await next.resolve(effort: "minimal", now: date.addingTimeInterval(3600)) { _ in XCTFail("probed again"); return false }
        XCTAssertEqual(cached, VoiceModelSelection.candidates[1])
        _ = try await VoiceModelSelection(storage: file).resolve(effort: "minimal", now: date.addingTimeInterval(VoiceModelSelection.cacheLifetime)) { probes.append($0); return true }
        XCTAssertEqual(probes, [VoiceModelSelection.candidates[0], VoiceModelSelection.candidates[1], VoiceModelSelection.candidates[0]])
        next.invalidate(); XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testASavedChoiceThatCannotBeTrustedIsProbedAgain() async throws {
        let file = cacheFile(); defer { try? FileManager.default.removeItem(at: file) }
        let date = Date(timeIntervalSince1970: 1000)
        for bad in [Data("not json".utf8), Data(#"{"model":"gpt-guessed","effort":"minimal","date":0}"#.utf8)] {
            try bad.write(to: file); var probes = 0
            let model = try await VoiceModelSelection(storage: file).resolve(effort: "minimal", now: date) { _ in probes += 1; return true }
            XCTAssertEqual(model, VoiceModelSelection.candidates[0]); XCTAssertEqual(probes, 1)
        }
    }

    func testNoModelIsAFailureWithAnAction() async {
        let selection = VoiceModelSelection()
        do { _ = try await selection.resolve(effort: "xhigh") { _ in false }; XCTFail("resolved") }
        catch { XCTAssertEqual(error as? VoiceFailure, .thinkingUnsupported) }
        do { _ = try await selection.resolve(effort: "minimal") { _ in false }; XCTFail("resolved") }
        catch { XCTAssertEqual(error as? VoiceFailure, .noModel) }
    }

    // MARK: The coach reports typed failures

    private func coach() throws -> (GameSession, VoiceCoach) {
        let session = try GameSession(engine: nil); session.state.settings.voiceMicrophone = false; session.state.settings.voiceConsent = true
        return (session, try VoiceCoach(session: session))
    }
    private func waitFor(_ what: String, _ condition: () -> Bool) async throws { try await poll(what, tries: 200, every: .milliseconds(10), condition) }

    func testAFailedConnectionKeepsItsFailureAndAction() async throws {
        let (_, voice) = try coach(); defer { voice.disconnect() }
        voice.automationAuthorizationFailure = CheckmateError.unavailable("Provider rejected request."); voice.connect()
        try await waitFor("the failure arrives") { !voice.connecting }
        XCTAssertEqual(voice.failure, .connectFailed)
        XCTAssertEqual(voice.connection, .failed(VoiceFailure.connectFailed.cause))
        voice.disconnect(); XCTAssertNil(voice.failure)
        voice.automationAuthorizationFailure = VoiceFailure.apiKeyRejected; voice.connect()
        try await waitFor("the failure arrives") { !voice.connecting }
        XCTAssertEqual(voice.failure, .apiKeyRejected); XCTAssertEqual(voice.status, VoiceFailure.apiKeyRejected.cause)
    }

    func testAMicrophoneProblemNamesItsAction() async throws {
        let (session, voice) = try coach(); session.state.settings.voiceMicrophone = true; voice.settingsChanged()
        voice.automationCaptureStart = { _ in throw VoiceFailure.microphoneDenied }; voice.testMicrophone()
        try await waitFor("the test fails") { voice.microphoneFailure != nil }
        XCTAssertEqual(voice.microphoneFailure, .microphoneDenied); XCTAssertEqual(voice.status, VoiceFailure.microphoneDenied.cause)
        voice.automationCaptureStart = { _ in }; voice.testMicrophone()
        try await waitFor("the test opens the microphone") { voice.microphoneFailure == nil }; voice.disconnect()
    }

    // MARK: V-5: voice without an API key is explained, never offered as working

    func testWithoutAPIKeyVoiceIsExplainedNotOffered() throws {
        let (_, voice) = try coach(); voice.voiceDouble = true; defer { voice.disconnect() }
        XCTAssertNil(voice.capability); XCTAssertNil(voice.practiceVoiceUnavailability)
        voice.refreshCapability { VoiceCapability(geminiConfigured: false, openaiConfigured: false, providerMode: .auto) }
        XCTAssertEqual(voice.capability?.usable, false)
        XCTAssertEqual(voice.practiceVoiceUnavailability, .apiKeyMissing)
        XCTAssertEqual(voice.trainingVoiceUnavailability, .apiKeyMissing)
        voice.connect(); XCTAssertEqual(voice.connection, .unavailable(.apiKeyMissing)); XCTAssertFalse(voice.connecting)
        XCTAssertFalse(VoiceUnavailability.apiKeyMissing.message.contains("MCP"))
        XCTAssertTrue(VoiceUnavailability.apiKeyMissing.message.contains("API key"))
        voice.refreshCapability { VoiceCapability(geminiConfigured: false, openaiConfigured: true, providerMode: .auto) }
        XCTAssertEqual(voice.capability?.usable, true); XCTAssertNil(voice.practiceVoiceUnavailability)
        voice.refreshCapability { VoiceCapability(geminiConfigured: true, openaiConfigured: false, providerMode: .openai) }
        XCTAssertEqual(voice.capability?.usable, false, "OpenAI mode requires an OpenAI key")
        voice.refreshCapability { VoiceCapability(geminiConfigured: true, openaiConfigured: false, providerMode: .gemini) }
        XCTAssertEqual(voice.capability?.usable, true)
    }
}
