import Foundation

/// Where a tab's site icon comes from. Icons are cached per host ("www." dropped, so apple.com and www.apple.com
/// share one), so every tab of a site shows it, open or not, and it survives restarts.
public enum SiteIcon {
  /// The host an address's icon is kept under, or nil for addresses without one (chrome://, file://, about:).
  public static func host(of url: String?) -> String? {
    guard let url, let c = URLComponents(string: url), ["http", "https"].contains(c.scheme?.lowercased() ?? ""),
          var h = c.host?.lowercased(), !h.isEmpty else { return nil }
    if h.hasPrefix("www.") { h.removeFirst(4) }
    return h
  }

  /// Where to look, in order: the icon Chrome reports for the page (http(s) or an inline data: icon), then the site's
  /// own /favicon.ico and /apple-touch-icon.png (both on the host the tab is on).
  public static func candidates(url: String?, chrome: String?) -> [URL] {
    var out: [URL] = []
    if let chrome, let u = URL(string: chrome), ["http", "https", "data"].contains(u.scheme?.lowercased() ?? "") { out.append(u) }
    if let c = url.flatMap(URLComponents.init(string:)), let scheme = c.scheme?.lowercased(), ["http", "https"].contains(scheme),
       let h = c.host, !h.isEmpty {
      let base = "\(scheme)://\(h)\(c.port.map { ":\($0)" } ?? "")"
      out += ["/favicon.ico", "/apple-touch-icon.png"].compactMap { URL(string: base + $0) }
    }
    return out
  }

  /// The cache file name for a host: its own name when it's plain (letters, digits, dots, dashes), else a hash.
  public static func fileName(_ host: String) -> String {
    let plain = !host.isEmpty && host.count <= 200 && host.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
      && !host.hasPrefix(".")
    return (plain ? host : "h" + String(host.utf8.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1) }, radix: 16)) + ".icon"
  }

  /// The letter shown when no icon could be found: the site's first letter (else the title's), upper case.
  public static func letter(host: String?, title: String) -> String {
    let source = host.map { $0.split(separator: ".").first.map(String.init) ?? $0 } ?? title
    return source.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "•"
  }
}
