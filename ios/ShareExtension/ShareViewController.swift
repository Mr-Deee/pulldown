import UIKit
import UniformTypeIdentifiers

/// "Pulldown" in every app's share sheet. Shows the person's shortcuts and the standard formats;
/// picking one opens Pulldown, which downloads the link. (Share extensions get very little
/// memory and time, so yt-dlp can't run in here.)
final class ShareViewController: UITableViewController {
  private var url: String?
  private var message: String?
  private var rows: [[(title: String, detail: String?, spec: Spec)]] = []
  private var headers: [String] = []

  init() { super.init(style: .insetGrouped) }
  required init?(coder: NSCoder) { super.init(coder: coder) }

  override func viewDidLoad() {
    super.viewDidLoad()
    title = "Pulldown"
    navigationItem.leftBarButtonItem = UIBarButtonItem(
      systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.close() })
    tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
    buildRows()
    findLink { [weak self] link in
      guard let self else { return }
      self.url = link
      if link == nil { self.message = "There's no link in what you shared." }
      self.tableView.reloadData()
      // As on Android: with a default format and nothing else to choose from, just start.
      if let link, let spec = Shared.defaultSpec, Shared.shortcuts.isEmpty {
        self.start(url: link, spec: spec)
      }
    }
  }

  private func buildRows() {
    let shortcuts = Shared.shortcuts
    if !shortcuts.isEmpty {
      headers.append("Your shortcuts")
      rows.append(shortcuts.map { ($0.name, $0.spec.label, $0.spec) })
    }
    var formats = Spec.choices
    let preferred = Shared.defaultSpec
    if let preferred, let i = formats.firstIndex(of: preferred) { formats.insert(formats.remove(at: i), at: 0) }
    headers.append("Download as")
    rows.append(formats.map { ($0.label, $0 == preferred ? "Default" : nil, $0) })
  }

  // MARK: Reading what was shared

  private func findLink(_ done: @escaping (String?) -> Void) {
    let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
    let group = DispatchGroup()
    var found: [String] = []
    let lock = NSLock()
    for provider in providers {
      for type in [UTType.url, UTType.plainText] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
        group.enter()
        provider.loadItem(forTypeIdentifier: type.identifier) { item, _ in
          var text: String?
          if let url = item as? URL { text = url.isFileURL ? nil : url.absoluteString }
          else if let string = item as? String { text = string }
          else if let data = item as? Data { text = String(data: data, encoding: .utf8) }
          if let link = Shared.findUrl(text) {
            lock.lock(); found.append(link); lock.unlock()
          }
          group.leave()
        }
      }
    }
    // Some apps also share their own text; any web link in it will do.
    let contentText = (extensionContext?.inputItems as? [NSExtensionItem])?
      .compactMap { $0.attributedContentText?.string }.joined(separator: " ")
    group.notify(queue: .main) { done(found.first ?? Shared.findUrl(contentText)) }
  }

  // MARK: Table

  override func numberOfSections(in tableView: UITableView) -> Int { url == nil ? 1 : rows.count + 1 }

  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    section == 0 ? 1 : rows[section - 1].count
  }

  override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
    section == 0 ? nil : headers[section - 1]
  }

  override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
    var content = UIListContentConfiguration.subtitleCell()
    if indexPath.section == 0 {
      content.text = message ?? (url == nil ? "Looking for a link…" : URL(string: url!)?.host ?? url)
      content.secondaryText = message == nil ? url : nil
      content.secondaryTextProperties.numberOfLines = 2
      content.secondaryTextProperties.color = .secondaryLabel
      cell.selectionStyle = .none
      cell.accessoryType = .none
    } else {
      let row = rows[indexPath.section - 1][indexPath.row]
      content = UIListContentConfiguration.valueCell()
      content.text = row.title
      content.secondaryText = row.detail
      content.image = UIImage(systemName: row.spec.isAudio ? "music.note" : "arrow.down.circle")
      cell.selectionStyle = .default
      cell.accessoryType = .none
    }
    cell.contentConfiguration = content
    return cell
  }

  override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    guard indexPath.section > 0, let url else { return }
    start(url: url, spec: rows[indexPath.section - 1][indexPath.row].spec)
  }

  // MARK: Handing over to the app

  private func start(url: String, spec: Spec) {
    tableView.isUserInteractionEnabled = false
    openApp(Shared.handoffURL(url: url, spec: spec)) { [weak self] opened in
      guard let self else { return }
      if opened { return self.close() }
      // iOS didn't let us open the app: leave the link for it to pick up next time it opens.
      Shared.addToInbox(url: url, spec: spec)
      let alert = UIAlertController(
        title: "Saved for Pulldown",
        message: "Open Pulldown and the \(spec.label.lowercased()) download will start.",
        preferredStyle: .alert)
      alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in self.close() })
      self.present(alert, animated: true)
    }
  }

  /// Share extensions have no direct way to open their app; the responder chain reaches it.
  private func openApp(_ url: URL, completion: @escaping (Bool) -> Void) {
    var answered = false
    let answer: (Bool) -> Void = { ok in
      DispatchQueue.main.async {
        guard !answered else { return }
        answered = true
        completion(ok)
      }
    }
    // UIApplication.open isn't available to extensions at compile time, so it's called by name.
    typealias Open = @convention(c) (NSObject, Selector, NSURL, NSDictionary, (@convention(block) (Bool) -> Void)?) -> Void
    let selector = NSSelectorFromString("openURL:options:completionHandler:")
    var responder: UIResponder? = self
    while let current = responder {
      if current is UIApplication, current.responds(to: selector) {
        let open = unsafeBitCast(current.method(for: selector), to: Open.self)
        let handler: @convention(block) (Bool) -> Void = { answer($0) }
        open(current, selector, url as NSURL, NSDictionary(), handler)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { answer(false) }
        return
      }
      responder = current.next
    }
    answer(false)
  }

  private func close() {
    extensionContext?.completeRequest(returningItems: nil)
  }
}

/// The extension's entry point (NSExtensionPrincipalClass in Info.plist).
@objc(ShareEntry)
final class ShareEntry: UINavigationController {
  init() { super.init(rootViewController: ShareViewController()) }
  override init(nibName: String?, bundle: Bundle?) { super.init(rootViewController: ShareViewController()) }
  required init?(coder: NSCoder) { fatalError("not used") }
}
