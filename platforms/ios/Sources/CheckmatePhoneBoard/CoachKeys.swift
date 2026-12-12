import CheckmateContent
import Foundation
import Security
import SwiftUI

public func installPhoneCoachKeys() {
    VoiceCredentials.shared = PhoneVoiceKeychain.shared
}

/// Keychain store for the phone coach. Same service and account names as the Mac coach.
/// Tests pass `.memory` so they never write a keychain.
final class PhoneVoiceKeychain: VoiceCredentialStore, @unchecked Sendable {
    static let service = "com.lixiaolai.checkmate.voice"
    static let modeKey = "com.lixiaolai.checkmate.voiceProviderMode"
    static let shared = PhoneVoiceKeychain()

    enum Storage: Sendable {
        case keychain
        case memory
    }

    private let storage: Storage
    private let lock = NSLock()
    private var memory: [VoiceAPIProvider: String] = [:]

    init(storage: Storage = .keychain) {
        self.storage = storage
    }

    func apiKey(for provider: VoiceAPIProvider) -> String? {
        let stored = read(provider)
        return stored?.isEmpty == false ? stored : nil
    }

    func hasKey(for provider: VoiceAPIProvider) -> Bool {
        apiKey(for: provider) != nil
    }

    func maskedHint(for provider: VoiceAPIProvider) -> String? {
        VoiceCredentials.mask(apiKey(for: provider))
    }

    @discardableResult
    func save(_ rawKey: String, for provider: VoiceAPIProvider) throws -> Bool {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try clear(for: provider)
            return false
        }
        if case .memory = storage {
            lock.lock()
            memory[provider] = trimmed
            lock.unlock()
            return true
        }
        let account = accountName(provider)
        let data = Data(trimmed.utf8)
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account
        ]
        let updated = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let status = SecItemAdd(add as CFDictionary, nil)
            guard status == errSecSuccess else {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
            }
        } else if updated != errSecSuccess {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(updated))
        }
        return true
    }

    func clear(for provider: VoiceAPIProvider) throws {
        if case .memory = storage {
            lock.lock()
            memory.removeValue(forKey: provider)
            lock.unlock()
            return
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: accountName(provider)
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    private func accountName(_ provider: VoiceAPIProvider) -> String {
        switch provider {
        case .gemini: return "gemini_api_key"
        case .openai: return "openai_api_key"
        }
    }

    private func read(_ provider: VoiceAPIProvider) -> String? {
        if case .memory = storage {
            lock.lock()
            defer { lock.unlock() }
            return memory[provider]
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: accountName(provider),
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
        else { return nil }
        return text
    }
}

/// The form the phone shows for a Gemini or OpenAI key. The draft is cleared after a successful save.
@MainActor
final class CoachKeyEditor: ObservableObject {
    @Published var geminiDraft = ""
    @Published var openaiDraft = ""
    @Published var geminiHint: String?
    @Published var openaiHint: String?
    @Published var feedback: String?
    @Published var mode: VoiceProviderMode {
        didSet { defaults.set(mode.rawValue, forKey: PhoneVoiceKeychain.modeKey) }
    }

    private let secrets: PhoneVoiceKeychain
    private let defaults: UserDefaults

    init(secrets: PhoneVoiceKeychain = .shared, defaults: UserDefaults = .standard) {
        self.secrets = secrets
        self.defaults = defaults
        self.mode = VoiceProviderMode(rawSetting: defaults.string(forKey: PhoneVoiceKeychain.modeKey) ?? "auto")
        reload()
    }

    func reload() {
        geminiHint = secrets.maskedHint(for: .gemini)
        openaiHint = secrets.maskedHint(for: .openai)
    }

    func save(_ provider: VoiceAPIProvider) {
        let raw = provider == .gemini ? geminiDraft : openaiDraft
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            try secrets.save(raw, for: provider)
            if provider == .gemini { geminiDraft = "" } else { openaiDraft = "" }
            feedback = provider == .gemini ? "Saved the Gemini API key." : "Saved the OpenAI API key."
            reload()
        } catch {
            feedback = "Could not save the API key."
        }
    }

    func clear(_ provider: VoiceAPIProvider) {
        do {
            try secrets.clear(for: provider)
            if provider == .gemini { geminiDraft = "" } else { openaiDraft = "" }
            feedback = provider == .gemini ? "Removed the Gemini API key." : "Removed the OpenAI API key."
            reload()
        } catch {
            feedback = "Could not remove the API key."
        }
    }
}

struct CoachKeySettings: View {
    @StateObject private var editor: CoachKeyEditor
    @Environment(\.dismiss) private var dismiss

    init(editor: CoachKeyEditor = CoachKeyEditor()) {
        _editor = StateObject(wrappedValue: editor)
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Provider", selection: $editor.mode) {
                    ForEach(VoiceProviderMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("coach-provider-mode")
                keyRow(
                    title: "Gemini API key",
                    draft: $editor.geminiDraft,
                    hint: editor.geminiHint,
                    fieldID: "coach-gemini-key",
                    save: { editor.save(.gemini) },
                    clear: { editor.clear(.gemini) }
                )
                keyRow(
                    title: "OpenAI API key",
                    draft: $editor.openaiDraft,
                    hint: editor.openaiHint,
                    fieldID: "coach-openai-key",
                    save: { editor.save(.openai) },
                    clear: { editor.clear(.openai) }
                )
                if let feedback = editor.feedback {
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("coach-key-feedback")
                }
            }
            .navigationTitle("Coach keys")
            .toolbar {
                Button("Done") { dismiss() }
            }
        }
    }

    private func keyRow(
        title: String,
        draft: Binding<String>,
        hint: String?,
        fieldID: String,
        save: @escaping () -> Void,
        clear: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
            SecureField(title, text: draft)
                .textContentType(.password)
                .autocorrectionDisabled()
                .accessibilityIdentifier(fieldID)
                .onSubmit(save)
            HStack {
                Button("Save", action: save)
                    .disabled(draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier(fieldID + "-save")
                if hint != nil {
                    Button("Clear", role: .destructive, action: clear)
                        .accessibilityIdentifier(fieldID + "-clear")
                }
            }
            if let hint {
                Text("Saved: \(hint)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier(fieldID + "-hint")
            }
        }
    }
}
