import Foundation

/// Code used by both the app and its share extension. The two are separate programs; they share
/// settings through the App Group, and the extension hands links over with a pulldown:// URL.
enum Shared {
  static let appGroup = "group.com.example.pulldown"
  static let scheme = "pulldown"

  /// Falls back to the app's own settings if the App Group isn't available (for example when the
  /// signing account can't use App Groups); the extension then offers the standard formats.
  static let defaults = UserDefaults(suiteName: appGroup) ?? .standard

  private static let link = try! NSRegularExpression(pattern: #"https?://[^\s<>"]+"#, options: .caseInsensitive)

  /// Share text is often "Check this out! https://…", so pick the link out of it.
  static func findUrl(_ text: String?) -> String? {
    guard let text, let match = link.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          let range = Range(match.range, in: text) else { return nil }
    var url = String(text[range])
    while let last = url.last, ".,;)]!'".contains(last) { url.removeLast() }
    return url
  }

  /// pulldown://add?url=…&kind=…&height=…
  static func handoffURL(url: String, spec: Spec) -> URL {
    var parts = URLComponents()
    parts.scheme = scheme
    parts.host = "add"
    parts.queryItems = [
      URLQueryItem(name: "url", value: url),
      URLQueryItem(name: "kind", value: spec.kind),
      URLQueryItem(name: "height", value: String(spec.height)),
      URLQueryItem(name: "format", value: spec.format),
    ]
    return parts.url!
  }

  /// No kind means "ask" (the Shortcuts-app shortcut sends only the link). The url value can be
  /// whole shared text; the link is picked out of it.
  static func parseHandoff(_ url: URL) -> (url: String, spec: Spec?)? {
    guard url.scheme == scheme, url.host == "add",
          let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
          let link = findUrl(items.first(where: { $0.name == "url" })?.value) else { return nil }
    func value(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }
    let spec = value("kind").map {
      Spec(kind: $0, height: Int(value("height") ?? "") ?? 0, format: value("format") ?? "")
    }
    return (link, spec?.kind == "ask" ? nil : spec)
  }

  // MARK: Inbox, for links the extension couldn't hand over directly

  static func addToInbox(url: String, spec: Spec) {
    var list = defaults.array(forKey: "inbox") as? [[String: Any]] ?? []
    list.append(["url": url, "kind": spec.kind, "height": spec.height, "format": spec.format])
    defaults.set(list, forKey: "inbox")
  }

  static func takeInbox() -> [(url: String, spec: Spec)] {
    let list = defaults.array(forKey: "inbox") as? [[String: Any]] ?? []
    guard !list.isEmpty else { return [] }
    defaults.removeObject(forKey: "inbox")
    return list.compactMap { item in
      guard let url = item["url"] as? String, let kind = item["kind"] as? String else { return nil }
      return (url, Spec(kind: kind, height: item["height"] as? Int ?? 0, format: item["format"] as? String ?? ""))
    }
  }

  // MARK: Settings the extension reads

  static var shortcuts: [Shortcut] {
    get {
      (defaults.array(forKey: "shortcuts") as? [[String: Any]] ?? []).compactMap(Shortcut.init(dict:))
    }
    set { defaults.set(newValue.map(\.dict), forKey: "shortcuts") }
  }

  /// File types used when a format doesn't name one.
  static var videoFormat: String {
    get { defaults.string(forKey: "videoFormat") ?? "mp4" }
    set { defaults.set(newValue, forKey: "videoFormat") }
  }

  static var audioFormat: String {
    get { defaults.string(forKey: "audioFormat") ?? "mp3" }
    set { defaults.set(newValue, forKey: "audioFormat") }
  }

  /// A language code, "" for the original language, or "device" for the phone's language.
  static var audioLanguage: String {
    get { defaults.string(forKey: "audioLanguage") ?? "" }
    set { defaults.set(newValue, forKey: "audioLanguage") }
  }

  /// nil means "ask me each time".
  static var defaultSpec: Spec? {
    get {
      guard let kind = defaults.string(forKey: "defaultKind"), kind != "ask" else { return nil }
      return Spec(kind: kind, height: defaults.integer(forKey: "defaultHeight"))
    }
    set {
      defaults.set(newValue?.kind ?? "ask", forKey: "defaultKind")
      defaults.set(newValue?.height ?? 0, forKey: "defaultHeight")
    }
  }
}

/// What to download: a video capped at `height` (0 = best available), or audio, saved as
/// `format` ("mp4", "mkv", "mp3", "original"…; empty = the default from Settings).
struct Spec: Equatable, Hashable {
  let kind: String
  let height: Int
  var format = ""

  static let video = "video"
  static let audio = "audio"
  static let choices = [
    Spec(kind: video, height: 0), Spec(kind: video, height: 1080), Spec(kind: video, height: 720),
    Spec(kind: video, height: 480), Spec(kind: video, height: 360), Spec(kind: audio, height: 0),
  ]

  var isAudio: Bool { kind == Spec.audio }

  /// Same wording as Spec.label in lib/models.dart.
  var label: String {
    let type = format.isEmpty ? "" : format == "original" ? " original" : " \(format.uppercased())"
    if isAudio { return format.isEmpty ? "Audio only" : "Audio (\(type.trimmingCharacters(in: .whitespaces)))" }
    return (height == 0 ? "Best quality" : "\(height)p") + (type.isEmpty ? (height == 0 ? "" : " video") : type)
  }

  /// The file type to make, with the Settings default filled in.
  var resolvedFormat: String { format.isEmpty ? (isAudio ? Shared.audioFormat : Shared.videoFormat) : format }
}

struct Shortcut: Equatable {
  let id: String
  let name: String
  let spec: Spec

  init(id: String, name: String, spec: Spec) {
    self.id = id
    self.name = name
    self.spec = spec
  }

  init?(dict: [String: Any]) {
    guard let id = dict["id"] as? String, let name = dict["name"] as? String,
          let kind = dict["kind"] as? String else { return nil }
    self.init(id: id, name: name,
              spec: Spec(kind: kind, height: dict["height"] as? Int ?? 0, format: dict["format"] as? String ?? ""))
  }

  var dict: [String: Any] { ["id": id, "name": name, "kind": spec.kind, "height": spec.height, "format": spec.format] }
}
