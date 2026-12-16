import DimmelaCore
import Foundation
import Testing

@Suite("Connection test state and fallback numbering")
struct ConnectionTestAndFallbackOrderTests {
    private func makeProfile(name: String, model: String = "m1", isFallback: Bool = false) -> ProviderProfile {
        ProviderProfile(
            name: name,
            provider: Provider(baseURL: "https://example.com/v1", model: model),
            isFallback: isFallback
        )
    }

    @Test("fallbackPosition excludes the active profile and numbers remaining Fallbacks in attempt order")
    func fallbackNumbering() {
        let p1 = makeProfile(name: "Primary", isFallback: true)
        let p2 = makeProfile(name: "NotFallback", isFallback: false)
        let p3 = makeProfile(name: "Second", isFallback: true)
        let p4 = makeProfile(name: "Third", isFallback: true)

        var profiles = ProviderProfiles(all: [p1, p2, p3, p4], selectedID: p1.id)
        #expect(profiles.fallbackPosition(of: p1.id) == nil)
        #expect(profiles.fallbackPosition(of: p2.id) == nil)
        #expect(profiles.fallbackPosition(of: p3.id) == 1)
        #expect(profiles.fallbackPosition(of: p4.id) == 2)

        // Reordering updates the fallback positions immediately.
        profiles.move(fromOffsets: IndexSet(integer: 3), toOffset: 2)
        #expect(profiles.fallbackPosition(of: p4.id) == 1)
        #expect(profiles.fallbackPosition(of: p3.id) == 2)
    }

    @Test("edits, key changes, or profile switches invalidate old results and ignore late completions")
    func testStateInvalidationAndStaleCompletion() {
        var profile = makeProfile(name: "OpenRouter", model: "model-a")
        var state = ConnectionTestState()

        let fp1 = ConnectionTestFingerprint(profile: profile, keyRevision: 0)
        let token1 = state.beginTest(for: fp1)
        #expect(state.isTesting)

        // Edit model while test 1 is still running -> invalidates and stops busy indicator.
        profile.provider.model = "model-b"
        let fp2 = ConnectionTestFingerprint(profile: profile, keyRevision: 0)
        state.invalidateIfChanged(fp2)
        #expect(!state.isTesting)
        #expect(state.outcome == nil)

        // Late completion of test 1 is ignored.
        let applied1 = state.complete(token: token1, outcome: .success(message: "old", elapsedSeconds: 0.4))
        #expect(!applied1)
        #expect(state.outcome == nil)

        // Start test 2, then start test 3 before test 2 finishes; test 3 finishes first, then test 2 finishes late.
        let token2 = state.beginTest(for: fp2)
        let token3 = state.beginTest(for: fp2)
        let applied3 = state.complete(token: token3, outcome: .success(message: "current", elapsedSeconds: 0.7))
        #expect(applied3)
        #expect(!state.isTesting)
        #expect(state.outcome == .success(message: "current", elapsedSeconds: 0.7))

        let applied2 = state.complete(token: token2, outcome: .failure(message: "stale error", elapsedSeconds: 2.1))
        #expect(!applied2)
        #expect(state.outcome == .success(message: "current", elapsedSeconds: 0.7))

        // Key change invalidates the completed result.
        let fp3 = ConnectionTestFingerprint(profile: profile, keyRevision: 1)
        state.invalidateIfChanged(fp3)
        #expect(state.outcome == nil)
    }
}
