import XCTest
import CheckmateCore
@testable import CheckmateDomain
@testable import CheckmateSupport
@testable import CheckmateContent
@testable import CheckmateApplication
@testable import CheckmateMacPlatform

/// D6: the voice selected in Settings is the one previewed via direct TTS, and a listening coach pauses while it plays.
@MainActor final class VoicePreviewTests: XCTestCase {
    func testPreviewMapsVoicesCleanlyForGeminiAndOpenAI() {
        XCTAssertEqual(VoiceAPIClient.geminiVoiceName(for: "marin"), "Kore")
        XCTAssertEqual(VoiceAPIClient.geminiVoiceName(for: "cedar"), "Charon")
        XCTAssertEqual(VoiceAPIClient.openAIVoiceName(for: "marin", model: VoiceAPIClient.openaiTTSModel), "nova")
        XCTAssertEqual(VoiceAPIClient.openAIVoiceName(for: "cedar", model: VoiceAPIClient.openaiTTSModel), "onyx")
        XCTAssertEqual(VoiceAPIClient.openAIVoiceName(for: "coral", model: VoiceAPIClient.openaiTTSFallbackModel), "alloy")
        XCTAssertFalse(VoicePreview.sample.isEmpty)
    }

    func testAutomationNeverPreviews() {
        let preview = VoicePreview(); var blockedAsked = false; preview.blocked = { blockedAsked = true; return nil }; preview.consented = { true }
        preview.play(voice: "marin", language: "English", model: VoiceAPIClient.geminiTTSModel, volume: 1)
        XCTAssertFalse(preview.playing); XCTAssertFalse(blockedAsked); XCTAssertEqual(preview.status, "Live voice previews are disabled during automation.")
    }

    func testNoPreviewWithoutConsent() {
        let preview = VoicePreview()
        preview.play(voice: "marin", language: "English", model: VoiceAPIClient.geminiTTSModel, volume: 1)
        XCTAssertFalse(preview.playing); XCTAssertEqual(preview.status, VoiceUnavailability.consentNeeded.message)
    }

    func testAListeningCoachPausesForAPreview() {
        XCTAssertTrue(VoiceCoach.listens(ready: true, idle: true, externalPlayback: false, microphoneOn: true, capturing: true, silent: false))
        XCTAssertFalse(VoiceCoach.listens(ready: true, idle: true, externalPlayback: true, microphoneOn: true, capturing: true, silent: false), "the coach heard the preview")
    }
}
