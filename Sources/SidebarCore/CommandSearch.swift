import Foundation

/// One row in the command bar.
public struct CommandResult: Identifiable, Equatable, Sendable {
  public enum Kind: Equatable, Sendable {
    /// An existing tab. `space` is set when it lives in another Space (shown as "Drive →", like Arc).
    case tab(nodeID: String, space: String?)
    case url
    case search
  }
  public var kind: Kind
  public var title: String
  public var url: String
  public var id: String {
    switch kind {
    case let .tab(nodeID, _): "tab:" + nodeID
    case .url: "url:" + url
    case .search: "search:" + url
    }
  }
}

/// What the command bar suggests for what's typed. Local only: nothing typed is sent anywhere
/// until the user presses Enter (no live search suggestions from Google).
public enum CommandSearch {
  /// Chrome's own pages, opened as typed (never searched): chrome://extensions, about:blank, view-source:…, file:///….
  public static let browserPageSchemes: Set<String> = ["chrome", "chrome-extension", "about", "view-source", "file"]

  /// An address if the text looks like one ("arc.net", "https://x.com/a", "localhost:3000", Chrome's own pages like
  /// "chrome://extensions"), else nil.
  public static func url(from text: String) -> String? {
    let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty, !q.contains(" ") else { return nil }
    if let colon = q.firstIndex(of: ":") {
      let scheme = q[..<colon].lowercased(), rest = q[colon...]
      // Edge's and Brave's names for the same Chromium pages: Chrome would offer to open another app for them.
      if ["edge", "brave"].contains(scheme), rest.hasPrefix("://") { return "chrome" + rest }
      if browserPageSchemes.contains(scheme), rest.count > 1, URL(string: q) != nil { return q }
    }
    if let u = URL(string: q), let scheme = u.scheme?.lowercased(), ["http", "https"].contains(scheme), u.host() != nil { return q }
    let host = q.split(separator: "/", maxSplits: 1).first.map(String.init) ?? q
    let hostOnly = host.split(separator: ":").first.map(String.init) ?? host
    let labels = hostOnly.split(separator: ".")
    let isLocal = hostOnly == "localhost"
    let looksLikeDomain = labels.count >= 2 && labels.allSatisfy { !$0.isEmpty }
      && labels.last!.count >= 2 && labels.last!.allSatisfy(\.isLetter)
    guard isLocal || looksLikeDomain else { return nil }
    return "https://" + q
  }

  /// Settings › Profiles › Search engine: (name, search address). The choice is saved as "searchEngine".
  public static let engines: [(name: String, url: String)] = [
    ("Google", "https://www.google.com/search"), ("Bing", "https://www.bing.com/search"),
    ("DuckDuckGo", "https://duckduckgo.com/"), ("Ecosia", "https://www.ecosia.org/search"),
    ("Brave", "https://search.brave.com/search"), ("Perplexity", "https://www.perplexity.ai/search"),
  ]
  public static var engine: (name: String, url: String) {
    let name = UserDefaults.standard.string(forKey: "searchEngine")
    return engines.first { $0.name == name } ?? engines[0]
  }

  public static func searchURL(for text: String) -> String {
    var c = URLComponents(string: engine.url)!
    c.queryItems = [URLQueryItem(name: "q", value: text.trimmingCharacters(in: .whitespacesAndNewlines))]
    return c.url!.absoluteString
  }

  /// Rows for `text`. Empty text lists the current Space's tabs. Otherwise: a typed address first,
  /// then matching tabs, with "Search Google" first unless a tab title starts with what's typed.
  public static func results(for text: String, layout: ArcLayout, favorites: [Node], spaceIndex: Int,
                             limit: Int = 8) -> [CommandResult] {
    let q = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    var candidates: [(node: Node, space: Int?)] = favorites.map { ($0, nil) }
    for (i, s) in layout.spaces.enumerated() { candidates += flat(s.pinned + s.today).map { ($0, i) } }

    func row(_ c: (node: Node, space: Int?)) -> CommandResult {
      let other = c.space.flatMap { $0 == spaceIndex ? nil : layout.spaces[$0].title }
      return CommandResult(kind: .tab(nodeID: c.node.id, space: other), title: c.node.title, url: c.node.url ?? "")
    }

    if q.isEmpty {
      let here = layout.spaces.indices.contains(spaceIndex) ? flat(layout.spaces[spaceIndex].today) : []
      return here.prefix(limit).map { row(($0, spaceIndex)) }
    }

    // Best tab matches: title starts with it, then a word in the title does, then the site, then anywhere.
    func score(_ n: Node) -> Int? {
      let title = n.title.lowercased(), host = (n.url.flatMap { URL(string: $0)?.host() } ?? "").lowercased()
      if title.hasPrefix(q) { return 0 }
      if title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(q) }) { return 1 }
      if host.hasPrefix(q) || host.hasPrefix("www." + q) { return 2 }
      if title.contains(q) || host.contains(q) { return 3 }
      return nil
    }
    var seen = Set<String>()
    let tabs = candidates
      .compactMap { c in score(c.node).map { (c, $0) } }
      .sorted { a, b in (a.1, a.0.space == spaceIndex ? 0 : 1) < (b.1, b.0.space == spaceIndex ? 0 : 1) }
      .filter { seen.insert($0.0.node.url ?? $0.0.node.id).inserted }
    let tabRows = tabs.map { row($0.0) }

    var out: [CommandResult] = []
    if let u = url(from: text) { out.append(CommandResult(kind: .url, title: u.replacingOccurrences(of: "https://", with: ""), url: u)) }
    let search = CommandResult(kind: .search, title: "Search \(engine.name) for “\(text.trimmingCharacters(in: .whitespaces))”", url: searchURL(for: text))
    if tabs.first?.1 == 0 { out += tabRows.prefix(1); out.append(search); out += tabRows.dropFirst() }
    else { out.append(search); out += tabRows }
    return Array(out.prefix(limit))
  }

  public static func flat(_ nodes: [Node]) -> [Node] { nodes.flatMap { $0.kind == .tab ? [$0] : flat($0.children) } }
}
