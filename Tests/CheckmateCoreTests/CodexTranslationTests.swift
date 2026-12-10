import XCTest
import CheckmateTestSupport
import CheckmateCore
@testable import CheckmateDomain
@testable import CheckmateSupport
@testable import CheckmateContent
@testable import CheckmateMacPlatform

final class CodexTranslationTests: XCTestCase {
    func testStructuredAPITranslationParsesAndValidates() async throws {
        let source = LessonTranslation.source(library: try CourseLibrary(), index: 0)
        let sourceData = try JSONEncoder().encode(source)
        let sourceString = String(data: sourceData, encoding: .utf8)!
        let client = VoiceAPIClient(
            credentialProvider: { provider in provider == .gemini ? "gem-key-1234" : nil },
            transport: { request in
                let payload: [String: Any] = [
                    "candidates": [["content": ["parts": [["text": sourceString]]]]],
                    "usageMetadata": ["promptTokenCount": 80, "candidatesTokenCount": 40]
                ]
                return (try JSONSerialization.data(withJSONObject: payload), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            },
            allowInAutomation: true
        )
        let translator = APILessonTranslator(
            client: client,
            modeProvider: { .auto },
            translateHandler: { src, locale, mode in
                try await client.translateLesson(source: src, locale: locale, mode: mode)
            }
        )
        let result = try await translator.translate(source: source, locale: "fr", onUsage: { _, _, _ in })
        XCTAssertEqual(result.text, source)
        XCTAssertEqual(result.tokens?.total, 120)
        XCTAssertEqual(result.model, VoiceAPIClient.geminiCoachModel)
    }

    func testAccountStatusReportsConfiguredProvidersAndRefusesMissingKeys() async throws {
        let secrets = VoiceProviderSecrets(storage: .memory, environmentProvider: { [:] }, silentProvider: { true })
        let translator = APILessonTranslator(
            modeProvider: { .auto },
            credentials: secrets,
            translateHandler: { src, _, _ in (src, .gemini, VoiceAPIClient.geminiCoachModel, nil) }
        )
        do {
            _ = try await translator.accountStatus()
            XCTFail("Expected noAPIKey failure")
        } catch {
            XCTAssertEqual(error as? VoiceFailure, .noAPIKey)
        }
        try secrets.save("test-key-1234", for: .gemini)
        let status = try await translator.accountStatus()
        XCTAssertTrue(status.contains("Gemini"))
        XCTAssertTrue(status.contains("Actual charges"))
        XCTAssertFalse(status.contains("test-key-1234"))
    }

    func testLiveTranslationIsDisabledInAutomation() async throws {
        let source = LessonTranslation.source(library: try CourseLibrary(), index: 0)
        do {
            _ = try await APILessonTranslator().translate(source: source, locale: "fr", onUsage: { _, _, _ in })
            XCTFail("Expected automation guard")
        } catch {
            XCTAssertTrue(String(describing: error).contains("automation"))
        }
    }

    /// Translation is lesson work: its log lines go to the course category, never to voice.
    func testTranslationLogsUnderTheCourseCategory() throws {
        let file = Repository.url("Sources/CheckmateContent/CodexTranslation.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(source.contains("NativeLog.voice"), "translation logs under voice")
        XCTAssertTrue(source.contains("NativeLog.course"), "translation logs nothing under course")
    }
}
