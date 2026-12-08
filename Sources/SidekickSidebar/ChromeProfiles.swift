import AppKit
import SidebarCore

/// Chrome's own list of profiles, read (only) from its "Local State" file: folder names, display names and each
/// profile's colour. Used to start the right Chrome profile, in the welcome and in Settings › Profiles. Nothing else
/// in that file is read. SIDEBAR_CHROME_DIR (tests only) points at a test copy of Chrome's folder.
enum ChromeProfiles {
  struct Info: Identifiable, Equatable {
    let folder: String, name: String
    /// Chrome's highlight colour for the profile, if it has one.
    let color: NSColor?
    var id: String { folder }
  }

  static var root: URL {
    ProcessInfo.processInfo.environment["SIDEBAR_CHROME_DIR"].map { URL(filePath: $0) }
      ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Google/Chrome")
  }
  static var localState: URL { root.appending(path: "Local State") }

  /// Chrome is installed (or a test copy is in use).
  static var installed: Bool {
    ProcessInfo.processInfo.environment["SIDEBAR_BROWSER_APP"] != nil
      || NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") != nil
  }

  private static func profileSection() -> [String: Any]? {
    guard let data = try? Data(contentsOf: localState),
          let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
    return json["profile"] as? [String: Any]
  }

  /// Every Chrome profile in Chrome's own order (Default, Profile 1, Profile 2…).
  static func profiles() -> [Info] {
    let cache = profileSection()?["info_cache"] as? [String: Any] ?? [:]
    return cache.compactMap { folder, v -> Info? in
      guard let v = v as? [String: Any], let name = v["name"] as? String else { return nil }
      let argb = (v["profile_highlight_color"] ?? v["default_avatar_fill_color"]) as? Int
      return Info(folder: folder, name: name, color: argb.map { c in
        NSColor(srgbRed: CGFloat((c >> 16) & 0xFF) / 255, green: CGFloat((c >> 8) & 0xFF) / 255, blue: CGFloat(c & 0xFF) / 255, alpha: 1)
      })
    }
    .sorted { $0.folder.localizedStandardCompare($1.folder) == .orderedAscending }
  }

  /// (folder, name) for every Chrome profile, e.g. ("Default", "Personal"), ("Profile 1", "Work").
  static func list() -> [(folder: String, name: String)] { profiles().map { ($0.folder, $0.name) } }

  /// Which Chrome profile folder each connected extension id belongs to (see ChromeProfileMap).
  /// Profile folders are looked for on disk too: Chrome writes its "Local State" list lazily, so a profile can be in
  /// use (and its extension connected) before the list names it.
  static func folders() -> [String: String] {
    let fm = FileManager.default
    let onDisk = ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).filter { d in
      ChromeProfileMap.storage.contains { fm.fileExists(atPath: root.appending(path: d).appending(path: $0).path) }
    }
    return ChromeProfileMap.scan(chromeRoot: root, folders: Array(Set(onDisk + list().map(\.folder))).sorted())
  }

  /// Opens `url` in a Chrome profile (--profile-directory works whether Chrome is running or not).
  static func open(_ url: String, in folder: String) { launch(["--profile-directory=\(folder)", url]) }

  /// Starts Chrome, or hands a running Chrome a request (a profile, a page), always through Launch Services, so
  /// Chrome runs as its own app. Never as our child process: macOS would then hold us responsible for Chrome
  /// updating its own app bundle ("Sidekick Sidebar was prevented from modifying apps on your Mac").
  /// A running Chrome takes a request only from a new instance, which hands it over and quits.
  /// SIDEBAR_BROWSER_APP / _ARGS (tests only) point at a test copy of Chrome.
  static func launch(_ arguments: [String]) {
    let env = ProcessInfo.processInfo.environment
    guard let app = env["SIDEBAR_BROWSER_APP"].map({ URL(filePath: $0) })
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else { return }
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    config.arguments = (env["SIDEBAR_BROWSER_ARGS"].map { $0.components(separatedBy: "\u{1F}") } ?? []) + arguments
    let id = Bundle(url: app)?.bundleIdentifier ?? "com.google.Chrome"
    config.createsNewApplicationInstance = !arguments.isEmpty && !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    if let dir = env["SIDEBAR_DATA_DIR"] { config.environment = ["SIDEBAR_DATA_DIR": dir] } // reaches the helper Chrome starts
    NSWorkspace.shared.openApplication(at: app, configuration: config) { _, error in
      if let error { NSLog("%@", "Sidebar: couldn't start Chrome: \(error.localizedDescription)") }
    }
  }

  /// Chrome is running (the welcome says "Open Chrome to connect" when it isn't).
  static var running: Bool {
    let id = ProcessInfo.processInfo.environment["SIDEBAR_BROWSER_APP"].flatMap { Bundle(url: URL(filePath: $0))?.bundleIdentifier } ?? "com.google.Chrome"
    return !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
  }
}
