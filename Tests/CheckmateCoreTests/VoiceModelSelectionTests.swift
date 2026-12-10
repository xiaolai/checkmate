import XCTest
import CheckmateCore
@testable import CheckmateDomain
@testable import CheckmateSupport
@testable import CheckmateContent
@testable import CheckmateApplication
@testable import CheckmateMacPlatform

final class VoiceModelSelectionTests: XCTestCase {
    @MainActor func testNewestCacheRefreshEffortAndExpiry() async throws {
        let selection = VoiceModelSelection(), date = Date(timeIntervalSince1970: 1000)
        var probes: [String] = []
        let first = try await selection.resolve(effort: "minimal", now: date) { probes.append($0); return true }
        XCTAssertEqual(first, VoiceModelSelection.candidates[0])
        let cached = try await selection.resolve(effort: "minimal", now: date.addingTimeInterval(10)) { _ in XCTFail("Cache missed"); return false }
        XCTAssertEqual(cached, first)
        let fallback = try await selection.resolve(effort: "minimal", refresh: true, now: date) { probes.append($0); return $0 == VoiceModelSelection.candidates[1] }
        XCTAssertEqual(fallback, VoiceModelSelection.candidates[1])
        _ = try await selection.resolve(effort: "high", now: date) { probes.append($0); return true }
        _ = try await selection.resolve(effort: "high", now: date.addingTimeInterval(VoiceModelSelection.cacheLifetime)) { probes.append($0); return true }
        XCTAssertEqual(probes, [
            VoiceModelSelection.candidates[0],
            VoiceModelSelection.candidates[0],
            VoiceModelSelection.candidates[1],
            VoiceModelSelection.candidates[0],
            VoiceModelSelection.candidates[0]
        ])
        selection.invalidate()
        _ = try await selection.resolve(effort: "high", now: date) { probes.append($0); return true }
        XCTAssertEqual(probes.count, 6)
    }

    @MainActor func testFailuresAndCancellationDoNotCache() async throws {
        let selection = VoiceModelSelection()
        do { _ = try await selection.resolve(effort: "minimal") { _ in false }; XCTFail("Accepted unsupported models") } catch {}
        do { _ = try await selection.resolve(effort: "minimal") { _ in throw CancellationError() }; XCTFail("Swallowed cancellation") } catch is CancellationError {} catch { XCTFail("Wrong error") }
        var probes = 0
        _ = try await selection.resolve(effort: "minimal") { _ in probes += 1; return true }
        XCTAssertEqual(probes, 1)
    }
}
