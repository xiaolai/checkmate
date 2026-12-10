import Foundation
import CheckmateCore

/// Acceptance probe verifying live Gemini / OpenAI Voice API configuration & synthesis.
@main enum AcceptanceProbe {
    static func main() async {
        VoiceCredentials.shared = VoiceProviderSecrets.shared
        let args = Array(CommandLine.arguments.dropFirst())
        if args.contains("--localization") {
            await LocalizationProbe.run()
            return
        }
        var report: [String: Any] = [
            "microphoneUsed": false,
            "speakerUsed": false,
            "model": VoiceSessionConfiguration.model,
            "voice": "cedar",
            "language": "English",
            "humanAcceptance": false
        ]
        do {
            let gateway = VoiceGateway()
            let auth = try await gateway.authorize(mode: .auto)
            report["provider"] = auth.provider.rawValue
            let tts = try await VoiceAPIClient.shared.synthesize(text: VoicePreview.sample, voice: "cedar", language: "en", mode: .auto)
            report["ttsModel"] = tts.model
            report["pcmBytes"] = tts.pcm.count
            report["validWAV"] = PCM.isValidWAV(tts.wav)
            report["ok"] = PCM.isValidWAV(tts.wav) && !tts.pcm.isEmpty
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
