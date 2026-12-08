import CryptoKit
import Foundation
import Testing
@testable import SidebarCore

private struct FixedKey: KeyProvider {
  let k = SymmetricKey(data: Data(repeating: 7, count: 32))
  func key() throws -> SymmetricKey { k }
}

@MainActor @Suite struct StoreTests {
  let dir = FileManager.default.temporaryDirectory.appending(path: "store-\(UUID().uuidString)")
  var store: Store { Store(folder: dir, keys: FixedKey()) }

  func sample() throws -> SidebarState {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    return SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
  }

  @Test func firstLaunchHasNothingSaved() throws {
    #expect(try store.load() == nil)
  }

  @Test func roundTripsEverythingTheUserChanged() throws {
    let s = try sample()
    s.select(spaceAt: 1); s.toggleFolder("docs"); s.selectedTab = "f"; s.close("f")
    try store.save(s.saved)
    let back = SidebarState(saved: try #require(try store.load()))
    #expect(back.saved == s.saved)
    #expect(back.space?.title == "Personal" && back.archive.map(\.tab.title) == ["Recipes"])
    back.undoClose() // the archive still works after a restart
    #expect(back.space?.today.map(\.title) == ["Recipes"])
  }

  @Test func resetEverythingTrashesTheSavesAndTheirBackups() throws {
    try store.save(try sample().saved)
    let bin = dir.appending(path: "Trash-\(UUID().uuidString)") // stands in for the Trash
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    var trashed: [String] = []
    try store.trashSaved { url in trashed.append(url.lastPathComponent); try FileManager.default.moveItem(at: url, to: bin.appending(path: url.lastPathComponent)) }
    #expect(trashed == ["state.bin", "Backups"])
    #expect(try store.load() == nil) // nothing left to fall back to: the next launch is a first run
    #expect(FileManager.default.fileExists(atPath: bin.appending(path: "Backups").path)) // moved, not deleted
    try store.trashSaved { _ in Issue.record("nothing left to trash") }
  }

  @Test func resetEverythingClearsSettingsButNotTheOneTimeCarryOver() throws {
    let name = "SidebarCoreTests-\(UUID().uuidString)"
    let d = try #require(UserDefaults(suiteName: name))
    defer { d.removePersistentDomain(forName: name) }
    DefaultsMigration.run(from: ["searchEngine": "Kagi"], into: d)
    d.set(true, forKey: "onboarding.done"); d.set(true, forKey: "paused")
    DefaultsMigration.reset(d, domain: name)
    #expect(d.object(forKey: "onboarding.done") == nil && d.object(forKey: "paused") == nil && d.object(forKey: "searchEngine") == nil)
    DefaultsMigration.run(from: ["onboarding.done": true], into: d) // the old build's settings stay behind
    #expect(d.object(forKey: "onboarding.done") == nil)
  }

  @Test func fileIsEncryptedNotPlainText() throws {
    try store.save(try sample().saved)
    let raw = try Data(contentsOf: dir.appending(path: "state.bin"))
    #expect(raw.range(of: Data("example.com".utf8)) == nil)
    #expect(raw.range(of: Data("Recipes".utf8)) == nil)
  }

  @Test func onlyThisUserCanReadTheFiles() throws {
    try store.save(try sample().saved)
    func perms(_ path: String) throws -> Int? { try FileManager.default.attributesOfItem(atPath: dir.appending(path: path).path)[.posixPermissions] as? Int }
    #expect(try perms("state.bin") == 0o600)
    #expect(try perms("Backups") == 0o700)
    #expect(try perms("Backups/\(try store.backupFiles().last!.lastPathComponent)") == 0o600)
  }

  @Test func wrongKeyCannotRead() throws {
    try store.save(try sample().saved)
    struct OtherKey: KeyProvider { func key() throws -> SymmetricKey { SymmetricKey(data: Data(repeating: 9, count: 32)) } }
    #expect(throws: (any Error).self) { try Store(folder: dir, keys: OtherKey()).load() }
  }

  @Test func damagedFileFallsBackToBackup() throws {
    try store.save(try sample().saved)
    try Data("garbage".utf8).write(to: dir.appending(path: "state.bin"))
    #expect(try store.load()?.layout.spaces.count == 2)
  }

  @Test func keepsOneBackupPerDayForFourteenDays() throws {
    let state = try sample().saved
    for day in 0..<20 { try store.save(state, now: Date(timeIntervalSince1970: 1_800_000_000 + Double(day) * 86_400)) }
    let files = try store.backupFiles()
    #expect(files.count == 14)
    #expect(files.last?.lastPathComponent == "state-\(Store.day(Date(timeIntervalSince1970: 1_800_000_000 + 19 * 86_400))).bin")
  }

  @Test func restoringDoesNotTriggerSaves() throws {
    var saves = 0
    let s = try sample(); s.onChange = { saves += 1 }
    s.select(spaceAt: 1)
    #expect(saves == 1)
    let restored = SidebarState(saved: s.saved)
    restored.onChange = { saves += 1 }
    #expect(saves == 1)
  }

  @Test func devKeyFileIsPrivateAndStable() throws {
    let url = dir.appending(path: "dev.key")
    let a = try FileKeys(url: url).key(), b = try FileKeys(url: url).key()
    #expect(a == b)
    let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    #expect(perms == 0o600)
  }
}
