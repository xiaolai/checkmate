import CheckmateContent
import CheckmateSupport
import Foundation
import Security

/// macOS Keychain-backed store for Gemini and OpenAI API keys (`service = "com.lixiaolai.checkmate.voice"`).
/// Environment fallback (`GEMINI_API_KEY` / `OPENAI_API_KEY`) is strictly skipped when `NativePolicy.silent` is active.
public final class VoiceProviderSecrets: VoiceCredentialStore, @unchecked Sendable {
    public static let service = "com.lixiaolai.checkmate.voice"
    public static let geminiAccount = "gemini_api_key"
    public static let openaiAccount = "openai_api_key"
    /// Keychain service used before the released identifier changed.
    static let previousService = "ai.xiaolai.checkmate.voice"

    /// Copies Gemini and OpenAI keys into the current service. The released app does this once; automation never touches the login keychain.
    public static func adoptPreviousKeychain() {
        guard Bundle.main.bundleIdentifier == "com.lixiaolai.checkmate" else { return }
        guard !NativePolicy.silent else { return }
        for account in [geminiAccount, openaiAccount] {
            copyGenericPassword(account: account, from: previousService, to: service)
        }
    }

    static func copyGenericPassword(account: String, from oldService: String, to newService: String) {
        let oldQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: oldService,
            kSecAttrAccount as String: account
        ]
        let newQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: newService,
            kSecAttrAccount as String: account
        ]
        if SecItemCopyMatching(newQuery as CFDictionary, nil) == errSecSuccess { return }
        var read = oldQuery
        read[kSecReturnData as String] = true
        read[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(read as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, !data.isEmpty else { return }
        var add = newQuery
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return }
        SecItemDelete(oldQuery as CFDictionary)
    }

    public enum StorageMode: Sendable {
        case keychain(service: String)
        case memory
    }

    public static let shared = VoiceProviderSecrets()

    private let storage: StorageMode
    private let environmentProvider: @Sendable () -> [String: String]
    private let silentProvider: @Sendable () -> Bool
    private let onKeyChanged: @Sendable (VoiceAPIProvider) -> Void
    private let lock = NSLock()
    private var memoryStore: [VoiceAPIProvider: String] = [:]

    public init(
        storage: StorageMode = .keychain(service: VoiceProviderSecrets.service),
        environmentProvider: @escaping @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment },
        silentProvider: @escaping @Sendable () -> Bool = { NativePolicy.silent },
        onKeyChanged: @escaping @Sendable (VoiceAPIProvider) -> Void = { VoiceAPIClient.shared.clearCooldown(for: $0) }
    ) {
        self.storage = storage
        self.environmentProvider = environmentProvider
        self.silentProvider = silentProvider
        self.onKeyChanged = onKeyChanged
    }

    public static func accountName(for provider: VoiceAPIProvider) -> String {
        switch provider {
        case .gemini: return geminiAccount
        case .openai: return openaiAccount
        }
    }

    public static func environmentVariable(for provider: VoiceAPIProvider) -> String {
        switch provider {
        case .gemini: return "GEMINI_API_KEY"
        case .openai: return "OPENAI_API_KEY"
        }
    }

    /// Reads the stored API key from Keychain (or in-memory store), falling back to process env when not silent.
    public func apiKey(for provider: VoiceAPIProvider) -> String? {
        if let stored = readStoredKey(for: provider), !stored.isEmpty {
            return stored
        }
        guard !silentProvider() else { return nil }
        let env = environmentProvider()
        if let fromEnv = env[Self.environmentVariable(for: provider)]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fromEnv.isEmpty {
            return fromEnv
        }
        return nil
    }

    public func hasKey(for provider: VoiceAPIProvider) -> Bool {
        apiKey(for: provider) != nil
    }

    public func hasStoredKey(for provider: VoiceAPIProvider) -> Bool {
        readStoredKey(for: provider) != nil
    }

    public func maskedHint(for provider: VoiceAPIProvider) -> String? {
        VoiceCredentials.mask(apiKey(for: provider))
    }

    public func isFromEnvironmentOnly(for provider: VoiceAPIProvider) -> Bool {
        !hasStoredKey(for: provider) && hasKey(for: provider)
    }

    @discardableResult
    public func save(_ rawKey: String, for provider: VoiceAPIProvider) throws -> Bool {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try clear(for: provider)
            return false
        }
        switch storage {
        case .memory:
            lock.lock()
            memoryStore[provider] = trimmed
            lock.unlock()
        case .keychain(let service):
            guard !silentProvider() else {
                lock.lock()
                memoryStore[provider] = trimmed
                lock.unlock()
                onKeyChanged(provider)
                return true
            }
            let account = Self.accountName(for: provider)
            let data = Data(trimmed.utf8)
            let baseQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ]
            let updateStatus = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if updateStatus == errSecItemNotFound {
                var addQuery = baseQuery
                addQuery[kSecValueData as String] = data
                addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
                let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
                guard addStatus == errSecSuccess else {
                    throw NSError(domain: NSOSStatusErrorDomain, code: Int(addStatus))
                }
            } else if updateStatus != errSecSuccess {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(updateStatus))
            }
        }
        onKeyChanged(provider)
        return true
    }

    public func clear(for provider: VoiceAPIProvider) throws {
        switch storage {
        case .memory:
            lock.lock()
            memoryStore.removeValue(forKey: provider)
            lock.unlock()
        case .keychain(let service):
            if silentProvider() {
                lock.lock()
                memoryStore.removeValue(forKey: provider)
                lock.unlock()
                onKeyChanged(provider)
                return
            }
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: Self.accountName(for: provider)
            ]
            let status = SecItemDelete(query as CFDictionary)
            if status != errSecSuccess && status != errSecItemNotFound {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
            }
        }
        onKeyChanged(provider)
    }

    private func readStoredKey(for provider: VoiceAPIProvider) -> String? {
        switch storage {
        case .memory:
            lock.lock()
            defer { lock.unlock() }
            return memoryStore[provider]
        case .keychain(let service):
            if silentProvider() {
                lock.lock()
                defer { lock.unlock() }
                return memoryStore[provider]
            }
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: Self.accountName(for: provider),
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne
            ]
            var result: AnyObject?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            guard status == errSecSuccess,
                  let data = result as? Data,
                  let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty
            else { return nil }
            return text
        }
    }
}
