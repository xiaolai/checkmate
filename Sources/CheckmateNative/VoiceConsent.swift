import AppKit
import CheckmateSupport
import CheckmateCore

/// The learner's answer to the voice consent sheet: connect (and whether to connect again at launch), or not now.
enum VoiceConsentAnswer: Equatable { case cancel, connect(autoConnect: Bool) }

/// The one-time question before the voice coach first reaches Gemini or OpenAI, by Connect, Read Aloud, Preview or Check
/// availability (V-1): what is sent, to whom, using whose API key, and when the microphone listens.
@MainActor enum VoiceConsent {
    /// The About pane's sentence, so the two never disagree.
    static let sentToOpenAI = String(localized: "When the voice coach is connected, what you say and the current position are sent to your chosen AI voice provider (Gemini or OpenAI) using your saved API key.", bundle: .checkmate)
    static let explanation = Sentences.join(sentToOpenAI, String(localized: "Keys are stored securely in your macOS Keychain. The microphone is on only while the voice coach is connected; disconnect it at any time.", bundle: .checkmate))
    static let autoConnectLabel = String(localized: "Connect voice coach on launch", bundle: .checkmate)

    /// Shows the question as a sheet on the front window (or as a window when there is none) and replies once.
    static func ask(autoConnect: Bool, reply: @escaping (VoiceConsentAnswer) -> Void) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Use the voice coach with Gemini or OpenAI?", bundle: .checkmate)
        alert.informativeText = explanation
        let connect = alert.addButton(withTitle: String(localized: "Agree", bundle: .checkmate))
        connect.setAccessibilityIdentifier("voice-consent-connect")
        let cancel = alert.addButton(withTitle: String(localized: "Cancel", bundle: .checkmate))
        cancel.setAccessibilityIdentifier("voice-consent-cancel")
        alert.showsSuppressionButton = true
        if let box = alert.suppressionButton {
            box.title = autoConnectLabel
            box.state = autoConnect ? .on : .off
            box.setAccessibilityIdentifier("voice-consent-auto")
        }
        let answer: (NSApplication.ModalResponse) -> Void = { response in
            reply(response == .alertFirstButtonReturn ? .connect(autoConnect: alert.suppressionButton?.state == .on) : .cancel)
        }
        alert.present(on: NSApp.keyWindow ?? NSApp.mainWindow, then: answer)
    }
}
