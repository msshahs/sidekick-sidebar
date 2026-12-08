import CryptoKit
import Foundation
import Security

/// Everything the app remembers between launches. Titles, URLs and layout only: never passwords,
/// cookies or history (those stay inside each browser).
public struct SavedState: Codable, Sendable, Equatable {
  public var version = 1
  public var layout: ArcLayout
  public var archive: [SidebarState.Closed]
  public var spaceIndex: Int
  public var collapsed: Set<String>
  public var selectedTab: String?
  /// When each tab was last shown (for "Archive tabs after"). Optional, so older saves still load.
  public var lastActive: [String: Date]? = nil
}

/// Where the 256-bit encryption key comes from.
public protocol KeyProvider: Sendable { func key() throws -> SymmetricKey }

/// Saves state encrypted (AES-GCM) on this Mac only.
/// Safety: writes are atomic (temp file + rename), one backup per day is kept for 14 days,
/// and a damaged file falls back to the newest good backup instead of starting empty.
public struct Store: Sendable {
  public let folder: URL
  let keys: any KeyProvider
  let keepBackups = 14

  public init(folder: URL, keys: any KeyProvider) { (self.folder, self.keys) = (folder, keys) }

  var file: URL { folder.appending(path: "state.bin") }
  var backups: URL { folder.appending(path: "Backups") }

  public func save(_ state: SavedState, now: Date = .now) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: backups, withIntermediateDirectories: true)
    let sealed = try AES.GCM.seal(JSONEncoder().encode(state), using: keys.key()).combined!
    let backup = backups.appending(path: "state-\(Self.day(now)).bin") // today's backup = latest save of the day
    for url in [file, backup] { try sealed.write(to: url, options: .atomic) }
    // Only this user can open the folder or read the files.
    for url in [folder, backups] { try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path) }
    for url in [file, backup] { try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
    let old = try backupFiles().dropLast(keepBackups)
    for f in old { try? FileManager.default.removeItem(at: f) }
  }

  /// nil when nothing was ever saved (first launch). Throws only if every copy is unreadable.
  public func load() throws -> SavedState? {
    let candidates = [file] + (try backupFiles()).reversed()
    guard candidates.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
    var lastError: Error?
    for url in candidates where FileManager.default.fileExists(atPath: url.path) {
      do { return try decode(Data(contentsOf: url)) } catch { lastError = error }
    }
    throw lastError!
  }

  func decode(_ data: Data) throws -> SavedState {
    let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: keys.key())
    return try JSONDecoder().decode(SavedState.self, from: plain)
  }

  /// Settings › Advanced › Reset Everything: the saved Spaces and every backup go to the Trash (not deleted), so
  /// the next launch starts fresh and load() has nothing to fall back to.
  public func trashSaved(_ trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
    for url in [file, backups] where FileManager.default.fileExists(atPath: url.path) { try trash(url) }
  }

  /// Oldest first (names sort by date).
  func backupFiles() throws -> [URL] {
    guard FileManager.default.fileExists(atPath: backups.path) else { return [] }
    return try FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
      .filter { $0.lastPathComponent.hasPrefix("state-") }
      .sorted { $0.lastPathComponent < $1.lastPathComponent }
  }

  static func day(_ d: Date) -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
    return f.string(from: d)
  }
}

/// Release builds: the key lives in the macOS Keychain, readable only by this app, never synced off the Mac.
public struct KeychainKeys: KeyProvider {
  let service: String
  /// A development build's key file (FileKeys). Adopted once when the Keychain has no key yet, so data saved by a
  /// development build stays readable after switching to a release build. The file is left in place.
  let legacy: URL?
  public init(service: String, adopting legacy: URL? = nil) { (self.service, self.legacy) = (service, legacy) }

  public func key() throws -> SymmetricKey {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: "storage-key", kSecReturnData as String: true]
    var out: AnyObject?
    let found = SecItemCopyMatching(query as CFDictionary, &out)
    if found == errSecSuccess, let data = out as? Data { return SymmetricKey(data: data) }
    // Only a missing item may create one: a denied or locked Keychain must never replace the key the data uses.
    guard found == errSecItemNotFound else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(found)) }
    let old = legacy.flatMap { try? Data(contentsOf: $0) }.flatMap { $0.count == 32 ? $0 : nil }
    let new = old ?? SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                              kSecAttrAccount as String: "storage-key",
                              kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                              kSecValueData as String: new]
    let status = SecItemAdd(add as CFDictionary, nil)
    guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    return SymmetricKey(data: new)
  }
}

/// Settings saved by the "Sidebar Dev" build (another bundle id) carry over once. The old copy is left as it was,
/// and a setting already made in the new app is never replaced.
public enum DefaultsMigration {
  public static let oldDomain = "dev.sidebarapp.dev"
  static let marker = "migratedFromSidebarDev"

  /// Reset Everything: every setting of this app goes. The one-time carry-over stays done, so the old build's
  /// settings (its "welcome finished") don't come back.
  public static func reset(_ defaults: UserDefaults, domain: String) {
    defaults.removePersistentDomain(forName: domain)
    defaults.set(true, forKey: marker)
  }

  public static func run(from old: [String: Any]?, into defaults: UserDefaults) {
    guard !defaults.bool(forKey: marker) else { return }
    for (key, value) in old ?? [:] where defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
    defaults.set(true, forKey: marker)
  }
}

/// Development builds: unsigned binaries change on every rebuild, so a Keychain key would trigger a
/// macOS password prompt each launch. A key file readable only by this user is used instead.
// shortcut: dev-only key file; release builds use KeychainKeys.
public struct FileKeys: KeyProvider {
  let url: URL
  public init(url: URL) { self.url = url }
  public func key() throws -> SymmetricKey {
    if let data = try? Data(contentsOf: url), data.count == 32 { return SymmetricKey(data: data) }
    let new = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try new.write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    return SymmetricKey(data: new)
  }
}
