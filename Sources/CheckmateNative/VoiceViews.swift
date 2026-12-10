import SwiftUI
import CheckmateCore

/// A failure's cause and its one button (V-6, V-27). `retry` is what Try Again does here.
struct VoiceFailureNote: View {
    let failure: VoiceFailure
    let help: VoiceHelp
    let retry: () -> Void
    var body: some View {
        Text(failure.cause).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("voice-failure")
        if let action = failure.action {
            Button(action == .tryAgain ? UnifiedVerb.tryAgain.title : action.title) {
                help.perform(action, retry: retry)
            }.accessibilityIdentifier("voice-failure-action")
        }
    }
}

/// The practice drawer's voice coach (V-3, V-4, V-20): what the coach is for and Connect while it is off; its
/// conversation, a typed question, Stop Speaking and Disconnect while it is on.
struct VoiceCoachCard: View {
    enum Offer: Equatable { case connect, configureKeys }
    /// Connect when a compatible API key is configured; otherwise direct the learner to Settings ▸ Voice Coach (V-5).
    @MainActor static func offer(_ voice: VoiceCoach) -> Offer { voice.capability?.usable == false ? .configureKeys : .connect }
    @ObservedObject var voice: VoiceCoach
    let model: NativeModel
    @ObservedObject private var help: VoiceHelp
    init(voice: VoiceCoach, model: NativeModel) {
        self.voice = voice; self.model = model; _help = ObservedObject(wrappedValue: model.voiceHelp)
    }
    private var idle: Bool { voice.connection == .disconnected && voice.history.isEmpty }
    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: Metrics.smallGap) {
                Text("Voice Coach").sectionHeading()
                if idle {
                    Text("Ask about this game out loud or in writing, and the coach answers about the position on the board.").fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: Metrics.microGap) {
                        Text("“Why was my last move a mistake?”")
                        Text("“What should I be thinking about here?”")
                    }.font(.callout).foregroundStyle(.secondary)
                }
                let unavailable = voice.practiceVoiceUnavailability
                if voice.connected {
                    Text(voice.status).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    VoiceCoachControls(voice: voice, idPrefix: "voice", actions: [.init(id: "recheck", title: String(localized: "Check That Again", bundle: .checkmate)) { voice.recheck() }])
                } else if voice.connecting {
                    Text(voice.status).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    VoiceCoachControls(voice: voice, idPrefix: "voice")
                } else {
                    if let failure = voice.failure {
                        VoiceFailureNote(failure: failure, help: model.voiceHelp) { model.connectPracticeVoice() }
                    } else if !idle, voice.connection != .disconnected {
                        Text(voice.status).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    switch Self.offer(voice) {
                    case .configureKeys:
                        Text(VoiceUnavailability.apiKeyMissing.message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button(VoiceAction.openVoiceSettings.title) {
                            model.voiceHelp.perform(.openVoiceSettings) {}
                        }.accessibilityIdentifier("voice-open-settings")
                    case .connect:
                        VoiceCoachControls(voice: voice, idPrefix: "voice") { model.connectPracticeVoice() }.disabled(unavailable != nil)
                        if let unavailable {
                            Text(unavailable.message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if unavailable == nil || voice.connected {
                    TextField("Ask the Coach…", text: $help.draft).onSubmit { help.submit() }.disabled(voice.connecting).accessibilityIdentifier("voice-ask")
                }
                ForEach(Array(voice.history.reversed())) { entry in
                    VStack(alignment: .leading) {
                        Text(entry.role == "learner" ? String(localized: "You", bundle: .checkmate) : String(localized: "Coach", bundle: .checkmate)).font(.caption).foregroundStyle(.secondary)
                        Text(entry.text).textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Settings ▸ Voice Coach: Gravitas-style provider mode (Auto / Gemini / OpenAI), Keychain-backed API keys,
/// voice selection & preview, coach thinking depth, connection controls, and microphone settings.
struct VoiceSettingsContent: View {
    /// Converts a raw API model slug (e.g. `gemini-2.5-flash` or `gpt-4o-mini`) into a human-readable display name.
    static func modelDisplayName(_ slug: String) -> String {
        let trimmed = slug.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        let tokens = trimmed.split(separator: "-").map(String.init)
        guard tokens.count > 1 else { return trimmed }
        return tokens.map { token in
            let lower = token.lowercased()
            if lower == "gpt" { return "GPT" }
            if lower == "o1" || lower == "o3" || lower == "o4" || lower.hasPrefix("4o") { return lower }
            if lower.allSatisfy(\.isNumber) { return token }
            return token.prefix(1).uppercased() + token.dropFirst()
        }.joined(separator: " ")
    }

    /// The learner's level for an effort; nil for an effort only Advanced offers.
    static func thinking(effort: String) -> CoachThinking? { CoachThinking(rawValue: effort) }

    /// What this Mac still needs for voice, one line each; empty before the check or when a matching API key is saved.
    static func needs(_ capability: VoiceCapability?) -> [String] {
        guard let capability, !capability.usable else { return [] }
        switch capability.providerMode {
        case .auto:
            return [String(localized: "A Gemini or OpenAI API key saved in Voice Coach settings.", bundle: .checkmate)]
        case .gemini:
            return [String(localized: "A Gemini API key saved in Voice Coach settings.", bundle: .checkmate)]
        case .openai:
            return [String(localized: "An OpenAI API key saved in Voice Coach settings.", bundle: .checkmate)]
        }
    }

    @ObservedObject var session: GameSession
    @ObservedObject var voice: VoiceCoach
    /// Not observed here: only `MicLevelView` redraws at the meter's rate.
    let voiceAudio: VoiceAudio
    @ObservedObject var preview: VoicePreview
    let model: NativeModel

    @State private var advanced: Bool
    @State private var devices: [VoiceInputDevice] = []
    @State private var geminiDraft = ""
    @State private var openaiDraft = ""
    @State private var geminiHint: String?
    @State private var openaiHint: String?
    @State private var keyFeedback: String?

    init(session: GameSession, voice: VoiceCoach, voiceAudio: VoiceAudio, preview: VoicePreview, model: NativeModel) {
        self.session = session; self.voice = voice; self.voiceAudio = voiceAudio; self.preview = preview; self.model = model
        _advanced = State(initialValue: Self.thinking(effort: session.state.settings.coachReasoningEffort) == nil)
        _geminiHint = State(initialValue: VoiceProviderSecrets.shared.maskedHint(for: .gemini))
        _openaiHint = State(initialValue: VoiceProviderSecrets.shared.maskedHint(for: .openai))
    }

    private var activeMode: VoiceProviderMode {
        VoiceProviderMode(rawSetting: session.state.settings.voiceProviderMode)
    }

    private var providerSummary: String {
        let hasGemini = geminiHint != nil
        let hasOpenAI = openaiHint != nil
        switch activeMode {
        case .auto:
            if hasGemini && hasOpenAI {
                return String(localized: "Gemini ready · OpenAI automatic fallback", bundle: .checkmate)
            }
            if hasGemini {
                return String(localized: "Gemini ready (add an OpenAI key for automatic fallback)", bundle: .checkmate)
            }
            if hasOpenAI {
                return String(localized: "OpenAI ready (add a Gemini key to prefer Gemini first)", bundle: .checkmate)
            }
            return String(localized: "Add a Gemini or OpenAI API key below to enable Voice Coach and lesson translation.", bundle: .checkmate)
        case .gemini:
            return hasGemini
                ? String(localized: "Gemini ready", bundle: .checkmate)
                : String(localized: "Add a Gemini API key below to use Gemini mode.", bundle: .checkmate)
        case .openai:
            return hasOpenAI
                ? String(localized: "OpenAI ready", bundle: .checkmate)
                : String(localized: "Add an OpenAI API key below to use OpenAI mode.", bundle: .checkmate)
        }
    }

    private var providerReady: Bool {
        switch activeMode {
        case .auto: return geminiHint != nil || openaiHint != nil
        case .gemini: return geminiHint != nil
        case .openai: return openaiHint != nil
        }
    }

    private func reloadKeyHints() {
        geminiHint = VoiceProviderSecrets.shared.maskedHint(for: .gemini)
        openaiHint = VoiceProviderSecrets.shared.maskedHint(for: .openai)
        voice.refreshCapability()
    }

    private func saveKey(_ provider: VoiceAPIProvider) {
        let raw = provider == .gemini ? geminiDraft : openaiDraft
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try VoiceProviderSecrets.shared.save(trimmed, for: provider)
            if provider == .gemini { geminiDraft = "" } else { openaiDraft = "" }
            keyFeedback = provider == .gemini
                ? String(localized: "Saved Gemini API key in Keychain.", bundle: .checkmate)
                : String(localized: "Saved OpenAI API key in Keychain.", bundle: .checkmate)
            reloadKeyHints()
        } catch {
            keyFeedback = String(localized: "Could not save the API key in Keychain.", bundle: .checkmate)
        }
    }

    private func clearKey(_ provider: VoiceAPIProvider) {
        do {
            try VoiceProviderSecrets.shared.clear(for: provider)
            if provider == .gemini { geminiDraft = "" } else { openaiDraft = "" }
            keyFeedback = provider == .gemini
                ? String(localized: "Removed Gemini API key from Keychain.", bundle: .checkmate)
                : String(localized: "Removed OpenAI API key from Keychain.", bundle: .checkmate)
            reloadKeyHints()
        } catch {
            keyFeedback = String(localized: "Could not remove the API key from Keychain.", bundle: .checkmate)
        }
    }

    var body: some View {
        let settings = session.state.settings
        Section {
            Picker("Provider mode", selection: Binding(
                get: { settings.voiceProviderMode },
                set: { next in
                    var updated = session.state.settings
                    updated.voiceProviderMode = next
                    session.updateSettings(updated)
                    VoiceAPIClient.shared.clearCooldown()
                    voice.refreshCapability()
                }
            )) {
                ForEach(VoiceProviderMode.allCases, id: \.rawValue) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("voice-provider-mode")

            HStack(spacing: Metrics.smallGap) {
                (providerReady ? AppSymbol.done : AppSymbol.apiKey).image
                    .foregroundStyle(providerReady ? Color.accentColor : Color.secondary)
                Text(providerSummary)
                    .font(.callout)
                    .foregroundStyle(providerReady ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("voice-provider-status")

            VStack(alignment: .leading, spacing: Metrics.tightGap) {
                HStack(spacing: Metrics.smallGap) {
                    SecureField("Gemini API key (AIza…)", text: $geminiDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { saveKey(.gemini) }
                        .accessibilityIdentifier("voice-gemini-key-field")
                    Button("Save") { saveKey(.gemini) }
                        .disabled(geminiDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("voice-gemini-key-save")
                    if geminiHint != nil {
                        Button("Clear", role: .destructive) { clearKey(.gemini) }
                            .accessibilityIdentifier("voice-gemini-key-clear")
                    }
                }
                if let hint = geminiHint {
                    Text(String(localized: "Saved in Keychain: \(hint)", bundle: .checkmate))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("voice-gemini-key-hint")
                }
            }

            VStack(alignment: .leading, spacing: Metrics.tightGap) {
                HStack(spacing: Metrics.smallGap) {
                    SecureField("OpenAI API key (sk-…)", text: $openaiDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { saveKey(.openai) }
                        .accessibilityIdentifier("voice-openai-key-field")
                    Button("Save") { saveKey(.openai) }
                        .disabled(openaiDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("voice-openai-key-save")
                    if openaiHint != nil {
                        Button("Clear", role: .destructive) { clearKey(.openai) }
                            .accessibilityIdentifier("voice-openai-key-clear")
                    }
                }
                if let hint = openaiHint {
                    Text(String(localized: "Saved in Keychain: \(hint)", bundle: .checkmate))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("voice-openai-key-hint")
                }
            }

            if let feedback = keyFeedback {
                Text(feedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("voice-key-feedback")
            }
        } header: {
            Text("Voice provider")
        } footer: {
            Text("API keys are stored securely in your macOS Keychain and sent only to your chosen provider. In Auto mode, Checkmate uses Gemini first and falls back to OpenAI.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { reloadKeyHints() }

        Section("Speech") {
            Picker("Voice", selection: session.binding(\.coachVoice)) {
                ForEach(AppSettings.voices, id: \.self) { Text($0.capitalized).tag($0) }
            }
            if voice.connected && voice.activeVoice != settings.coachVoice {
                Text("Reconnect to use the selected voice.").font(.caption).foregroundStyle(.secondary)
            }
            Picker("Response language", selection: session.binding(\.voiceLanguage)) {
                ForEach(AppSettings.languages.keys.sorted(), id: \.self) { Text(AppSettings.languages[$0]!).tag($0) }
            }
            Slider(value: session.binding(\.voiceVolume), in: 0...1) { Text("Coach volume") }
            HStack(spacing: Metrics.smallGap) {
                Button(preview.playing ? String(localized: "Stop Preview", bundle: .checkmate) : String(localized: "Test Voice", bundle: .checkmate)) {
                    model.previewVoice()
                }
                .disabled(!providerReady && !preview.playing)
                .accessibilityIdentifier("coach-voice-preview")
                if !preview.status.isEmpty {
                    Text(preview.status).font(.caption).foregroundStyle(.secondary)
                }
            }
        }

        Section("Connection") {
            Text(voice.status)
            Text(voice.availability).foregroundStyle(.secondary)
            if let failure = voice.availabilityFailure {
                VoiceFailureNote(failure: failure, help: model.voiceHelp) { model.checkVoiceAvailability() }
            } else if let failure = voice.failure, !voice.connected, !voice.connecting {
                VoiceFailureNote(failure: failure, help: model.voiceHelp) { model.connectVoice() }
            }
            HStack(spacing: Metrics.smallGap) {
                Button("Check Availability") { model.checkVoiceAvailability() }
                    .disabled(voice.checkingAvailability || voice.connecting || voice.connected || !providerReady)
                VoiceCoachControls(voice: voice, idPrefix: "voice-settings") { model.connectVoice() }
                    .disabled(session.companionEnabled || (!providerReady && !voice.connected && !voice.connecting))
            }
            if session.companionEnabled {
                Text("Connect is off while Codex is connected to Checkmate. Turn off Allow Codex connections in Advanced ▸ Connections to use voice.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if voice.connected || voice.connecting {
                Text("Check Availability is off while the coach is connected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Toggle(VoiceConsent.autoConnectLabel, isOn: session.binding(\.voiceAutoConnect))
            Text("Voice stays off until you agree to send speech and positions to your chosen provider. After that, if this is on, Checkmate connects automatically at launch when a saved API key is ready.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        Section("Answers") {
            Toggle("Show Advanced Settings", isOn: $advanced).accessibilityIdentifier("coach-advanced")
            if advanced {
                Text(voice.selectedModel.isEmpty
                     ? String(localized: "Coach: chosen automatically for your active provider", bundle: .checkmate)
                     : String(localized: "Coach: chosen automatically · \(Self.modelDisplayName(voice.selectedModel))", bundle: .checkmate))
                    .foregroundStyle(.secondary)
                Picker("Reasoning effort", selection: session.binding(\.coachReasoningEffort)) {
                    ForEach(AppSettings.reasoningEfforts, id: \.self) { Text(CoachThinking.name(effort: $0)).tag($0) }
                }.accessibilityIdentifier("coach-reasoning-effort")
                Text("Longer thinking may take longer to answer and uses more API usage. Changes apply to the next answer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Picker("Thinking", selection: session.binding(\.coachReasoningEffort)) {
                    ForEach(CoachThinking.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                    if Self.thinking(effort: settings.coachReasoningEffort) == nil {
                        Text("Custom: \(CoachThinking.name(effort: settings.coachReasoningEffort))").tag(settings.coachReasoningEffort)
                    }
                }.accessibilityIdentifier("coach-thinking")
                Text(Self.thinking(effort: settings.coachReasoningEffort)?.detail ?? String(localized: "Chosen under Advanced.", bundle: .checkmate))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }

        Section {
            MicLevelView(voiceAudio: voiceAudio)
            Button("Test Microphone") { voice.testMicrophone() }.disabled(voice.connected || voice.connecting)
            if voice.connected || voice.connecting {
                Text("Disconnect the coach to test the microphone.").font(.caption).foregroundStyle(.secondary)
            }
            if let failure = voice.microphoneFailure {
                VoiceFailureNote(failure: failure, help: model.voiceHelp) { voice.testMicrophone() }
            }
            Toggle("Microphone", isOn: session.binding(\.voiceMicrophone))
            Picker("Input device", selection: session.binding(\.voiceInputDevice)) {
                Text("System default").tag("")
                ForEach(devices) { Text($0.name).tag($0.id) }
            }.disabled(!settings.voiceMicrophone).onAppear { devices = VoiceAudio.devices() }
            Picker("Spoken language", selection: session.binding(\.voiceInputLanguage)) {
                Text("Detect automatically").tag("auto")
                Text("Same as response language").tag("response")
            }.disabled(!settings.voiceMicrophone)
            if !settings.voiceMicrophone {
                Text("Turn on Microphone to choose a device and a spoken language.").font(.caption).foregroundStyle(.secondary)
            }
            Toggle("Allow the coach to play a move you ask for", isOn: session.binding(\.voiceAssistMoves))
        } header: {
            Text("Learner input")
        } footer: {
            Text("Where echo cancellation is available, speak to interrupt the coach; otherwise the microphone pauses while the coach speaks. Assisted moves require your spoken request.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The microphone meter: the one view that redraws at the meter's rate.
private struct MicLevelView: View {
    @ObservedObject var voiceAudio: VoiceAudio
    var body: some View { ProgressView(value: voiceAudio.level, total: 1).accessibilityLabel("Microphone input level") }
}

/// One line of a short voice conversation, as the network and training panels show it: "You: …" or "Coach: …".
struct VoiceTranscriptRow: View {
    let entry: VoiceHistory
    var body: some View {
        Text(entry.role == "learner"
             ? String(localized: "You: \(entry.text)", bundle: .checkmate, comment: "A line of the voice conversation the learner said")
             : String(localized: "Coach: \(entry.text)", bundle: .checkmate, comment: "A line of the voice conversation the coach said"))
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
    }
}
