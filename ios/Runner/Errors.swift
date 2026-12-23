import Foundation

/// yt-dlp's errors in words a person can act on. Same wording as YtDlp.explain on Android.
enum Errors {
  static func explain(_ error: String) -> String {
    let e = error.lowercased()
    func has(_ s: String...) -> Bool { s.contains { e.contains($0) } }
    switch true {
    case has("drm"): return "This video is copy-protected (DRM), so it can't be downloaded."
    case has("live stream"): return "This is a live stream that's still going, so it can't be downloaded yet."
    case has("not a bot"):
      return "YouTube is blocking this network for now. Try again later or switch between Wi-Fi and mobile data."
    case has("no space left"): return "Your phone is out of storage. Free some space, then retry."
    case has("http error 404", "http error 410"): return "This video is unavailable or has been removed."
    case has("http error 429"): return "The site is limiting downloads right now. Wait a few minutes, then retry."
    case has("http error 403"): return "The site refused the download. Sign in to it under Settings, then retry."
    case has("unable to download webpage", "name resolution", "nodename nor servname", "timed out",
             "network is unreachable", "connection reset", "internet connection appears to be offline"):
      return "Couldn't reach the site. Check your connection, then retry."
    case has("unsupported url"): return "No downloadable video was found at this link."
    case has("no video in this post", "no video could be found", "no video formats"): return "This post has no video in it."
    case has("login", "log in", "logged-in", "cookies", "sign in", "private", "empty media response",
             "rate-limit", "registered users"):
      return "This post needs an account. Sign in to the site under Settings, then retry."
    case has("not available in your country", "geo restrict", "geo-restrict"):
      return "The owner hasn't made this video available in your country."
    case has("removed", "unavailable"): return "This video is unavailable or has been removed."
    default:
      var message = error.trimmingCharacters(in: .whitespacesAndNewlines)
      if message.hasPrefix("ERROR:") { message = String(message.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
      return message.isEmpty ? "The download failed. Retry, or update the engine in Settings." : String(message.prefix(200))
    }
  }
}
