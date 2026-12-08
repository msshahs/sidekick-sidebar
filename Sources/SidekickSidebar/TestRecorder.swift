import AppKit
import CryptoKit

/// Help › Record Test Session: a timestamped log of what the sidebars do during a hands-on test, so a problem can be
/// diagnosed afterwards. Screens, sidebars (made, moved, merged), the active one, page windows moving, row clicks
/// (kind only), the profile and Space each sidebar shows, browsers connecting and leaving. Ids and short hashes only:
/// no titles, addresses or profile names. Off by default (the "recordTestSession" setting). In the app's own folder
/// (test-session-<time>.log); never sent anywhere.
@MainActor enum TestRecorder {
  private static var file: URL?
  static var on: Bool { UserDefaults.standard.bool(forKey: "recordTestSession") }

  static func hash(_ s: String?) -> String {
    s.map { SHA256.hash(data: Data($0.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined() } ?? "-"
  }

  static func log(_ event: String, _ fields: KeyValuePairs<String, Any> = [:]) {
    guard on else { file = nil; return } // turning it off ends the session; turning it on again starts a new file
    if file == nil {
      let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
      file = AppDelegate.folder.appending(path: "test-session-\(f.string(from: .now)).log")
    }
    guard let file else { return }
    let line = "\(Date.now.formatted(.iso8601.time(includingFractionalSeconds: true))) \(event)"
      + fields.map { " \($0.key)=\($0.value)" }.joined() + "\n"
    if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
    else { try? Data(line.utf8).write(to: file); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
  }

  static func rect(_ r: CGRect) -> String { "\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width))x\(Int(r.height))" }
}
