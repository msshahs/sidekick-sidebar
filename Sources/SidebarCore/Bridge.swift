import CoreGraphics
import Darwin
import Foundation

/// What a browser extension tells the app.
public enum BridgeEvent: Equatable, Sendable {
  case hello(browser: String)
  case live(key: String)
  /// `icon`: Chrome's favicon address for the page (tab.favIconUrl: http(s), or a data: URL).
  case updated(key: String, url: String?, title: String?, loading: Bool, icon: String? = nil)
  case closed(key: String)
  case focused(key: String)
  /// None of our windows is focused any more (another Chrome window or another app is).
  case blurred
  /// Which of our page windows are minimised now (sent when focus changes).
  case minimized(keys: [String])
  /// One of this browser profile's windows came to the front (so the sidebar should show that profile), with that
  /// window's frame in Chrome's screen points when the extension says it (which screen it's on).
  case active(bounds: CGRect?)
  /// The browser just started with only an empty New Tab window (at `bounds`, Chrome's points): it becomes that
  /// profile's sidebar window, its last tab shown there, like Arc.
  case startup(bounds: CGRect?)
  case adopted(key: String, openerKey: String?, url: String?, title: String?)
  /// One of our page windows moved or was resized (by the user, or by us), in Chrome's screen points (top-left origin).
  case moved(key: String, bounds: CGRect)
  case error(key: String?, message: String)

  static func rect(_ any: Any?) -> CGRect? {
    guard let b = any as? [String: Any], let x = (b["left"] as? NSNumber)?.doubleValue, let y = (b["top"] as? NSNumber)?.doubleValue,
          let w = (b["width"] as? NSNumber)?.doubleValue, let h = (b["height"] as? NSNumber)?.doubleValue, w > 0, h > 0 else { return nil }
    return CGRect(x: x, y: y, width: w, height: h)
  }

  /// Unknown or malformed messages are dropped (nil), never trusted.
  public init?(json: [String: Any]) {
    func str(_ k: String) -> String? { json[k] as? String }
    switch str("type") {
    case "hello": self = .hello(browser: [str("browser") ?? "unknown", str("version")].compactMap { $0 }.joined(separator: " "))
    case "live": guard let k = str("key") else { return nil }; self = .live(key: k)
    case "updated":
      guard let k = str("key") else { return nil }
      self = .updated(key: k, url: str("url"), title: str("title"), loading: json["loading"] as? Bool ?? false, icon: str("favIconUrl"))
    case "closed": guard let k = str("key") else { return nil }; self = .closed(key: k)
    case "focused": guard let k = str("key") else { return nil }; self = .focused(key: k)
    case "blurred": self = .blurred
    case "minimized": self = .minimized(keys: json["keys"] as? [String] ?? [])
    case "active": self = .active(bounds: Self.rect(json["bounds"]))
    case "startup": self = .startup(bounds: Self.rect(json["bounds"]))
    case "moved":
      guard let k = str("key"), let b = Self.rect(json["bounds"]) else { return nil }
      self = .moved(key: k, bounds: b)
    case "adopted":
      guard let k = str("key") else { return nil }
      self = .adopted(key: k, openerKey: str("openerKey"), url: str("url"), title: str("title"))
    case "error": self = .error(key: str("key"), message: str("message") ?? "")
    default: return nil
    }
  }
}

/// What the app asks a browser extension to do.
public enum BridgeCommand: Equatable, Sendable {
  /// Show this tab: focus its window if live, else open `url` in a new tab-bar-free window.
  case open(key: String, url: String, bounds: CGRect?)
  case close(key: String)
  case navigate(key: String, action: NavAction)
  /// Load a new page in this tab (command bar / Cmd+L).
  case go(key: String, url: String)
  /// Move/resize a tab's window without focusing it (sidebar shown/hidden).
  case place(key: String, bounds: CGRect)
  /// Pause: put these tabs (sidebar order) back into one normal browser window, and stop taking over new tabs.
  case pause(keys: [String])
  /// Resume: give each tab back its own sidebar window (at `bounds`), take over new tabs again, focus `focus`.
  case resume(bounds: [String: CGRect], focus: String?)
  /// "Still here": sent every 20 s, so the extension can tell a live connection from a stale one.
  case ping
  /// A plain New Tab window just got its own sidebar: fit it beside it, at `bounds` (the extension moves it only if
  /// it holds nothing but New Tab pages).
  case fit(bounds: CGRect)

  /// The tab this command is about.
  public var key: String {
    switch self {
    case let .open(k, _, _), let .close(k), let .navigate(k, _), let .go(k, _), let .place(k, _): k
    case .pause, .resume, .ping, .fit: "" // for every tab of the browser
    }
  }

  var json: [String: Any] {
    switch self {
    case let .open(key, url, b):
      var m: [String: Any] = ["type": "open", "key": key, "url": url]
      if let b { m["bounds"] = ["left": b.minX, "top": b.minY, "width": b.width, "height": b.height] }
      return m
    case let .close(key): return ["type": "close", "key": key]
    case let .navigate(key, action): return ["type": "navigate", "key": key, "action": action.rawValue]
    case let .go(key, url): return ["type": "go", "key": key, "url": url]
    case let .place(key, b):
      return ["type": "place", "key": key, "bounds": Self.rect(b)]
    case let .pause(keys): return ["type": "pause", "keys": keys]
    case .ping: return ["type": "ping"]
    case let .fit(b): return ["type": "fit", "bounds": Self.rect(b)]
    case let .resume(bounds, focus):
      var m: [String: Any] = ["type": "resume", "bounds": bounds.mapValues(Self.rect)]
      if let focus { m["focus"] = focus }
      return m
    }
  }

  static func rect(_ b: CGRect) -> [String: Double] {
    ["left": b.minX, "top": b.minY, "width": b.width, "height": b.height]
  }
}

public enum NavAction: String, Sendable { case back, forward, reload }

/// The native-messaging host Chrome starts for the extension (the app writes this into Chrome's
/// NativeMessagingHosts folder at every launch).
public enum ChromeHelper {
  public static let name = "dev.sidebarapp.bridge"
  /// The Chrome extension ids allowed to talk to the app.
  public static let extensionIDs = [
    "jbiokndcaekmepekbongpobechmafkpo", // Chrome Web Store
    "iakemecepgfipcbkoednganlbhjgjbmb", // unpacked development build (Extension/Chrome with its "key")
  ]

  /// The extension's Chrome Web Store page. Until Google approves the listing it doesn't open (404), so the welcome
  /// says "coming soon" instead of linking to it: flip `storeLive` to true in the release after approval.
  public static let storeLive = false
  public static let storeURL = "https://chromewebstore.google.com/detail/jbiokndcaekmepekbongpobechmafkpo"

  public static func manifest(path: String) -> [String: Any] {
    ["name": name, "description": "Sidekick Sidebar bridge", "type": "stdio", "path": path,
     "allowed_origins": extensionIDs.map { "chrome-extension://\($0)/" }]
  }
}

/// Native-messaging framing: 4-byte little-endian length, then UTF-8 JSON.
enum Frame {
  static let maxSize = 1 << 20 // Chrome's own limit for host-to-browser messages

  static func encode(_ json: [String: Any]) throws -> Data {
    let body = try JSONSerialization.data(withJSONObject: json)
    var len = UInt32(body.count).littleEndian
    return Data(bytes: &len, count: 4) + body
  }
}

/// Unix-socket server the extension helper connects to. The socket lives in our private folder
/// (0700) and is itself 0600, so only this user's processes can talk to it.
public final class BridgeServer: @unchecked Sendable {
  public let path: String
  /// Each event comes with the id of the browser profile that sent it (from its hello; nil for older extensions).
  private let onEvent: @Sendable (BridgeEvent, String?) -> Void
  private var listener: Int32 = -1
  private var clients: [Int32] = []
  /// Connection → the profile id its extension reported. One connection per Chrome profile.
  private var profileOf: [Int32: String] = [:]
  private let lock = NSLock()

  public init(path: String, onEvent: @escaping @Sendable (BridgeEvent, String?) -> Void) {
    (self.path, self.onEvent) = (path, onEvent)
  }

  public func start() throws {
    unlink(path) // a stale socket from a crashed run
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard fd >= 0, bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw POSIXError(.ENAMETOOLONG) }
    withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }
    let bound = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else { close(fd); throw POSIXError(.EADDRINUSE) }
    listener = fd
    Thread { [weak self] in self?.acceptLoop() }.start()
  }

  public func stop() {
    lock.withLock { clients.forEach { close($0) }; clients = [] }
    if listener >= 0 { close(listener); listener = -1 }
    unlink(path)
  }

  /// Sends to the connection of browser profile `profile`. With no profile (a tab of a profile that never
  /// connected) it goes to an older extension that doesn't say its profile, else to one browser only, so a tab
  /// never opens in two Chrome profiles. Returns false when nobody got it.
  @discardableResult public func send(_ command: BridgeCommand, to profile: String? = nil) -> Bool {
    guard let data = try? Frame.encode(command.json) else { return false }
    var delivered = false
    let targets = lock.withLock { () -> [Int32] in
      let legacy = clients.filter { profileOf[$0] == nil }
      guard let profile else { return legacy.isEmpty ? Array(clients.prefix(1)) : legacy }
      let mine = clients.filter { profileOf[$0] == profile }
      return mine.isEmpty ? legacy : mine
    }
    for fd in targets {
      let ok = data.withUnsafeBytes { write(fd, $0.baseAddress!, data.count) } == data.count
      if ok { delivered = true } else { drop(fd) } // that browser went away (extension reloaded, Chrome quit)
    }
    return delivered
  }

  /// Sends to every connected browser profile (Pause and Resume). Returns false when nobody got it.
  @discardableResult public func broadcast(_ command: BridgeCommand) -> Bool {
    guard let data = try? Frame.encode(command.json) else { return false }
    var delivered = false
    for fd in lock.withLock({ clients }) {
      if data.withUnsafeBytes({ write(fd, $0.baseAddress!, data.count) }) == data.count { delivered = true } else { drop(fd) }
    }
    return delivered
  }

  public var connected: Bool { lock.withLock { !clients.isEmpty } }
  /// Profile ids of the connected browsers.
  public var connectedProfiles: Set<String> { lock.withLock { Set(profileOf.values) } }

  private func acceptLoop() {
    while listener >= 0 {
      let fd = accept(listener, nil, nil)
      guard fd >= 0 else { return }
      // Writing to a connection the browser already closed must fail quietly, not kill the app (SIGPIPE).
      var on: Int32 = 1
      setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
      lock.withLock { clients.append(fd) }
      Thread { [weak self] in self?.readLoop(fd) }.start()
    }
  }

  private func readLoop(_ fd: Int32) {
    defer { drop(fd) }
    while let body = readFrame(fd) {
      if let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any], let event = BridgeEvent(json: json) {
        if case .hello = event, let p = json["profile"] as? String, !p.isEmpty, p.count < 100 { lock.withLock { profileOf[fd] = p } }
        onEvent(event, lock.withLock { profileOf[fd] })
      }
    }
  }

  /// Forget a connection exactly once (the reader and a failed write can both notice it's gone).
  private func drop(_ fd: Int32) {
    let (wasOpen, profile) = lock.withLock { () -> (Bool, String?) in
      guard clients.contains(fd) else { return (false, nil) }
      let p = profileOf[fd]
      clients.removeAll { $0 == fd }; profileOf[fd] = nil; return (true, p)
    }
    if wasOpen { close(fd); onDrop?(profile) }
  }

  /// A browser connection closed (with the profile id it had said, if any). Set before start().
  public var onDrop: (@Sendable (String?) -> Void)?

  private func readFrame(_ fd: Int32) -> Data? {
    guard let head = readExactly(fd, 4) else { return nil }
    let len = Int(head.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) })
    guard len <= Frame.maxSize else { return nil } // oversized = not a real extension: hang up
    return readExactly(fd, len)
  }

  private func readExactly(_ fd: Int32, _ n: Int) -> Data? {
    var out = Data(count: n), got = 0
    while got < n {
      let r = out.withUnsafeMutableBytes { read(fd, $0.baseAddress! + got, n - got) }
      if r <= 0 { return nil }
      got += r
    }
    return out
  }
}
