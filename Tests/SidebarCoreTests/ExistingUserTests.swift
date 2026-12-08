import Foundation
import Testing
@testable import SidebarCore

/// Updating from the first 1.0.0: sidebar profiles keyed by each extension's random id (no Chrome folder known),
/// the development extension loaded in two Chrome profiles. Made-up data and made-up Chrome folders only.
@MainActor @Suite(.serialized) struct ExistingUserTests {
  let root = FileManager.default.temporaryDirectory.appending(path: "chrome-\(UUID().uuidString)")
  let dev = "iakemecepgfipcbkoednganlbhjgjbmb", store = "jbiokndcaekmepekbongpobechmafkpo"
  let a = "1f0e2d3c-4b5a-4968-8776-655443322110", b = "9a8b7c6d-5e4f-4a3b-9c2d-1e0f2a3b4c5d", c = "c0ffee00-1234-4abc-8def-0123456789ab"

  /// Saved state from the first 1.0.0: two profiles keyed by extension id, each with its own Spaces and tabs.
  func ownerState() throws -> SidebarState {
    func tab(_ id: String) -> [String: Any] { ["id": id, "kind": "tab", "title": id, "url": "https://\(id).example.com/", "children": []] }
    func space(_ id: String, _ profile: String) -> [String: Any] {
      ["id": id, "title": id, "dark": true, "profile": profile, "pinned": [tab(id + "-pin")], "today": [tab(id + "-today")]]
    }
    let json: [String: Any] = [
      "favoritesByProfile": ["chrome-\(a)": [tab("fav-a")]],
      "spaces": [space("A1", "chrome-\(a)"), space("A2", "chrome-\(a)"), space("B1", "chrome-\(b)")],
      "rules": [],
      "profiles": [["key": "chrome-\(a)", "name": "Chrome", "browser": "chrome", "extensionID": a],
                   ["key": "chrome-\(b)", "name": "Chrome 2", "browser": "chrome", "extensionID": b]],
    ]
    return SidebarState(layout: try JSONDecoder().decode(ArcLayout.self, from: JSONSerialization.data(withJSONObject: json)))
  }

  /// Chrome writes the id into `<folder>/<Local|Sync> Extension Settings/<extension id>/000003.log`.
  func store(_ id: String, folder: String, kind: String, ext: String) throws {
    let dir = root.appending(path: "\(folder)/\(kind)/\(ext)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try (Data([0x5c, 0x01, 0x00, 0x01]) + Data("\u{01}\u{09}profileId\u{28}\"\(id)\"".utf8)).write(to: dir.appending(path: "000003.log"))
  }
  func scan() -> [String: String] { ChromeProfileMap.scan(chromeRoot: root, folders: ["Default", "Profile 2", "Profile 3"]) }
  func snapshot(_ s: SidebarState) -> [String] { s.layout.spaces.map { "\($0.id)@\($0.profile):\(($0.pinned + $0.today).map(\.id))" } }

  @Test func updatingKeepsEachProfileOnItsChromeProfileAndSurvivesTheStoreSwap() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let s = try ownerState()
    let before = snapshot(s)
    try store(a, folder: "Default", kind: "Local Extension Settings", ext: dev)  // the id in local storage…
    try store(b, folder: "Profile 2", kind: "Sync Extension Settings", ext: dev) // …or only in sync storage

    // Launch of the new build: folders recorded before anything connects.
    let map = scan()
    #expect(map == [a: "Default", b: "Profile 2"])
    s.recordChromeFolders(map)
    // Both connect (in either order, repeatedly): same profiles, nothing new, nothing moved.
    for _ in 0..<2 {
      #expect(s.chromeConnected(b, folder: map[b]) == "chrome-\(b)")
      #expect(s.chromeConnected(a, folder: map[a]) == "chrome-\(a)")
    }
    #expect(s.profiles.map(\.key) == ["chrome-\(a)", "chrome-\(b)"])                                  // (b) no new profile
    #expect(s.profiles.map { $0.chromeFolder ?? "" } == ["Default", "Profile 2"])                        // (a) bound to its folder
    #expect(snapshot(s) == before && s.layout.favoritesByProfile.keys.sorted() == ["chrome-\(a)"])       // (a, c) Spaces as they were

    // Later: the unpacked development copy is removed and the store copy installed in Default. It gets a new random
    // id (its own storage; sync doesn't carry another extension's), found under the store id's folder.
    try FileManager.default.removeItem(at: root.appending(path: "Default/Local Extension Settings/\(dev)"))
    try store(c, folder: "Default", kind: "Sync Extension Settings", ext: store)
    let after = scan()
    #expect(after[c] == "Default" && after[a] == nil)
    s.recordChromeFolders(after)
    #expect(s.chromeConnected(c, folder: after[c]) == "chrome-\(a)")                                   // (d) same profile
    #expect(s.profiles.count == 2 && s.profiles.first { $0.key == "chrome-\(a)" }?.extensionID == c)
    #expect(snapshot(s) == before)

    // Replaying the welcome and importing more from Arc reuses those profiles too.
    s.setUpChromeProfiles([("Default", "Alex"), ("Profile 2", "Work")])
    #expect(s.profiles.map(\.key) == ["chrome-\(a)", "chrome-\(b)"] && s.profiles.map(\.name) == ["Alex", "Work"]) // placeholder names take Chrome's
    #expect(s.profileKey(forChromeFolder: "Profile 2") == "chrome-\(b)" && s.profileKey(forChromeFolder: "Profile 3") == "Profile 3")
    #expect(snapshot(s) == before)
  }

  @Test func theStoreCopyAlreadyInstalledAtUpdateAlsoBindsByFolder() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let s = try ownerState()
    // Both copies in Profile 2 when the new build first runs: the store one with its own new id.
    try store(a, folder: "Default", kind: "Local Extension Settings", ext: dev)
    try store(b, folder: "Profile 2", kind: "Local Extension Settings", ext: dev)
    try store(c, folder: "Profile 2", kind: "Local Extension Settings", ext: store)
    let map = scan()
    s.recordChromeFolders(map)
    #expect(s.chromeConnected(c, folder: map[c]) == "chrome-\(b)")
    #expect(s.chromeConnected(b, folder: map[b]) == "chrome-\(b)")
    #expect(s.profiles.count == 2 && s.layout.spaces.count == 3)
  }
}
