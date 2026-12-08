import Foundation

// MARK: - The welcome and its pages

/// The first-run welcome: setup first (browsers, Chrome profiles, Arc), then a short tour, then a few
/// preferences. Pure logic; the views read it. Pages that don't apply (no Chrome, no Arc) are left out.
/// Raw values are saved (where an unfinished welcome stopped): 4 was the Safari page, so the tour keeps 5 and up.
public enum OnboardingPage: Int, CaseIterable, Codable, Sendable {
  case welcome, browsers, chrome, arc
  case tourSidebar = 5, tourCommandBar, tourPins, tourLibrary, tourPause
  case preferences, done

  public var isTour: Bool { (Self.tourSidebar.rawValue...Self.tourPause.rawValue).contains(rawValue) }
  public var isSetup: Bool { [.browsers, .chrome, .arc].contains(self) }
}

public struct Onboarding: Equatable, Sendable {
  /// What this Mac has, which decides the pages.
  public struct Mac: Equatable, Sendable {
    public var hasChrome: Bool, hasArc: Bool
    public init(hasChrome: Bool, hasArc: Bool) { (self.hasChrome, self.hasArc) = (hasChrome, hasArc) }
  }

  public let pages: [OnboardingPage]
  public private(set) var page: OnboardingPage

  public init(mac: Mac, page: OnboardingPage = .welcome) {
    pages = OnboardingPage.allCases.filter { p in
      switch p {
      case .chrome: mac.hasChrome
      case .arc: mac.hasArc
      default: true
      }
    }
    // A saved page that no longer applies (Arc was removed meanwhile) resumes at the next one that does.
    self.page = pages.first { $0.rawValue >= page.rawValue } ?? .done
  }

  public var index: Int { pages.firstIndex(of: page) ?? 0 }
  public var isFirst: Bool { page == .welcome }
  public var isLast: Bool { page == .done }

  public mutating func next() { if index + 1 < pages.count { page = pages[index + 1] } }
  public mutating func back() { if index > 0 { page = pages[index - 1] } }
  public mutating func go(to p: OnboardingPage) { if pages.contains(p) { page = p } }
  /// Tour pages: "Skip Tour" goes straight to the preferences (the last choices).
  public mutating func skipTour() { if page.isTour { page = .preferences } }
}

// MARK: - Who sees what at launch

public enum FirstRun {
  public enum Decision: Equatable, Sendable {
    /// The welcome, from the start or where the user left it.
    case onboarding(OnboardingPage)
    /// Someone who used the app before this welcome existed: one small "What's new" card, once.
    case whatsNew
    case nothing
  }

  /// - hasSavedState: the app has saved Spaces (anyone who used it before).
  /// - finished: the welcome was completed or skipped.
  /// - savedPage: where an unfinished welcome stopped (the app quit mid-way).
  /// - remindExtension: the welcome promised a reminder because the Chrome extension wasn't out yet, and now it is.
  public static func decide(hasSavedState: Bool, finished: Bool, savedPage: OnboardingPage?, whatsNewSeen: Bool,
                            remindExtension: Bool = false) -> Decision {
    if finished { return remindExtension ? .onboarding(.chrome) : .nothing }
    if let savedPage { return .onboarding(savedPage) }
    if !hasSavedState { return .onboarding(.welcome) }
    return whatsNewSeen ? .nothing : .whatsNew
  }
}

// MARK: - Import from Arc: what, and into which profile

/// The Arc import page: every Arc Space with what it holds, whether it's already here, whether to bring it, and
/// which sidebar profile (a Chrome profile) it goes to. Importing only adds; nothing here is replaced.
public struct ArcImportPlan: Equatable, Sendable {
  public struct Choice: Equatable, Sendable, Identifiable {
    public let space: Space
    public var id: String { space.id }
    public let pinned: Int, today: Int, folders: Int
    /// Imported before (same Space id): never imported twice.
    public let alreadyHere: Bool
    public var include: Bool
    /// The sidebar profile key it goes to.
    public var target: String
  }

  public private(set) var choices: [Choice]
  public let arc: ArcLayout
  /// Arc's own profiles in the order they first appear (each Space and favorites list names one).
  public let arcProfiles: [String]
  /// Arc profile → sidebar profile, for the favorites (a Space can be moved to another profile on its own).
  public private(set) var profileTarget: [String: String]

  /// - targets: the sidebar profiles to import into, in order (the chosen Chrome profiles).
  ///   Arc's first profile goes to the first, its second to the second, and so on; extra Arc profiles join the first.
  public init(arc: ArcLayout, existing: ArcLayout, targets: [String]) {
    self.arc = arc
    var order: [String] = []
    for p in arc.spaces.map(\.profile) + arc.favoritesByProfile.keys.sorted() where !order.contains(p) { order.append(p) }
    arcProfiles = order
    let fallback = targets.first ?? "Default"
    var map: [String: String] = [:]
    for (i, p) in order.enumerated() { map[p] = targets.indices.contains(i) ? targets[i] : fallback }
    profileTarget = map
    let have = Set(existing.spaces.map(\.id))
    choices = arc.spaces.map { s in
      let all = Self.flat(s.pinned + s.today)
      return Choice(space: s, pinned: Self.tabs(s.pinned), today: Self.tabs(s.today), folders: all.filter { $0.kind == .folder }.count,
                    alreadyHere: have.contains(s.id), include: !have.contains(s.id), target: map[s.profile] ?? fallback)
    }
  }

  static func flat(_ n: [Node]) -> [Node] { n.flatMap { [$0] + flat($0.children) } }
  static func tabs(_ n: [Node]) -> Int { flat(n).filter { $0.kind == .tab }.count }

  public var newSpaces: Int { choices.filter { !$0.alreadyHere }.count }
  public var selected: [Choice] { choices.filter { $0.include && !$0.alreadyHere } }
  public var favorites: Int { arc.favoritesByProfile.values.map(Self.tabs).reduce(0, +) }
  public var rules: Int { arc.rules.count }
  public var nothingNew: Bool { newSpaces == 0 }

  public mutating func set(_ id: String, include: Bool) {
    if let i = choices.firstIndex(where: { $0.id == id }), !choices[i].alreadyHere { choices[i].include = include }
  }
  public mutating func set(_ id: String, target: String) {
    if let i = choices.firstIndex(where: { $0.id == id }) { choices[i].target = target }
  }
  /// Every Space of one Arc profile to one sidebar profile (and that profile's favorites with them).
  public mutating func set(arcProfile: String, target: String) {
    profileTarget[arcProfile] = target
    for i in choices.indices where choices[i].space.profile == arcProfile { choices[i].target = target }
  }
  public mutating func includeAll(_ on: Bool) { for i in choices.indices where !choices[i].alreadyHere { choices[i].include = on } }

  /// What gets added: the chosen Spaces moved to their profiles, each Arc profile's favorites (to its profile, if
  /// it has none yet), and the routes that point at a chosen Space or at no Space in particular.
  public var result: ArcLayout {
    let picked = selected
    let ids = Set(picked.map(\.id))
    var favorites: [String: [Node]] = [:]
    for (p, f) in arc.favoritesByProfile where !f.isEmpty {
      let to = profileTarget[p] ?? choices.first?.target ?? "Default"
      if favorites[to] == nil { favorites[to] = f }
    }
    return ArcLayout(favoritesByProfile: picked.isEmpty ? [:] : favorites,
                     spaces: picked.map { c in var s = c.space; s.profile = c.target; return s },
                     rules: picked.isEmpty ? [] : arc.rules.filter { $0.spaceID.map(ids.contains) ?? true })
  }
}

// MARK: - Which Chrome profile an extension belongs to

/// The extension gives each Chrome profile a random id (chrome.storage) and says it when it connects. Chrome keeps
/// an extension's storage in that profile's own folder ("<Chrome>/<Profile 1>/Local Extension Settings/<extension
/// id>/"), so finding the id in a profile's folder says which Chrome profile it is: exact, offline, no new
/// permission, any number of profiles. Only our own extension's storage folders are read, nothing else of Chrome's.
public enum ChromeProfileMap {
  public static let storage = ["Local Extension Settings", "Sync Extension Settings"]
  static let uuid = try! NSRegularExpression(pattern: "[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}")

  /// Extension profile id → Chrome profile folder ("Default", "Profile 1"…), for every folder whose storage holds one.
  public static func scan(chromeRoot: URL, folders: [String], extensionIDs: [String] = ChromeHelper.extensionIDs) -> [String: String] {
    var out: [String: String] = [:]
    let fm = FileManager.default
    for folder in folders {
      for kind in storage {
        for ext in extensionIDs {
          let dir = chromeRoot.appending(path: folder).appending(path: kind).appending(path: ext)
          let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
          // LevelDB: the write log (*.log) and sorted tables (*.ldb). Our only stored id is the profile id.
          for f in files where ["log", "ldb"].contains(f.pathExtension) {
            guard let data = try? Data(contentsOf: f), data.count < 4_000_000 else { continue }
            let text = String(decoding: data, as: UTF8.self)
            for m in uuid.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
              if let r = Range(m.range, in: text) { out[String(text[r])] = folder }
            }
          }
        }
      }
    }
    return out
  }
}
