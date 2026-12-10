import Foundation
import CheckmateCore

enum LocalizationProbe {
    static func run() async {
        var report: [String: Any] = [
            "locale": "zh-Hans",
            "voice": "cedar"
        ]
        do {
            let library = try CourseLibrary()
            let source = LessonTranslation.source(library: library, index: 0)
            let translator = APILessonTranslator()
            let translated = try await translator.translate(source: source, locale: "zh-Hans", onUsage: { _, _, _ in })
            report["translatedTitle"] = translated.text.title
            report["translationModel"] = translated.model
            if let beat = translated.text.beats.first {
                let recorder = APILessonRecorder()
                let recording = try await recorder.record(script: beat.speak, locale: "zh-Hans", voice: "cedar", onUsage: { _, _ in })
                report["recordingModel"] = recording.model
                report["recordingPCMBytes"] = recording.pcm.count
            }
            report["ok"] = true
        } catch {
            report["ok"] = false
            report["error"] = String(describing: error)
        }
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            print(text)
        }
    }
}
