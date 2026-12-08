import CryptoKit
import Foundation
import Security
import Testing
@testable import SidebarCore

/// Switching from the "Sidebar Dev" build to the release app keeps everything: its data (encrypted with the dev
/// key file) and its settings (another bundle id's defaults). Made-up data in temporary folders only.
/// The Keychain tests run only with SIDEBAR_KEYCHAIN_TESTS=1 (they add and remove a throwaway login-Keychain item,
/// which can make macOS ask for a password): never in routine test runs.
let keychainTests = ProcessInfo.processInfo.environment["SIDEBAR_KEYCHAIN_TESTS"] == "1"

@MainActor @Suite(.serialized) struct MigrationTests {
  let dir = FileManager.default.temporaryDirectory.appending(path: "migrate-\(UUID().uuidString)")
  let service = "SidebarCoreTests-\(UUID().uuidString)" // a throwaway Keychain item, deleted after each test

  func sample() throws -> SidebarState {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    return SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
  }

  func deleteKeychainItem() {
    SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
  }

  @Test(.enabled(if: keychainTests)) func releaseBuildReadsWhatTheDevBuildSaved() throws {
    defer { deleteKeychainItem(); try? FileManager.default.removeItem(at: dir) }
    let devKey = dir.appending(path: "dev.key")
    let s = try sample(); s.select(spaceAt: 1)
    try Store(folder: dir, keys: FileKeys(url: devKey)).save(s.saved)

    let release = Store(folder: dir, keys: KeychainKeys(service: service, adopting: devKey))
    #expect(try release.load() == s.saved)
    #expect(FileManager.default.fileExists(atPath: devKey.path)) // the old key file is left in place
    // From now on the Keychain holds that key, even without the file.
    try FileManager.default.removeItem(at: devKey)
    #expect(try Store(folder: dir, keys: KeychainKeys(service: service, adopting: devKey)).load() == s.saved)
  }

  @Test(.enabled(if: keychainTests)) func withoutADevKeyAFreshKeyIsMade() throws {
    defer { deleteKeychainItem(); try? FileManager.default.removeItem(at: dir) }
    let keys = KeychainKeys(service: service, adopting: dir.appending(path: "dev.key"))
    let first = try keys.key()
    #expect(try keys.key() == first)
  }

  @Test func settingsCarryOverOnceAndNeverOverwrite() throws {
    let name = "SidebarCoreTests-\(UUID().uuidString)"
    let d = try #require(UserDefaults(suiteName: name))
    defer { d.removePersistentDomain(forName: name) }
    d.set("Kagi", forKey: "searchEngine") // already chosen in the new app
    DefaultsMigration.run(from: ["searchEngine": "DuckDuckGo", "archiveAfterHours": 24], into: d)
    #expect(d.string(forKey: "searchEngine") == "Kagi")
    #expect(d.integer(forKey: "archiveAfterHours") == 24)
    d.set(0, forKey: "archiveAfterHours")
    DefaultsMigration.run(from: ["archiveAfterHours": 24], into: d) // only once
    #expect(d.integer(forKey: "archiveAfterHours") == 0)
  }
}
