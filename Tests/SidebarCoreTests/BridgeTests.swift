import Darwin
import Foundation
import Testing
@testable import SidebarCore

@MainActor @Suite struct LiveTabTests {
  let state: SidebarState
  init() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    state = SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
  }

  @Test func clickingATabAsksTheBrowserToShowIt() {
    var asked: [String] = []
    state.onActivate = { asked.append($0.url ?? "") }
    state.activate("a")
    #expect(asked == ["https://alpha.example.com/x"] && state.selectedTab == "a")
  }

  @Test func liveTitlesShowWhileOpenAndPinnedTabsKeepTheirSavedPage() throws {
    state.apply(.live(key: "a"))
    state.apply(.updated(key: "a", url: "https://alpha.example.com/elsewhere", title: "Elsewhere", loading: false))
    let a = try #require(state.find("a"))
    #expect(state.title(of: a) == "Elsewhere")
    #expect(a.url == "https://alpha.example.com/x") // pinned: saved page unchanged, like Arc
    state.apply(.closed(key: "a"))
    #expect(state.title(of: a) == "Alpha" && !state.live.contains("a"))
    #expect(state.find("a") != nil) // still pinned
  }

  @Test func todayTabsFollowThePageSoRestartReopensIt() throws {
    state.apply(.live(key: "d"))
    state.apply(.updated(key: "d", url: "https://left.example.com/page2", title: "Page 2", loading: false))
    let d = try #require(state.find("d"))
    #expect(d.url == "https://left.example.com/page2" && d.title == "Page 2")
  }

  @Test func aManagedWindowMissingFromTheSidebarIsAddedBack() {
    state.apply(.live(key: "orphan"))
    state.apply(.updated(key: "orphan", url: "https://news.example/", title: "News", loading: false))
    #expect(state.space?.today.first?.id == "orphan" && state.space?.today.first?.title == "News")
    state.apply(.updated(key: "orphan", url: "https://news.example/2", title: "News 2", loading: false))
    #expect(state.space?.today.filter { $0.id == "orphan" }.count == 1) // added once, then just updated
  }

  @Test func chromesFaviconAddressIsKeptForThePage() throws {
    let e = try #require(BridgeEvent(json: ["type": "updated", "key": "a", "url": "https://www.apple.com/", "title": "Apple",
                                            "favIconUrl": "https://www.apple.com/favicon.ico", "loading": false]))
    state.apply(.live(key: "a"))
    state.apply(e)
    #expect(state.liveInfo["a"]?.icon == "https://www.apple.com/favicon.ico")
    state.apply(.updated(key: "a", url: "https://www.apple.com/", title: "Apple", loading: true)) // no icon in this report
    #expect(state.liveInfo["a"]?.icon == "https://www.apple.com/favicon.ico")
    state.apply(.updated(key: "a", url: "https://example.org/", title: "Other", loading: true)) // another page, icon unknown yet
    #expect(state.liveInfo["a"]?.icon == nil)
  }

  @Test func updatesForTabsWeDidNotOpenAreIgnored() {
    state.apply(.updated(key: "a", url: "https://evil.example/", title: "x", loading: false))
    #expect(state.liveInfo.isEmpty && state.find("a")?.url == "https://alpha.example.com/x")
  }

  @Test func closingInTheBrowserArchivesTodayTabsWithoutEchoing() {
    var echoed = 0
    state.onCloseLive = { _ in echoed += 1 }
    state.apply(.live(key: "f"))
    state.apply(.closed(key: "f")) // f is in Personal, not the current Space
    #expect(echoed == 0)
    #expect(state.archive.map(\.tab.title) == ["Recipes"])
  }

  @Test func closingInTheSidebarClosesTheBrowserWindow() {
    var closed: [String] = []
    state.onCloseLive = { closed.append($0) }
    state.apply(.live(key: "a"))
    state.close("a")
    #expect(closed == ["a"] && !state.live.contains("a"))
    state.close("b") // not live: nothing to close in the browser
    #expect(closed == ["a"])
  }

  @Test func linksOpenedFromATabBecomeNewTodayTabsInItsSpace() {
    state.apply(.adopted(key: "new1", openerKey: "f", url: "https://news.example.com/", title: "News"))
    #expect(state.space?.title == "Personal")
    #expect(state.space?.today.first?.title == "News" && state.selectedTab == "new1" && state.live.contains("new1"))
    state.apply(.adopted(key: "new1", openerKey: "f", url: "https://x/", title: "dup")) // duplicate ignored
    #expect(state.space?.today.count == 2)
  }

  @Test func focusingAWindowInTheBrowserSelectsItsTabAndSpace() {
    state.apply(.focused(key: "f"))
    #expect(state.space?.title == "Personal" && state.selectedTab == "f")
  }

  @Test func reopeningAClosedTabOpensItInTheBrowser() {
    var opened: [String] = []
    state.onActivate = { opened.append($0.id) }
    state.close("d")
    state.undoClose()
    #expect(opened == ["d"])
  }
}

@Suite struct BridgeProtocolTests {
  @Test func unknownOrMalformedMessagesAreDropped() {
    #expect(BridgeCommand.fit(bounds: CGRect(x: 261, y: 0, width: 1251, height: 949)).json["type"] as? String == "fit")
    #expect(BridgeEvent(json: ["type": "rm -rf"]) == nil)
    #expect(BridgeEvent(json: ["type": "closed"]) == nil) // no key
    #expect(BridgeEvent(json: ["type": "closed", "key": "a"]) == .closed(key: "a"))
  }

  @Test func openCommandCarriesBounds() {
    let json = BridgeCommand.open(key: "k", url: "https://a/", bounds: CGRect(x: 10, y: 20, width: 300, height: 400)).json
    #expect(json["type"] as? String == "open")
    #expect((json["bounds"] as? [String: CGFloat])?["width"] == 300)
  }
}

/// Real Unix-socket round trip: a fake "extension helper" connects, sends an event, receives a command.
@Suite struct BridgeServerTests {
  @Test func roundTripOverTheSocket() async throws {
    let path = "/tmp/sb-\(UInt32.random(in: 0...UInt32.max)).sock"
    let got = Received()
    let server = BridgeServer(path: path) { e, _ in got.add(e) }
    try server.start()
    defer { server.stop() }

    var mode = stat(); stat(path, &mode)
    #expect(mode.st_mode & 0o777 == 0o600) // only this user

    let fd = try connectClient(path)
    defer { close(fd) }
    try writeFrame(fd, ["type": "hello", "browser": "chrome"])
    try writeFrame(fd, ["type": "live", "key": "k1"])
    try await waitUntil { got.events.count == 2 && server.connected }
    #expect(got.events == [.hello(browser: "chrome"), .live(key: "k1")])

    #expect(server.send(.close(key: "k1")))
    let reply = try readFrame(fd)
    #expect(reply["type"] as? String == "close" && reply["key"] as? String == "k1")
  }

  @Test func eachChromeProfileGetsOnlyItsOwnCommands() async throws {
    let path = "/tmp/sb-\(UInt32.random(in: 0...UInt32.max)).sock"
    let from = Received()
    let server = BridgeServer(path: path) { e, profile in if case .active = e { from.add(.hello(browser: profile ?? "-")) } }
    try server.start()
    defer { server.stop() }
    let a = try connectClient(path), b = try connectClient(path)
    defer { close(a); close(b) }
    try writeFrame(a, ["type": "hello", "browser": "chrome", "profile": "P1"])
    try writeFrame(b, ["type": "hello", "browser": "chrome", "profile": "P2"])
    try writeFrame(b, ["type": "active"])
    try await waitUntil { server.connectedProfiles == ["P1", "P2"] && from.events.count == 1 }
    #expect(from.events == [.hello(browser: "P2")]) // events say which profile sent them
    #expect(server.send(.close(key: "k"), to: "P2"))
    #expect(try readFrame(b)["key"] as? String == "k")
    var pfd = pollfd(fd: a, events: Int16(POLLIN), revents: 0)
    #expect(poll(&pfd, 1, 100) == 0) // P1 heard nothing
    #expect(server.send(.close(key: "k"), to: "P3") == false) // that profile isn't connected
  }

  @Test func oversizedFramesHangUp() async throws {
    let path = "/tmp/sb-\(UInt32.random(in: 0...UInt32.max)).sock"
    let server = BridgeServer(path: path) { _, _ in }
    try server.start()
    defer { server.stop() }
    let fd = try connectClient(path)
    defer { close(fd) }
    var huge = UInt32(5 << 20).littleEndian
    _ = write(fd, &huge, 4)
    try await waitUntil { !server.connected }
  }
}

// MARK: helpers

final class Received: @unchecked Sendable {
  private let lock = NSLock(); private var list: [BridgeEvent] = []
  func add(_ e: BridgeEvent) { lock.withLock { list.append(e) } }
  var events: [BridgeEvent] { lock.withLock { list } }
}

func waitUntil(_ cond: () -> Bool) async throws {
  for _ in 0..<200 { if cond() { return }; try await Task.sleep(for: .milliseconds(10)) }
  Issue.record("timed out")
}

func connectClient(_ path: String) throws -> Int32 {
  let fd = socket(AF_UNIX, SOCK_STREAM, 0)
  var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
  withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
  let r = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
  guard r == 0 else { throw POSIXError(.ECONNREFUSED) }
  return fd
}

func writeFrame(_ fd: Int32, _ json: [String: Any]) throws {
  let data = try Frame.encode(json)
  _ = data.withUnsafeBytes { write(fd, $0.baseAddress!, data.count) }
}

func readFrame(_ fd: Int32) throws -> [String: Any] {
  var len: UInt32 = 0
  _ = read(fd, &len, 4)
  var body = Data(count: Int(UInt32(littleEndian: len)))
  let n = body.count
  _ = body.withUnsafeMutableBytes { read(fd, $0.baseAddress!, n) }
  return try JSONSerialization.jsonObject(with: body) as? [String: Any] ?? [:]
}

@MainActor @Suite struct NavigationTests {
  let state: SidebarState
  init() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    state = SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
  }

  @Test func arrowsActOnTheSelectedLiveTab() {
    var sent: [String] = []
    state.onNavigate = { sent.append("\($0):\($1.rawValue)") }
    state.apply(.live(key: "a")); state.selectedTab = "a"
    state.navigate(.back); state.navigate(.forward); state.navigate(.reload)
    #expect(sent == ["a:back", "a:forward", "a:reload"])
  }

  @Test func reloadOpensATabThatIsNotOpenYetAndArrowsDoNothing() {
    var navigated = 0, opened: [String] = []
    state.onNavigate = { _, _ in navigated += 1 }
    state.onActivate = { opened.append($0.id) }
    state.selectedTab = "b"
    state.navigate(.back)
    state.navigate(.reload)
    #expect(navigated == 0 && opened == ["b"])
  }

  @Test func nothingSelectedDoesNothing() {
    var calls = 0
    state.onNavigate = { _, _ in calls += 1 }; state.onActivate = { _ in calls += 1 }
    state.navigate(.reload)
    #expect(calls == 0)
  }

  @Test func navigateCommandJSON() {
    let j = BridgeCommand.navigate(key: "k", action: .back).json
    #expect(j["type"] as? String == "navigate" && j["action"] as? String == "back")
  }
}

@Suite struct BridgeResilienceTests {
  /// Regression: the app used to be killed (SIGPIPE, no crash report) when it sent to a browser that
  /// had just disconnected, e.g. right after the extension was reloaded. If this regresses, the test runner dies.
  @Test func sendingToAJustClosedBrowserDoesNotKillTheApp() async throws {
    let path = "/tmp/sb-\(UInt32.random(in: 0...UInt32.max)).sock"
    let server = BridgeServer(path: path) { _, _ in }
    try server.start()
    defer { server.stop() }
    let fd = try connectClient(path)
    try await waitUntil { server.connected }
    close(fd) // the browser goes away...
    for _ in 0..<50 { server.send(.close(key: "x")) } // ...while the app keeps sending
    try await waitUntil { !server.connected }
    #expect(server.send(.close(key: "x")) == false)
  }
}

@Suite struct ChromeHelperTests {
  /// The helper manifest the app writes lets both the Chrome Web Store extension and the development build connect.
  @Test func manifestAllowsTheStoreAndTheDevelopmentExtension() throws {
    let m = ChromeHelper.manifest(path: "/Applications/Sidekick Sidebar.app/Contents/Helpers/sidebar-host")
    let origins = try #require(m["allowed_origins"] as? [String])
    #expect(Set(origins) == ["chrome-extension://jbiokndcaekmepekbongpobechmafkpo/", "chrome-extension://iakemecepgfipcbkoednganlbhjgjbmb/"])
    #expect(m["name"] as? String == "dev.sidebarapp.bridge" && m["type"] as? String == "stdio")
    #expect(JSONSerialization.isValidJSONObject(m))
  }
}

@Suite struct SiteIconTests {
  @Test func oneIconPerSiteWithoutWww() {
    #expect(SiteIcon.host(of: "https://www.apple.com/mac/") == "apple.com")
    #expect(SiteIcon.host(of: "https://ask.example.news/a?b=c") == "ask.example.news")
    #expect(SiteIcon.host(of: "chrome://extensions") == nil && SiteIcon.host(of: nil) == nil && SiteIcon.host(of: "about:blank") == nil)
  }

  @Test func chromesIconFirstThenTheSitesOwn() {
    let c = SiteIcon.candidates(url: "https://scribe.example.com:8443/transcripts/1", chrome: "https://cdn.example.net/icon.png")
    #expect(c.map(\.absoluteString) == ["https://cdn.example.net/icon.png", "https://scribe.example.com:8443/favicon.ico",
                                         "https://scribe.example.com:8443/apple-touch-icon.png"])
    #expect(SiteIcon.candidates(url: "https://apple.com/", chrome: "data:image/png;base64,AAAA").first?.scheme == "data")
    #expect(SiteIcon.candidates(url: "chrome://settings", chrome: "chrome://theme/IDR_X").isEmpty) // never Chrome's own pages
    #expect(SiteIcon.candidates(url: "https://a.example/", chrome: "javascript:alert(1)").count == 2)
  }

  @Test func cacheFileNamesStayInsideTheFolder() {
    #expect(SiteIcon.fileName("apple.com") == "apple.com.icon")
    for bad in ["../../etc", "a/b", "", ".hidden", "xn--caf-dma.example:80"] {
      let f = SiteIcon.fileName(bad)
      #expect(!f.contains("/") && !f.hasPrefix(".") && f.hasSuffix(".icon"))
    }
  }

  @Test func letterTileUsesTheSitesName() {
    #expect(SiteIcon.letter(host: "ask.example.news", title: "x") == "A")
    #expect(SiteIcon.letter(host: nil, title: "scribe | Transcripts") == "S")
    #expect(SiteIcon.letter(host: nil, title: "") == "•")
  }
}
