import Flutter
import Photos
import QuickLook
import UIKit

struct SavedFile: Codable {
  /// Path inside Documents. Stored relative because the app's folder moves on every update.
  let uri: String
  let name: String
  let mime: String
  let size: Int64
  /// True when a copy went into the Photos library.
  var photos: Bool? = false
}

struct Job: Codable {
  let id: String
  let url: String
  let kind: String
  let height: Int
  /// Missing in jobs saved before file types could be chosen.
  var format: String? = ""
  var status = Job.queued
  var title = ""
  var site = ""
  var thumb = ""
  var progress = 0.0
  var speed = 0
  var eta = -1
  var item = 1
  var items = 1
  var error = ""
  var files: [SavedFile] = []

  var spec: Spec { Spec(kind: kind, height: height, format: format ?? "") }
  var active: Bool { [Job.queued, Job.running, Job.processing].contains(status) }

  static let queued = "queued", running = "running", processing = "processing"
  static let done = "done", failed = "failed", canceled = "canceled"
}

/// The iOS download core: the same jobs, settings and channel API as the Android side
/// (MainActivity.kt, DownloadService.kt, Store.kt), with yt-dlp running in-process through
/// PyEngine. Lives for the whole app, so the share extension and Shortcuts can add links
/// before Flutter is up.
final class PulldownCore: NSObject {
  static let shared = PulldownCore()
  static let maxShortcuts = 4

  private let fm = FileManager.default
  private let engineQueue = DispatchQueue(label: "pulldown.engine", qos: .userInitiated)
  private var jobs: [Job] = []  // Oldest first.
  private var runningId: String?
  private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
  private var engineVersion = ""
  private var pendingEngine: String?
  private var engineBusy = false
  private var notifyScheduled = false
  private var sink: FlutterEventSink?

  private var documents: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0] }
  private var support: URL {
    let url = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    try? fm.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }
  private var jobsFile: URL { support.appendingPathComponent("jobs.json") }
  private var updatedEngine: URL { support.appendingPathComponent("engine/yt-dlp.zip") }
  private var loginsDir: URL {
    let url = support.appendingPathComponent("logins")
    try? fm.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  var maxItems: Int {
    get { UserDefaults.standard.object(forKey: "maxItems") as? Int ?? 10 }
    set { UserDefaults.standard.set(newValue, forKey: "maxItems") }
  }

  var userAgent: String? {
    get { UserDefaults.standard.string(forKey: "userAgent") }
    set { UserDefaults.standard.set(newValue, forKey: "userAgent") }
  }

  private override init() {
    super.init()
    load()
    PyEngine.setEventHandler { [weak self] id, json in
      guard let data = json.data(using: .utf8),
            let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
      DispatchQueue.main.async { self?.engineEvent(id, event) }
    }
    engineQueue.async { [weak self] in self?.startEngine() }
    NotificationCenter.default.addObserver(
      self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
  }

  // MARK: Storage

  private func load() {
    if let data = try? Data(contentsOf: jobsFile), let saved = try? JSONDecoder().decode([Job].self, from: data) {
      // Anything cut off by the app closing goes back in the queue.
      jobs = saved.map { job in
        var job = job
        if job.status == Job.running || job.status == Job.processing {
          job.status = Job.queued
          job.progress = 0
        }
        return job
      }
    }
  }

  private func save() {
    if let data = try? JSONEncoder().encode(jobs) { try? data.write(to: jobsFile, options: .atomic) }
  }

  private func changed(persist: Bool = true) {
    if persist { save() }
    guard !notifyScheduled else { return }
    notifyScheduled = true
    // Progress arrives many times a second; the UI needs it at most ten times a second.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
      guard let self else { return }
      self.notifyScheduled = false
      self.sink?(self.snapshot())
    }
  }

  private func update(_ id: String, persist: Bool = true, _ change: (inout Job) -> Void) {
    guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
    change(&jobs[i])
    changed(persist: persist)
  }

  func snapshot() -> String {
    let shortcuts = Shared.shortcuts
    var state: [String: Any] = [
      "shortcuts": shortcuts.map(\.dict),
      "logins": logins(),
      "defaultKind": Shared.defaultSpec?.kind ?? "ask",
      "defaultHeight": Shared.defaultSpec?.height ?? 0,
      "maxItems": maxItems,
      "videoFormat": Shared.videoFormat,
      "audioFormat": Shared.audioFormat,
      "audioLanguage": Shared.audioLanguage,
      "engineVersion": engineLabel,
      "engineBusy": engineBusy,
    ]
    let jobData = (try? JSONEncoder().encode(Array(jobs.reversed()))) ?? Data("[]".utf8)
    state["jobs"] = (try? JSONSerialization.jsonObject(with: jobData)) ?? []
    let data = (try? JSONSerialization.data(withJSONObject: state)) ?? Data("{}".utf8)
    return String(decoding: data, as: UTF8.self)
  }

  private var engineLabel: String {
    if engineVersion.isEmpty { return "starting…" }
    if let pendingEngine { return "\(engineVersion) (\(pendingEngine) after restarting Pulldown)" }
    return engineVersion
  }

  // MARK: Adding links (from the app, the share extension and Shortcuts)

  /// Returns false when this link is already downloading in the same format.
  @discardableResult
  func enqueue(url: String, spec: Spec) -> Bool {
    if jobs.contains(where: { $0.active && $0.url == url && $0.spec == spec }) { return false }
    _ = start(url: url, spec: spec)
    return true
  }

  /// Adds a download, or finds the same one already on its way. Returns its id.
  func start(url: String, spec: Spec) -> String {
    if let same = jobs.first(where: { $0.active && $0.url == url && $0.spec == spec }) { return same.id }
    let job = Job(id: UUID().uuidString, url: url, kind: spec.kind, height: spec.height, format: spec.format)
    jobs.append(job)
    changed()
    pump()
    return job.id
  }

  /// Waits until a download has finished, failed or been canceled, or `timeout` seconds pass.
  /// Returns the job as it then is.
  @MainActor
  func wait(for id: String, timeout: TimeInterval) async -> Job? {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      guard let job = jobs.first(where: { $0.id == id }) else { return nil }
      if !job.active { return job }
      try? await Task.sleep(nanoseconds: 300_000_000)
    }
    return jobs.first { $0.id == id }
  }

  /// Links handed over while the app wasn't able to take them directly.
  func drainInbox() {
    for item in Shared.takeInbox() { enqueue(url: item.url, spec: item.spec) }
  }

  /// Handles pulldown://add?url=… from the share extension. Returns true if it was ours.
  func open(_ url: URL) -> Bool {
    guard let handoff = Shared.parseHandoff(url) else { return false }
    if let spec = handoff.spec {
      enqueue(url: handoff.url, spec: spec)
    } else if let spec = Shared.defaultSpec, Shared.shortcuts.isEmpty {
      enqueue(url: handoff.url, spec: spec)
    } else {
      askFormat(for: handoff.url)
    }
    return true
  }

  /// The Shortcuts-app shortcut sends just the link; offer the same choices as the share sheet.
  private func askFormat(for url: String, attempt: Int = 0) {
    // When the link opens the app, its window may not be up yet.
    guard let top = Presenter.top, top.view.window != nil else {
      if attempt < 20 {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.askFormat(for: url, attempt: attempt + 1) }
      } else {
        enqueue(url: url, spec: Shared.defaultSpec ?? Spec(kind: Spec.video, height: 0))
      }
      return
    }
    let sheet = UIAlertController(title: "Download as", message: URL(string: url)?.host ?? url, preferredStyle: .actionSheet)
    var choices = Shared.shortcuts.map { ($0.name, $0.spec) }
    choices += Spec.choices.map { ($0.label, $0) }
    for (title, spec) in choices {
      sheet.addAction(UIAlertAction(title: title, style: .default) { _ in self.enqueue(url: url, spec: spec) })
    }
    sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
    sheet.popoverPresentationController?.sourceView = top.view
    sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
    top.present(sheet, animated: true)
  }

  @objc private func becameActive() {
    drainInbox()
    pump()
  }

  // MARK: The queue

  private func startEngine() {
    guard let app = Bundle.main.resourceURL?.appendingPathComponent("app") else { return }
    var paths = [app.path]
    if fm.fileExists(atPath: updatedEngine.path) { paths.append(updatedEngine.path) }
    paths += [app.appendingPathComponent("yt-dlp.zip").path, app.appendingPathComponent("site").path]
    let failure = PyEngine.start(withPaths: paths)
    var error: NSString?
    let version = failure == nil ? PyEngine.call("version", argument: nil, error: &error) : nil
    DispatchQueue.main.async {
      self.engineVersion = version ?? "couldn't start (\(failure ?? error as String? ?? "unknown"))"
      self.changed(persist: false)
      self.autoUpdateIfStale()
    }
  }

  private func pump() {
    guard runningId == nil, let job = jobs.first(where: { $0.status == Job.queued }) else {
      if runningId == nil { endBackgroundTask() }
      return
    }
    runningId = job.id
    beginBackgroundTask()
    update(job.id) {
      $0.status = Job.running
      $0.progress = 0
      $0.error = ""
    }
    let work = fm.temporaryDirectory.appendingPathComponent("jobs/\(job.id)")
    try? fm.createDirectory(at: work, withIntermediateDirectories: true)
    var args: [String: Any] = [
      "id": job.id, "url": job.url, "kind": job.kind, "height": job.height,
      "dir": work.path, "maxItems": maxItems,
      "format": job.spec.resolvedFormat, "language": languageCode,
    ]
    if let cookies = cookieFile(in: work) {
      args["cookies"] = cookies.path
      if covered(job.url), let userAgent { args["userAgent"] = userAgent }
    }
    let input = String(decoding: try! JSONSerialization.data(withJSONObject: args), as: UTF8.self)
    engineQueue.async {
      var error: NSString?
      let output = PyEngine.call("download", argument: input, error: &error)
      let result = output.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        ?? ["error": (error as String?) ?? "The engine stopped unexpectedly."]
      Task { @MainActor in await self.finish(job.id, result: result, work: work) }
    }
  }

  private func engineEvent(_ id: String, _ event: [String: Any]) {
    update(id, persist: false) { job in
      guard job.status == Job.running || (job.status == Job.processing && event["type"] as? String == "convert")
      else { return }
      switch event["type"] as? String {
      case "meta":
        job.title = event["title"] as? String ?? job.title
        job.thumb = event["thumbnail"] as? String ?? job.thumb
        job.site = event["site"] as? String ?? job.site
        job.item = event["item"] as? Int ?? 1
        job.items = event["items"] as? Int ?? 1
      case "processing":
        job.status = Job.processing
        job.speed = 0
        job.eta = -1
        return
      case "progress":
        job.progress = max(job.progress, min(1, event["fraction"] as? Double ?? 0))
        job.speed = event["speed"] as? Int ?? 0
        job.eta = event["eta"] as? Int ?? -1
      default: break
      }
    }
  }

  @MainActor
  private func finish(_ id: String, result: [String: Any], work: URL) async {
    defer {
      try? fm.removeItem(at: work)
      runningId = nil
      pump()
    }
    guard let job = jobs.first(where: { $0.id == id }), job.status == Job.running else { return }
    if result["canceled"] as? Bool == true { return }
    if let error = result["error"] as? String {
      return update(id) {
        $0.status = Job.failed
        $0.error = Errors.explain(error)
      }
    }
    update(id) {
      $0.status = Job.processing
      $0.speed = 0
      $0.eta = -1
    }
    do {
      var saved: [SavedFile] = []
      for item in result["items"] as? [[String: Any]] ?? [] {
        let files = (item["files"] as? [String] ?? []).map { URL(fileURLWithPath: $0) }
        if let file = files.first { saved.append(try await keep(file)) }
      }
      guard jobs.first(where: { $0.id == id })?.status == Job.processing else { return }
      update(id) {
        $0.status = Job.done
        $0.progress = 1
        $0.files = saved
      }
    } catch {
      update(id) {
        $0.status = Job.failed
        $0.error = error.localizedDescription
      }
    }
  }

  /// Moves a finished file into Documents/Pulldown (the Files app), and copies videos Photos can
  /// play into Photos.
  @MainActor
  private func keep(_ file: URL) async throws -> SavedFile {
    let folder = documents.appendingPathComponent("Pulldown")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    // "Title [id].f137.mp4" → "Title [id].mp4"
    var base = file.deletingPathExtension().lastPathComponent
    if let dot = base.range(of: ".f", options: .backwards), base[dot.upperBound...].allSatisfy({ $0 != " " }) {
      base = String(base[..<dot.lowerBound])
    }
    let output = unique(folder.appendingPathComponent(base).appendingPathExtension(file.pathExtension))
    try fm.moveItem(at: file, to: output)
    var inPhotos = false
    if Media.mime(for: output).hasPrefix("video/") && Media.fitsPhotos(output) {
      inPhotos = await Media.saveToPhotos(output)
    }
    let size = (try? fm.attributesOfItem(atPath: output.path)[.size] as? Int64) ?? 0
    return SavedFile(uri: "Pulldown/" + output.lastPathComponent, name: output.lastPathComponent,
                     mime: Media.mime(for: output), size: size, photos: inPhotos)
  }

  /// The language code to ask the engine for, or "" for the original.
  private var languageCode: String {
    let choice = Shared.audioLanguage
    guard choice == "device" else { return choice }
    if #available(iOS 16, *) { return Locale.current.language.languageCode?.identifier ?? "" }
    return Locale.current.languageCode ?? ""
  }

  private func unique(_ url: URL) -> URL {
    var candidate = url
    var n = 2
    while fm.fileExists(atPath: candidate.path) {
      candidate = url.deletingLastPathComponent()
        .appendingPathComponent("\(url.deletingPathExtension().lastPathComponent) (\(n))")
        .appendingPathExtension(url.pathExtension)
      n += 1
    }
    return candidate
  }

  private func beginBackgroundTask() {
    guard backgroundTask == .invalid else { return }
    // iOS gives an app a little time after it's closed; the download carries on when it's reopened.
    backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "download") { [weak self] in
      self?.endBackgroundTask()
    }
  }

  private func endBackgroundTask() {
    guard backgroundTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(backgroundTask)
    backgroundTask = .invalid
  }

  // MARK: Job actions

  func cancel(_ id: String) {
    // The engine sees this on its next progress tick and stops.
    DispatchQueue.global().async { _ = PyEngine.call("cancel", argument: id, error: nil) }
    update(id) {
      if $0.active { $0.status = Job.canceled }
    }
  }

  func retry(_ id: String) {
    update(id) {
      $0.status = Job.queued
      $0.progress = 0
      $0.error = ""
      $0.files = []
    }
    pump()
  }

  func remove(_ id: String, deleteFiles: Bool) {
    if let job = jobs.first(where: { $0.id == id }) {
      if job.active { cancel(id) }
      if deleteFiles { job.files.forEach { try? fm.removeItem(at: fileURL($0)) } }
    }
    jobs.removeAll { $0.id == id }
    changed()
  }

  func fileURL(_ file: SavedFile) -> URL { documents.appendingPathComponent(file.uri) }

  func files(of id: String) -> [URL] {
    (jobs.first { $0.id == id }?.files ?? []).map(fileURL).filter { fm.fileExists(atPath: $0.path) }
  }

  // MARK: Logins (cookies from sites signed in to inside the app)

  func logins() -> [String] {
    ((try? fm.contentsOfDirectory(atPath: loginsDir.path)) ?? []).sorted()
  }

  func saveLogin(domain: String, cookies: [HTTPCookie]) -> Bool {
    let mine = cookies.filter { cookie in
      let d = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
      return d == domain || d.hasSuffix("." + domain)
    }
    guard !mine.isEmpty else { return false }
    // X still serves some of its API from the old domain.
    let targets = domain == "x.com" ? ["x.com", "twitter.com"] : [domain]
    let lines = targets.flatMap { target in
      mine.map { c in
        let expires = Int(c.expiresDate?.timeIntervalSince1970 ?? 0)
        return [".\(target)", "TRUE", c.path, c.isSecure ? "TRUE" : "FALSE", String(expires), c.name, c.value]
          .joined(separator: "\t")
      }
    }
    try? (lines.joined(separator: "\n") + "\n").write(to: loginsDir.appendingPathComponent(domain), atomically: true, encoding: .utf8)
    changed(persist: false)
    return true
  }

  func forgetLogin(domain: String) {
    try? fm.removeItem(at: loginsDir.appendingPathComponent(domain))
    LoginViewController.clearCookies(domain: domain)
    changed(persist: false)
  }

  /// A private copy for one download; yt-dlp rewrites the file it is given.
  private func cookieFile(in work: URL) -> URL? {
    let parts = logins().compactMap { try? String(contentsOf: loginsDir.appendingPathComponent($0), encoding: .utf8) }
    guard !parts.isEmpty else { return nil }
    let file = work.appendingPathComponent("cookies.txt")
    try? ("# Netscape HTTP Cookie File\n" + parts.joined()).write(to: file, atomically: true, encoding: .utf8)
    return file
  }

  private func covered(_ url: String) -> Bool {
    guard let host = URL(string: url)?.host else { return false }
    return logins().contains { host == $0 || host.hasSuffix("." + $0) }
  }

  // MARK: Engine updates (sites change often, so yt-dlp updates itself every two days)

  private func autoUpdateIfStale() {
    let last = UserDefaults.standard.double(forKey: "engineChecked")
    guard Date().timeIntervalSince1970 - last > 2 * 86400, !jobs.contains(where: \.active) else { return }
    updateEngine { _ in }
  }

  /// Calls back with true when a newer yt-dlp was installed, or an error message.
  func updateEngine(_ done: @escaping (Result<Bool, Error>) -> Void) {
    guard !engineBusy else { return done(.success(false)) }
    engineBusy = true
    changed(persist: false)
    Task {
      let outcome: Result<Bool, Error>
      do { outcome = .success(try await downloadNewerEngine()) } catch { outcome = .failure(error) }
      await MainActor.run {
        self.engineBusy = false
        if case .success = outcome {
          UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "engineChecked")
        }
        self.changed(persist: false)
        done(outcome)
      }
    }
  }

  private func downloadNewerEngine() async throws -> Bool {
    let api = URL(string: "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest")!
    let (data, _) = try await URLSession.shared.data(from: api)
    guard let latest = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["tag_name"] as? String
    else { throw Media.Failure("Couldn't check for updates.") }
    let current = await MainActor.run { self.pendingEngine ?? self.engineVersion }
    guard latest.compare(current, options: .numeric) == .orderedDescending else { return false }

    let file = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/download/\(latest)/yt-dlp")!
    let (temp, response) = try await URLSession.shared.download(from: file)
    let size = (try? fm.attributesOfItem(atPath: temp.path)[.size] as? Int) ?? 0
    guard (response as? HTTPURLResponse)?.statusCode == 200, size > 1_000_000 else {
      throw Media.Failure("Couldn't download the update.")
    }
    try fm.createDirectory(at: updatedEngine.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? fm.removeItem(at: updatedEngine)
    try fm.moveItem(at: temp, to: updatedEngine)
    // Python can't swap a loaded yt-dlp for another, so the new one starts with the next launch.
    await MainActor.run { self.pendingEngine = latest }
    return true
  }
}

// MARK: - Flutter channels

/// Connects lib/bridge.dart to PulldownCore.
final class PulldownPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  private let core = PulldownCore.shared

  static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = PulldownPlugin()
    FlutterEventChannel(name: "pulldown/state", binaryMessenger: registrar.messenger()).setStreamHandler(plugin)
    registrar.addMethodCallDelegate(
      plugin, channel: FlutterMethodChannel(name: "pulldown/actions", binaryMessenger: registrar.messenger()))
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    core.attach(events)
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    core.attach(nil)
    return nil
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let id = args["id"] as? String ?? ""
    func spec() -> Spec {
      Spec(kind: args["kind"] as? String ?? Spec.video, height: args["height"] as? Int ?? 0,
           format: args["format"] as? String ?? "")
    }

    switch call.method {
    case "add":
      guard let url = Shared.findUrl(args["text"] as? String) else {
        return result(FlutterError(code: "no_link", message: "That doesn't contain a link.", details: nil))
      }
      return result(core.enqueue(url: url, spec: spec()))
    case "cancel": core.cancel(id)
    case "retry": core.retry(id)
    case "remove": core.remove(id, deleteFiles: args["deleteFiles"] as? Bool ?? false)
    case "open":
      let files = core.files(of: id)
      guard !files.isEmpty else {
        return result(FlutterError(code: "missing", message: "That file is no longer on this phone.", details: nil))
      }
      Presenter.preview(files, start: args["index"] as? Int ?? 0)
    case "share":
      let files = core.files(of: id)
      guard !files.isEmpty else {
        return result(FlutterError(code: "missing", message: "That file is no longer on this phone.", details: nil))
      }
      Presenter.share(files)
    case "setDefault":
      Shared.defaultSpec = args["kind"] as? String == "ask" ? nil : spec()
      core.refresh()
    case "setOption":
      let value = args["value"] as? String ?? ""
      switch args["key"] as? String {
      case "videoFormat": Shared.videoFormat = value
      case "audioFormat": Shared.audioFormat = value
      case "audioLanguage": Shared.audioLanguage = value
      default: break
      }
      core.refresh()
    case "installShortcut":
      // Shortcuts names the imported shortcut after the file.
      let file = FileManager.default.temporaryDirectory.appendingPathComponent("Download with Pulldown.shortcut")
      guard let bundled = Bundle.main.url(forResource: "DownloadWithPulldown", withExtension: "signedshortcut") else {
        return result(FlutterError(code: "missing", message: "The shortcut file is missing from the app.", details: nil))
      }
      try? FileManager.default.removeItem(at: file)
      do { try FileManager.default.copyItem(at: bundled, to: file) } catch {
        return result(FlutterError(code: "missing", message: "Couldn't prepare the shortcut.", details: nil))
      }
      // The shortcut saves to Photos while Pulldown is in the background, where iOS can't ask.
      Task {
        _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        await MainActor.run { Presenter.share([file]) }
      }
    case "setMaxItems":
      core.maxItems = args["value"] as? Int ?? 10
      core.refresh()
    case "saveShortcut":
      let edited = Shortcut(id: args["id"] as? String ?? UUID().uuidString, name: args["name"] as? String ?? "", spec: spec())
      var list = Shared.shortcuts
      if let i = list.firstIndex(where: { $0.id == edited.id }) {
        list[i] = edited
      } else if list.count < PulldownCore.maxShortcuts {
        list.append(edited)
      }
      Shared.shortcuts = list
      core.refresh()
    case "deleteShortcut":
      Shared.shortcuts = Shared.shortcuts.filter { $0.id != id }
      core.refresh()
    case "pinShortcut":
      return result(false) // iPhones have no pinned shortcuts; the Shortcuts app covers this.
    case "login":
      Presenter.present(LoginViewController(domain: args["domain"] as? String ?? ""))
    case "logout":
      core.forgetLogin(domain: args["domain"] as? String ?? "")
    case "updateEngine":
      core.updateEngine { outcome in
        switch outcome {
        case .success(let newer): result(newer)
        case .failure:
          result(FlutterError(code: "update", message: "Couldn't update. Check your connection and try again.", details: nil))
        }
      }
      return
    default:
      return result(FlutterMethodNotImplemented)
    }
    result(nil)
  }
}

extension PulldownCore {
  func attach(_ events: FlutterEventSink?) {
    sink = events
    events?(snapshot())
  }

  func refresh() { changed(persist: false) }
}

// MARK: - Showing native screens over Flutter

enum Presenter {
  static var top: UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.first as? UIWindowScene
    var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    return top
  }

  static func present(_ controller: UIViewController) {
    top?.present(controller, animated: true)
  }

  static func share(_ files: [URL]) {
    let sheet = UIActivityViewController(activityItems: files, applicationActivities: nil)
    if let view = top?.view {
      sheet.popoverPresentationController?.sourceView = view
      sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 80, width: 1, height: 1)
    }
    present(sheet)
  }

  static func preview(_ files: [URL], start: Int) {
    let source = PreviewSource(files)
    let controller = QLPreviewController()
    controller.dataSource = source
    controller.currentPreviewItemIndex = min(max(0, start), files.count - 1)
    objc_setAssociatedObject(controller, &PreviewSource.key, source, .OBJC_ASSOCIATION_RETAIN)
    present(controller)
  }
}

private final class PreviewSource: NSObject, QLPreviewControllerDataSource {
  static var key = 0
  let files: [URL]
  init(_ files: [URL]) { self.files = files }
  func numberOfPreviewItems(in controller: QLPreviewController) -> Int { files.count }
  func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
    files[index] as NSURL
  }
}
