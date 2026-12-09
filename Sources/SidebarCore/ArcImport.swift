import CryptoKit
import Foundation

public struct RGB: Hashable, Sendable, Codable {
  public var r, g, b: Double
  public init(r: Double, g: Double, b: Double) { (self.r, self.g, self.b) = (r, g, b) }
}

/// One sidebar entry: a tab, a folder, or a split view (a group of tabs shown side by side).
public struct Node: Identifiable, Hashable, Sendable, Codable {
  public enum Kind: String, Sendable, Codable { case tab, folder, split }
  public var id: String
  public var kind: Kind
  public var title: String
  public var url: String?
  public var children: [Node]
  public init(id: String, kind: Kind, title: String, url: String?, children: [Node]) {
    (self.id, self.kind, self.title, self.url, self.children) = (id, kind, title, url, children)
  }
}

public struct Space: Identifiable, Hashable, Sendable, Codable {
  public var id: String
  public var title: String
  public var icon: String?
  /// Theme color from Arc (nil = Arc's default light theme).
  public var color: RGB?
  /// True when Arc draws white text on this Space's background.
  public var dark: Bool
  public var profile: String
  public var pinned: [Node]
  public var today: [Node]
  public init(id: String, title: String, icon: String?, color: RGB?, dark: Bool, profile: String, pinned: [Node], today: [Node]) {
    (self.id, self.title, self.icon, self.color, self.dark, self.profile, self.pinned, self.today) = (id, title, icon, color, dark, profile, pinned, today)
  }
}

/// Arc's Air Traffic Control rule: links whose address contains any of `hosts` open in Space `spaceID`.
public struct RoutingRule: Hashable, Sendable, Codable {
  public var hosts: [String]
  public var toSpace: Bool
  /// The destination Space's id; nil = the Space you're in. (Optional, so older saved files still load.)
  public var spaceID: String?
  /// Arc's "Is equal to" (true) instead of "Contains". Optional, so older saved files still load.
  public var exact: Bool?
  public init(hosts: [String], toSpace: Bool = true, spaceID: String? = nil, exact: Bool? = nil) {
    self.hosts = hosts; self.toSpace = toSpace; self.spaceID = spaceID; self.exact = exact
  }
}

/// A set of Spaces with its own favorites: one per Chrome profile.
public struct Profile: Hashable, Sendable, Codable, Identifiable {
  /// What `Space.profile` holds for this profile's Spaces.
  public var key: String
  public var name: String
  /// "chrome" (1.0.0 also had "safari"; such profiles are dropped on load).
  public var browser: String
  /// The random id this Chrome profile's extension reports (nil until it first connects).
  public var extensionID: String?
  /// Chrome's own folder for this profile ("Default", "Profile 1"…), to open it when it isn't running.
  public var chromeFolder: String?
  public var id: String { key }
  public init(key: String, name: String, browser: String, extensionID: String? = nil, chromeFolder: String? = nil) {
    (self.key, self.name, self.browser, self.extensionID, self.chromeFolder) = (key, name, browser, extensionID, chromeFolder)
  }
}

public struct ArcLayout: Sendable, Codable, Equatable {
  public var favoritesByProfile: [String: [Node]]
  public var spaces: [Space]
  public var rules: [RoutingRule]
  /// Names and browser bindings of the profiles (nil in older saves: derived from the Spaces).
  public var profiles: [Profile]? = nil
  public init(favoritesByProfile: [String: [Node]], spaces: [Space], rules: [RoutingRule], profiles: [Profile]? = nil) {
    (self.favoritesByProfile, self.spaces, self.rules, self.profiles) = (favoritesByProfile, spaces, rules, profiles)
  }
}

public enum ImportError: Error { case badFormat }

/// Reads Arc's own files. Read-only: nothing in Arc's folder is ever written.
public enum ArcImport {
  public static let folder = FileManager.default.homeDirectoryForCurrentUser
    .appending(path: "Library/Application Support/Arc")

  public static func load(from dir: URL = folder) throws -> ArcLayout {
    let sidebar = try Data(contentsOf: dir.appending(path: "StorableSidebar.json"))
    let routing = try? Data(contentsOf: dir.appending(path: "StorableLinkRouting.json"))
    return try parse(sidebar: sidebar, routing: routing)
  }

  /// Arc caches each sidebar item's favicon as a 32×32 PNG named md5(item id).
  public static func faviconFile(for itemID: String, in dir: URL = folder) -> URL {
    let hex = Insecure.MD5.hash(data: Data(itemID.utf8)).map { String(format: "%02x", $0) }.joined()
    return dir.appending(path: "SidebarItemsFaviconCache/\(hex)")
  }

  public static func parse(sidebar: Data, routing: Data?) throws -> ArcLayout {
    guard let root = try JSONSerialization.jsonObject(with: sidebar) as? JSON else { throw ImportError.badFormat }
    var layout = Parser(root: root).layout()
    if let routing, let r = try? JSONSerialization.jsonObject(with: routing) as? JSON {
      layout.rules = (r["rules"] as? [JSON] ?? []).map { rule in
        let hosts = (rule["sourceComponents"] as? [JSON] ?? []).compactMap {
          (($0["componentType"] as? JSON)?["urlMatch"] as? JSON)?.values.first { $0 is String } as? String
        }
        let space = (rule["destination"] as? JSON)?["space"] as? JSON
        // destination.space._0.space._0 = a fixed Space; destination.space._0.mostRecent = the current one.
        let id = ((space?["_0"] as? JSON)?["space"] as? JSON)?["_0"] as? String
        let exact = (rule["sourceComponents"] as? [JSON] ?? []).contains {
          (((($0["componentType"] as? JSON)?["urlMatch"] as? JSON)?["_0"] as? JSON)?.keys.contains { $0 != "contains" }) == true
        }
        return RoutingRule(hosts: hosts, toSpace: space != nil, spaceID: id, exact: exact ? true : nil)
      }
    }
    return layout
  }
}

typealias JSON = [String: Any]

/// Arc keeps the live layout in sidebar.containers[*] (the one with "spaces"). sidebarSyncState is an
/// older sync copy that can be partial or empty, so it is only a fallback.
private struct Parser {
  let src: JSON
  let main: JSON?
  var kids: [String: [JSON]] = [:]
  var byID: [String: JSON] = [:]

  init(root: JSON) {
    let containers = ((root["sidebar"] as? JSON)?["containers"] as? [Any] ?? []).compactMap { $0 as? JSON }
    main = containers.first { $0["spaces"] is [Any] }
    src = main ?? (root["sidebarSyncState"] as? JSON) ?? root
    for v in Self.records(src["items"]) {
      kids[v["parentID"] as? String ?? "", default: []].append(v)
      byID[v["id"] as! String] = v
    }
  }

  /// Records are plain objects (sidebar.containers) or wrapped in {value} (sync state); bare strings are ids.
  static func records(_ any: Any?) -> [JSON] {
    (any as? [Any] ?? []).compactMap { $0 as? JSON }.map { ($0["value"] as? JSON) ?? $0 }.filter { $0["id"] is String }
  }

  func node(_ v: JSON) -> Node? {
    let id = v["id"] as! String, data = v["data"] as? JSON ?? [:], title = v["title"] as? String
    if let tab = data["tab"] as? JSON {
      let url = tab["savedURL"] as? String
      return Node(id: id, kind: .tab, title: title ?? tab["savedTitle"] as? String ?? url ?? "", url: url, children: [])
    }
    if data["splitView"] != nil { return Node(id: id, kind: .split, title: title ?? "", url: nil, children: children(of: id, order: v["childrenIds"])) }
    if data["itemContainer"] != nil || data["list"] != nil {
      return Node(id: id, kind: .folder, title: title ?? "Folder", url: nil, children: children(of: id, order: v["childrenIds"]))
    }
    return nil // welcomeToArc, easels, notes and anything unknown
  }

  func children(of id: String?, order: Any? = nil) -> [Node] {
    guard let id else { return [] }
    // Containers (pinned, today, favorites) are items too; their childrenIds hold the on-screen order.
    let order = (order ?? byID[id]?["childrenIds"]) as? [String] ?? []
    func rank(_ v: JSON) -> Int { order.firstIndex(of: v["id"] as! String) ?? Int.max }
    return (kids[id] ?? []).enumerated()
      .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
      .compactMap { node($0.element) }
  }

  static func profileName(_ p: Any?) -> String {
    guard let p = p as? JSON, p["default"] as? Bool != true else { return "Default" }
    return (((p["custom"] as? JSON)?["_0"] as? JSON)?["directoryBasename"] as? String) ?? "Profile"
  }

  func layout() -> ArcLayout {
    // Profiles pair a key with a container: [{default:true}, "ID", {custom:{_0:{directoryBasename:"Profile 2"}}}, "ID2"].
    let tops = (main?["topAppsContainerIDs"] ?? ((src["container"] as? JSON)?["value"] as? JSON)?["topAppsContainerIDs"]) as? [Any] ?? []
    var favorites: [String: [Node]] = [:]
    for i in stride(from: 0, to: tops.count - 1, by: 2) {
      if let id = tops[i + 1] as? String, !(tops[i] is String) { favorites[Self.profileName(tops[i])] = children(of: id) }
    }
    let spaces = Self.records(src["spaces"] ?? src["spaceModels"]).map { v -> Space in
      let ids = v["containerIDs"] as? [Any] ?? []
      func after(_ label: String) -> String? {
        guard let i = ids.firstIndex(where: { $0 as? String == label }), i + 1 < ids.count else { return nil }
        return ids[i + 1] as? String
      }
      let info = v["customInfo"] as? JSON ?? [:]
      let theme = info["windowTheme"] as? JSON ?? [:]
      let shaded = (theme["primaryColorPalette"] as? JSON)?["shaded"] as? JSON
      let single = ((theme["background"] as? JSON)?["single"] as? JSON).flatMap { $0["_0"] as? JSON }
      let appearance = single?["contentOverBackgroundAppearance"] as? String
      let vibrant = single?["isVibrant"] as? Bool ?? false
      let icon = info["iconType"] as? JSON
      return Space(
        id: v["id"] as! String,
        title: v["title"] as? String ?? "Space",
        icon: (icon?["icon"] ?? icon?["emoji_v2"]) as? String,
        color: shaded.map { c in
          func ch(_ k: String) -> Double { min(1, max(0, (c[k] as? Double) ?? 0)) } // Arc uses extended sRGB, can dip below 0
          let c = RGB(r: ch("red"), g: ch("green"), b: ch("blue"))
          return vibrant && appearance == "dark" ? ThemeColors.arcVibrant(c) : c // as Arc shows it on screen
        },
        dark: appearance == "dark",
        profile: Self.profileName(v["profile"]),
        pinned: children(of: after("pinned")),
        today: children(of: after("unpinned"))
      )
    }
    return ArcLayout(favoritesByProfile: favorites, spaces: spaces, rules: [])
  }
}
