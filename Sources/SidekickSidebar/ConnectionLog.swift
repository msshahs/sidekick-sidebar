import CryptoKit
import Foundation

/// A tiny record of browser connections, kept in every build so a connection problem can be diagnosed later:
/// time, what happened (app started, hello, closed, pause, resume) and short hashes of the profile id and Chrome
/// profile folder. No titles, addresses or names. In the app's own folder on this Mac only; never sent anywhere.
@MainActor enum ConnectionLog {
  static var file: URL { AppDelegate.folder.appending(path: "connections.log") }

  static func add(_ event: String, profile: String?, folder: String?, detail: String? = nil) {
    func hash(_ s: String?) -> String {
      s.map { SHA256.hash(data: Data($0.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined() } ?? "-"
    }
    let line = "\(Date.now.formatted(.iso8601)) \(event) profile=\(hash(profile)) folder=\(hash(folder))\(detail.map { " \($0)" } ?? "")\n"
    let data = Data(line.utf8)
    if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(data); try? h.close() }
    else { try? data.write(to: file); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
    // Small: one previous file, then start over.
    if let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int, size > 200_000 {
      let old = AppDelegate.folder.appending(path: "connections.old.log")
      try? FileManager.default.removeItem(at: old); try? FileManager.default.moveItem(at: file, to: old)
    }
  }
}
