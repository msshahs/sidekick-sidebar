import Foundation
import Testing
@testable import SidebarCore

private func arc() throws -> ArcLayout {
  let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
  return try ArcImport.parse(sidebar: data, routing: Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/routing.json", withExtension: nil))))
}

@Suite struct OnboardingFlowTests {
  @Test func pagesThatDontApplyAreLeftOut() {
    #expect(Onboarding(mac: .init(hasChrome: true, hasArc: true)).pages.count == OnboardingPage.allCases.count)
    let noChrome = Onboarding(mac: .init(hasChrome: false, hasArc: false)).pages
    #expect(!noChrome.contains(.chrome) && !noChrome.contains(.arc) && noChrome.contains(.browsers))
  }

  @Test func nextBackSkipTourAndResume() {
    var o = Onboarding(mac: .init(hasChrome: false, hasArc: true))
    o.next(); #expect(o.page == .browsers)
    o.next(); #expect(o.page == .arc) // no Chrome page
    o.back(); o.back(); o.back(); #expect(o.page == .welcome)
    o.go(to: .tourCommandBar); o.skipTour(); #expect(o.page == .preferences)
    o.skipTour(); #expect(o.page == .preferences) // only from tour pages
    // Resuming at a page that no longer applies (Arc removed meanwhile) lands on the next one that does.
    #expect(Onboarding(mac: .init(hasChrome: true, hasArc: false), page: .arc).page == .tourSidebar)
    // 1.0.0 saved 4 for its Safari page: the tour keeps its old numbers.
    #expect(OnboardingPage.tourSidebar.rawValue == 5 && OnboardingPage(rawValue: 4) == nil)
  }

  @Test func firstRunDecision() {
    // A new Mac: the welcome, never a silent import.
    #expect(FirstRun.decide(hasSavedState: false, finished: false, savedPage: nil, whatsNewSeen: false) == .onboarding(.welcome))
    // Quit mid-way: back where it stopped, even though a starter Space was saved meanwhile.
    #expect(FirstRun.decide(hasSavedState: true, finished: false, savedPage: .arc, whatsNewSeen: false) == .onboarding(.arc))
    // Someone who used the app before the welcome existed: one What's new card, then nothing.
    #expect(FirstRun.decide(hasSavedState: true, finished: false, savedPage: nil, whatsNewSeen: false) == .whatsNew)
    #expect(FirstRun.decide(hasSavedState: true, finished: false, savedPage: nil, whatsNewSeen: true) == .nothing)
    #expect(FirstRun.decide(hasSavedState: true, finished: true, savedPage: .tourPins, whatsNewSeen: false) == .nothing)
    // The extension wasn't out yet when they set up; now it is: back to the Chrome page, once.
    #expect(FirstRun.decide(hasSavedState: true, finished: true, savedPage: nil, whatsNewSeen: true, remindExtension: true) == .onboarding(.chrome))
  }
}

@MainActor @Suite struct ArcImportPlanTests {
  @Test func previewCountsAndDefaultMappingOfArcProfilesOntoChromeProfiles() throws {
    let a = try arc()
    let plan = ArcImportPlan(arc: a, existing: SidebarState.empty().layout, targets: ["Profile 1", "Profile 3"])
    #expect(plan.choices.map(\.space.title) == ["Work", "Personal"] && plan.newSpaces == 2)
    #expect(plan.arcProfiles.count == 2) // the fixture has two Arc profiles
    // Arc's first profile → the first chosen Chrome profile, the second → the second.
    #expect(plan.choices.map(\.target) == ["Profile 1", "Profile 3"])
    #expect(plan.choices[0].folders == 2 && plan.choices[0].pinned + plan.choices[0].today > 3)
    #expect(plan.favorites == 3 && plan.rules == 1)
    // More Arc profiles than Chrome profiles: the extras join the first one.
    #expect(ArcImportPlan(arc: a, existing: a, targets: ["Default"]).choices.map(\.target) == ["Default", "Default"])
  }

  @Test func chosenSpacesGoToTheirProfilesAndReimportingAddsNothing() throws {
    let a = try arc()
    let state = SidebarState.empty()
    state.setUpChromeProfiles([("Profile 1", "Work"), ("Profile 3", "Home")])
    var plan = ArcImportPlan(arc: a, existing: state.layout, targets: ["Profile 1", "Profile 3"])
    plan.set(plan.choices[1].id, include: false) // only "Work"
    plan.set(plan.choices[0].id, target: "Profile 3")
    #expect(state.importArc(plan) == 1)
    let work = try #require(state.layout.spaces.first { $0.title == "Work" })
    #expect(work.profile == "Profile 3")
    // Run the welcome again: Work is already here, so it isn't offered or added twice.
    var again = ArcImportPlan(arc: a, existing: state.layout, targets: ["Profile 1"])
    #expect(again.choices.first { $0.space.title == "Work" }?.alreadyHere == true && again.newSpaces == 1)
    again.includeAll(true)
    #expect(state.importArc(again) == 1) // only Personal
    #expect(state.importArc(ArcImportPlan(arc: a, existing: state.layout, targets: ["Profile 1"])) == 0)
    #expect(state.layout.spaces.filter { $0.title == "Work" }.count == 1)
    #expect(state.rules.count == 1) // the route came once
  }

  @Test func startFreshAddsNothing() throws {
    let state = SidebarState.empty()
    var plan = ArcImportPlan(arc: try arc(), existing: state.layout, targets: ["Default"])
    plan.includeAll(false)
    #expect(state.importArc(plan) == 0 && state.layout.spaces.map(\.title) == ["Home"] && state.rules.isEmpty)
  }
}

@MainActor @Suite struct ChromeProfileMapTests {
  /// Made-up Chrome folders with LevelDB-like files holding each profile's extension id, like Chrome writes them.
  @Test func findsEachProfilesIdInItsOwnFolder() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "chrome-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let ids = ["Default": "0b6f1a52-6c1e-4d0e-9a51-1c2d3e4f5a6b", "Profile 1": "7d0c9b8a-1e2f-4a3b-8c4d-5e6f7a8b9c0d",
               "Profile 4": "c3d4e5f6-a7b8-4c9d-ae0f-112233445566"]
    for (folder, id) in ids {
      let dir = root.appending(path: "\(folder)/Local Extension Settings/\(ChromeHelper.extensionIDs[1])")
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      var log = Data([0x8f, 0x12, 0x00, 0x01, 0x01, 0x00]) + Data("\u{01}\u{09}profileId\u{28}\"\(id)\"".utf8) + Data([0, 7, 0xff])
      log += Data("paused\u{04}false".utf8)
      try log.write(to: dir.appending(path: "000003.log"))
    }
    try FileManager.default.createDirectory(at: root.appending(path: "Profile 2/Local Extension Settings"), withIntermediateDirectories: true)
    let map = ChromeProfileMap.scan(chromeRoot: root, folders: ["Default", "Profile 1", "Profile 2", "Profile 4", "Profile 9"])
    #expect(map == Dictionary(uniqueKeysWithValues: ids.map { ($0.value, $0.key) })) // Profile 2 has no extension
  }

  @Test func aConnectionJoinsTheProfileMadeForItsFolder() {
    let state = SidebarState.empty()
    state.setUpChromeProfiles([("Profile 1", "Work"), ("Default", "Personal"), ("Profile 2", "Side project")])
    // Connections arrive in any order; each lands on its own folder's profile.
    #expect(state.chromeConnected("id-2", folder: "Profile 2") == "Profile 2")
    #expect(state.chromeConnected("id-0", folder: "Default") == "Default")
    #expect(state.chromeConnected("id-1", folder: "Profile 1") == "Profile 1")
    #expect(state.chromeConnected("id-1", folder: "Profile 1") == "Profile 1") // reconnect
    // A profile added later gets its own sidebar profile, named like Chrome's.
    let key = state.chromeConnected("id-5", folder: "Profile 5", name: "Travel")
    #expect(state.profiles.first { $0.key == key }?.name == "Travel" && state.profiles.first { $0.key == key }?.chromeFolder == "Profile 5")
    #expect(state.profiles.first { $0.key == "Profile 2" }?.extensionID == "id-2")
    // The starter Home stays with Default (it was picked).
    #expect(state.layout.spaces.first?.profile == "Default")
  }

  @Test func aProfileConnectingBeforeSetupGetsItsOwnSpacesNotDefaults() {
    // The welcome was skipped: only the starter Home (profile "Default") exists. Chrome's Profile 1 connects first.
    let state = SidebarState.empty()
    #expect(state.chromeConnected("id-1", folder: "Profile 1", name: "Work") == "Profile 1")
    #expect(state.chromeConnected("id-0", folder: "Default", name: "Alex") == "Default")
    #expect(state.profiles.first { $0.key == "Default" }?.extensionID == "id-0")
    #expect(state.profiles.first { $0.key == "Profile 1" }.map { ($0.extensionID, $0.name) } ?? ("", "") == ("id-1", "Work"))
    #expect(state.layout.spaces.filter { $0.profile == "Profile 1" }.map(\.title) == ["Home"])
  }

  /// Retest 2026-12-06 #8: Settings › Profiles called the first profile "Chrome" instead of its Chrome name.
  @Test func theFirstProfileIsNamedLikeItsChromeProfile() {
    let a = SidebarState.empty()
    a.setUpChromeProfiles([("Default", "Work"), ("Profile 1", "Personal")])
    #expect(a.profiles.map(\.name) == ["Work", "Personal"])
    let b = SidebarState.empty() // welcome skipped: named when it connects
    #expect(b.chromeConnected("id-0", folder: "Default", name: "Work") == "Default")
    #expect(b.profiles.first?.name == "Work")
    b.renameProfile("Default", to: "Office") // a name the user chose stays
    b.chromeConnected("id-0", folder: "Default", name: "Work")
    #expect(b.profiles.first?.name == "Office")
  }

  /// Retest 2026-12-06 #7: "Import 6 Spaces" left 7 (the untouched starter Home stayed).
  @Test func importingDropsTheUntouchedStarterHomeOfThatProfile() {
    let state = SidebarState.empty()
    let space = { (t: String, p: String) in Space(id: UUID().uuidString, title: t, icon: nil, color: nil, dark: false, profile: p, pinned: [], today: []) }
    let arc = ArcLayout(favoritesByProfile: [:], spaces: (1...6).map { space("S\($0)", "Default") }, rules: [])
    #expect(state.importArc(arc) == 6)
    #expect(state.layout.spaces.map(\.title) == ["S1", "S2", "S3", "S4", "S5", "S6"] && state.space?.title == "S1")
    // A Home with something in it, a profile with other Spaces too, or one the import didn't touch: stays.
    let kept = SidebarState.empty()
    kept.addSpace(title: "Home") // a second empty Home in Default…
    kept.data.layout.spaces[0].today.append(Node(id: "t", kind: .tab, title: "T", url: "https://a/", children: []))
    #expect(kept.importArc(ArcLayout(favoritesByProfile: [:], spaces: [space("Other", "Profile 1")], rules: [])) == 1)
    #expect(kept.layout.spaces.map(\.title) == ["Home", "Home", "Other"])
  }

  @Test func theStarterSpaceFollowsTheFirstPickWhenDefaultIsntPicked() {
    let state = SidebarState.empty()
    state.setUpChromeProfiles([("Profile 3", "Work")])
    #expect(state.layout.spaces.map(\.profile) == ["Profile 3"])
    #expect(state.profiles.map(\.key) == ["Profile 3"])
  }
}
