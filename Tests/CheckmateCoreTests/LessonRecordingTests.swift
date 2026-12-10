import CheckmateTestSupport
import XCTest
import CheckmateCore
@testable import CheckmateDomain
@testable import CheckmateSupport
@testable import CheckmateContent

private final class RecordingUsageFixture: @unchecked Sendable {
    private let lock = NSLock(); private var values: [(String, UsageTokens?)] = []
    func add(_ id: String, _ tokens: UsageTokens?) { lock.lock(); values.append((id, tokens)); lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return values.count }
}

final class LessonRecordingTests: XCTestCase {
    func testSuccessfulRecorderValidatesAndReturnsPCM() async throws {
        let usage = RecordingUsageFixture()
        let pcm = plausibleLessonPCM("Hello.", seconds: 0.5)
        let recorder = APILessonRecorder(synthesizer: { _, _, _, _ in
            VoiceTTSResult(wav: PCM.wav(pcm), pcm: pcm, provider: .gemini, model: VoiceAPIClient.geminiTTSModel)
        })
        let result = try await recorder.record(script: "Hello.", locale: "en", voice: "cedar", onUsage: { usage.add($0, $1) })
        XCTAssertEqual(result.pcm, pcm)
        XCTAssertEqual(result.model, VoiceAPIClient.geminiTTSModel)
        XCTAssertEqual(usage.count, 1)
    }

    func testValidationRejectsEmptyOddSilentOversizedAndMismatchedClips() {
        let pcm = plausibleLessonPCM("Hello.", seconds: 0.5)
        XCTAssertThrowsError(try LessonRecording.validate(pcm: Data(), transcript: "Hello.", script: "Hello.", locale: "en"))
        XCTAssertThrowsError(try LessonRecording.validate(pcm: Data([1, 2, 3]), transcript: "Hello.", script: "Hello.", locale: "en"))
        XCTAssertThrowsError(try LessonRecording.validate(pcm: Data(repeating: 0, count: 12_000), transcript: "Hello.", script: "Hello.", locale: "en"))
        XCTAssertThrowsError(try LessonRecording.validate(pcm: pcm, transcript: "Different text.", script: "Hello.", locale: "en"))
        XCTAssertThrowsError(try LessonRecording.validate(pcm: pcm, transcript: String(repeating: "x", count: LessonRecording.maximumTranscriptBytes + 1), script: "Hello.", locale: "en"))
        XCTAssertNoThrow(try LessonRecording.validate(pcm: pcm, transcript: "Hello.", script: "Hello.", locale: "en"))
    }

    func testAcceptedModelsMatchGeminiAndOpenAITTS() {
        XCTAssertTrue(LessonRecording.acceptedModel(VoiceAPIClient.geminiTTSModel))
        XCTAssertTrue(LessonRecording.acceptedModel(VoiceAPIClient.openaiTTSModel))
        XCTAssertTrue(LessonRecording.acceptedModel(VoiceAPIClient.openaiTTSFallbackModel))
        XCTAssertFalse(LessonRecording.acceptedModel("unknown-model"))
    }

    func testInvalidLanguageOrVoiceRejected() async {
        let recorder = APILessonRecorder(synthesizer: { _, _, _, _ in
            XCTFail("Should reject before calling synthesizer")
            throw VoiceFailure.connectFailed
        })
        do {
            _ = try await recorder.record(script: "Hello.", locale: "fr-XX", voice: "cedar", onUsage: { _, _ in })
            XCTFail("Expected invalid locale rejection")
        } catch {
            XCTAssertEqual(String(describing: error), "Invalid recording language or voice.")
        }
        do {
            _ = try await recorder.record(script: "Hello.", locale: "fr", voice: "unknown", onUsage: { _, _ in })
            XCTFail("Expected invalid voice rejection")
        } catch {
            XCTAssertEqual(String(describing: error), "Invalid recording language or voice.")
        }
    }

    func testLiveRecorderIsDisabledInAutomation() async {
        do {
            _ = try await APILessonRecorder().record(script: "Hello.", locale: "en", voice: "cedar", onUsage: { _, _ in })
            XCTFail("Expected disabled live transport")
        } catch {
            XCTAssertTrue(String(describing: error).contains("automation"))
        }
    }
}
