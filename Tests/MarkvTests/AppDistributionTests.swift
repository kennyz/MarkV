import Foundation
import Testing
@testable import Markv

private actor CountingUpdateService: UpdateChecking {
    var calls = 0
    func latestRelease() async throws -> AppRelease {
        calls += 1
        throw UpdateCheckError.invalidResponse
    }
}

@Test func distributionCapabilitiesMatchBuildChannel() {
    #if MARKV_APP_STORE
    #expect(!AppDistribution.supportsGitHubUpdates)
    #else
    #expect(AppDistribution.supportsGitHubUpdates)
    #endif
    #expect(AppDistribution.privacyPolicyURL.scheme == "https")
}

@Test(.enabled(if: !AppDistribution.supportsGitHubUpdates)) @MainActor
func storeEditionCannotContactUpdateService() async {
    let suiteName = "MarkvStoreTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let updates = CountingUpdateService()
    let model = AppModel(defaults: defaults, restoreLastFolder: false, updateService: updates)
    await model.checkForUpdatesAutomatically()
    await model.checkForUpdates()
    #expect(await updates.calls == 0)
    #expect(model.updateStatus == .idle)
}
