import CheckmateAssets
import CheckmateDomain
import CheckmateSupport
import Foundation

/// Picks the first voice coach model accepted for the learner's thinking level, and keeps that choice for a day (V-22).
@MainActor public final class VoiceModelSelection {
    public nonisolated static let candidates = [VoiceAPIClient.geminiCoachModel, VoiceAPIClient.openaiCoachModel]
    public nonisolated static let cacheLifetime: TimeInterval = 24 * 60 * 60

    private struct Cache: Codable { let model: String, effort: String, date: Date }

    public var storage: URL?
    private var cached: Cache?

    public init(storage: URL? = nil) {
        self.storage = storage
        self.cached = storage.flatMap(Self.read)
    }

    public static func defaultStorage(dataDirectory: URL) -> URL {
        dataDirectory.appendingPathComponent("voice-model.json")
    }

    public func resolve(effort: String, refresh: Bool = false, now: Date = Date(), probe: (String) async throws -> Bool) async throws -> String {
        let normalized = VoiceSessionConfiguration.normalizedEffort(effort)
        if !refresh, let cached, cached.effort == normalized, Self.candidates.contains(cached.model), now.timeIntervalSince(cached.date) < Self.cacheLifetime {
            return cached.model
        }
        for model in Self.candidates {
            if try await probe(model) {
                let entry = Cache(model: model, effort: normalized, date: now)
                cached = entry
                write(entry)
                return model
            }
        }
        throw normalized == VoiceSessionConfiguration.defaultEffort ? VoiceFailure.noModel : VoiceFailure.thinkingUnsupported
    }

    public func invalidate() {
        cached = nil
        if let storage { try? FileManager.default.removeItem(at: storage) }
    }

    private static func read(_ url: URL) -> Cache? {
        guard let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(Cache.self, from: data),
              candidates.contains(entry.model),
              AppSettings.reasoningEfforts.contains(entry.effort)
        else { return nil }
        return entry
    }

    private func write(_ entry: Cache) {
        guard let storage else { return }
        try? FileManager.default.createDirectory(at: storage.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(entry) {
            try? data.write(to: storage, options: .atomic)
        }
    }
}
